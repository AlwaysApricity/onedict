//! MDX/MDD container parsing (§2 技术方案).
//!
//! Layout: `Header` → key section (key-block-info + key blocks) → record section
//! (record-block-info + record blocks). Only the header and key index are read
//! eagerly; record blocks are decompressed on demand behind a 64 MB LRU so that
//! multi-GB dictionaries open instantly (README 性能预算).

mod decrypt;
mod header;
mod lzo;

pub use header::{Encoding, Header};

use std::collections::{HashMap, VecDeque};
use std::fs::File;
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use flate2::read::ZlibDecoder;

use crate::error::{Error, Result};

/// Default record-block cache budget: 64 MB (README §1 / 性能预算).
const CACHE_BUDGET: usize = 64 * 1024 * 1024;

/// One headword (or MDD resource path) and the offset of its record.
#[derive(Clone, Debug)]
pub struct KeyEntry {
    pub offset: u64,
    pub text: String,
}

#[derive(Clone, Copy, Debug)]
struct RecordBlock {
    /// Absolute file offset of the compressed block.
    comp_offset: u64,
    comp_size: usize,
    /// Offset of this block within the concatenated decompressed record space.
    decomp_offset: u64,
    decomp_size: u64,
}

/// A parsed MDX or MDD file.
pub struct Mdict {
    pub header: Header,
    path: PathBuf,
    is_mdd: bool,
    encoding: Encoding,
    file: Mutex<File>,
    /// Keys in file order (for index building).
    keys: Vec<KeyEntry>,
    /// All record offsets, ascending — record boundaries.
    sorted_offsets: Vec<u64>,
    record_blocks: Vec<RecordBlock>,
    total_decomp: u64,
    /// MDD only: normalized resource path → record offset.
    resource_map: HashMap<String, u64>,
    cache: Mutex<BlockCache>,
}

impl Mdict {
    /// Open an `.mdx` file.
    pub fn open_mdx<P: AsRef<Path>>(path: P) -> Result<Mdict> {
        Mdict::open(path.as_ref(), false)
    }

    /// Open an `.mdd` (resource) file.
    pub fn open_mdd<P: AsRef<Path>>(path: P) -> Result<Mdict> {
        Mdict::open(path.as_ref(), true)
    }

    fn open(path: &Path, is_mdd: bool) -> Result<Mdict> {
        let mut f = File::open(path)?;
        let file_len = f.metadata()?.len();

        // ---- header ----
        let mut len_buf = [0u8; 4];
        f.read_exact(&mut len_buf)?;
        let hlen = u32::from_be_bytes(len_buf) as u64;
        if 8 + hlen > file_len {
            return Err(Error::NotMdict);
        }
        f.seek(SeekFrom::Start(0))?;
        let mut hdr_buf = vec![0u8; (8 + hlen) as usize];
        f.read_exact(&mut hdr_buf)?;
        let (hdr, key_start) = Header::parse(&hdr_buf, is_mdd)?;
        let encoding = hdr.encoding;

        // ---- key section ----
        let mut pos = key_start as u64;
        let (num_key_blocks, _num_entries, kbi_size, kb_size) =
            read_key_header(&mut f, &hdr, &mut pos)?;

        let kbi = read_bytes(&mut f, pos, kbi_size)?;
        pos += kbi_size as u64;
        let key_block_meta = decode_key_block_info(&hdr, &kbi)?;
        if key_block_meta.len() as u64 != num_key_blocks {
            return Err(Error::BadHeader("键块数量与索引不一致".into()));
        }

        // Read & split all key blocks.
        let key_blocks_raw = read_bytes(&mut f, pos, kb_size)?;
        pos += kb_size as u64;
        let mut keys: Vec<KeyEntry> = Vec::new();
        let mut off = 0usize;
        for (bi, &(comp, decomp)) in key_block_meta.iter().enumerate() {
            let end = off.checked_add(comp).ok_or(Error::Truncated { context: "键块" })?;
            let raw = key_blocks_raw
                .get(off..end)
                .ok_or(Error::Truncated { context: "键块" })?;
            let block = decode_block(raw, decomp as usize, bi)?;
            split_key_block(&hdr, &block, &mut keys);
            off = end;
        }

        // ---- record section ----
        let (num_record_blocks, _rec_entries, rbi_size, _rb_size) =
            read_record_header(&mut f, &hdr, &mut pos)?;
        let rbi = read_bytes(&mut f, pos, rbi_size)?;
        pos += rbi_size as u64;

        let nw = hdr.num_width();
        // `num_record_blocks` is an attacker-controlled 8-byte field: use checked
        // math and refuse if the index can't hold 2×nw bytes per block. This
        // bounds both the loop count and the allocation (audit rust-core §1).
        if num_record_blocks
            .checked_mul(nw.saturating_mul(2))
            .is_none_or(|need| need > rbi.len())
        {
            return Err(Error::Truncated { context: "记录块索引" });
        }
        let mut record_blocks: Vec<RecordBlock> = Vec::new(); // no attacker-sized reserve
        let mut ri = 0usize;
        let mut comp_cursor = pos; // record blocks start right after their info
        let mut decomp_cursor = 0u64;
        for _ in 0..num_record_blocks {
            let comp = read_be_uint(
                rbi.get(ri..ri + nw)
                    .ok_or(Error::Truncated { context: "记录块索引" })?,
            );
            ri += nw;
            let decomp = read_be_uint(
                rbi.get(ri..ri + nw)
                    .ok_or(Error::Truncated { context: "记录块索引" })?,
            );
            ri += nw;
            record_blocks.push(RecordBlock {
                comp_offset: comp_cursor,
                comp_size: comp as usize,
                decomp_offset: decomp_cursor,
                decomp_size: decomp,
            });
            comp_cursor = comp_cursor.saturating_add(comp);
            decomp_cursor = decomp_cursor.saturating_add(decomp);
        }
        let total_decomp = decomp_cursor;

        // Precompute ascending offsets (record boundaries) and MDD resource map.
        let mut sorted_offsets: Vec<u64> = keys.iter().map(|k| k.offset).collect();
        sorted_offsets.sort_unstable();
        sorted_offsets.dedup();

        let mut resource_map = HashMap::new();
        if is_mdd {
            resource_map.reserve(keys.len());
            for k in &keys {
                resource_map.insert(normalize_resource_key(&k.text), k.offset);
            }
        }

        Ok(Mdict {
            header: hdr,
            path: path.to_path_buf(),
            is_mdd,
            encoding,
            file: Mutex::new(f),
            keys,
            sorted_offsets,
            record_blocks,
            total_decomp,
            resource_map,
            cache: Mutex::new(BlockCache::new(CACHE_BUDGET)),
        })
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn is_mdd(&self) -> bool {
        self.is_mdd
    }

    /// Number of key entries (≈ headword count; F1 shows this).
    pub fn entry_count(&self) -> usize {
        self.keys.len()
    }

    /// All key entries in file order (used to build the SQLite index).
    pub fn keys(&self) -> &[KeyEntry] {
        &self.keys
    }

    /// Decompressed size of the record at `offset` (to the next boundary).
    pub fn record_size(&self, offset: u64) -> u64 {
        let idx = self.sorted_offsets.partition_point(|&o| o <= offset);
        let end = self
            .sorted_offsets
            .get(idx)
            .copied()
            .unwrap_or(self.total_decomp);
        end.saturating_sub(offset)
    }

    /// Raw record bytes for a given offset.
    pub fn record_bytes(&self, offset: u64) -> Result<Vec<u8>> {
        // Locate the containing record block.
        let bi = self
            .record_blocks
            .partition_point(|b| b.decomp_offset <= offset)
            .saturating_sub(1);
        let block = self
            .record_blocks
            .get(bi)
            .ok_or(Error::Other("记录偏移越界".into()))?;
        let decompressed = self.get_block(bi)?;
        let start = (offset - block.decomp_offset) as usize;

        // Record ends at the next global offset, clamped to this block.
        let next_idx = self.sorted_offsets.partition_point(|&o| o <= offset);
        let end_global = self
            .sorted_offsets
            .get(next_idx)
            .copied()
            .unwrap_or(self.total_decomp);
        let block_end = block.decomp_offset + block.decomp_size;
        let end = end_global.min(block_end);
        let end_local = ((end - block.decomp_offset) as usize).min(decompressed.len());
        let start = start.min(end_local);
        Ok(decompressed[start..end_local].to_vec())
    }

    /// Record decoded as text using the dictionary's encoding (MDX entry HTML).
    /// MDX records are null-terminated; the terminator is trimmed.
    pub fn record_text(&self, offset: u64) -> Result<String> {
        let decoded = self.encoding.decode(&self.record_bytes(offset)?);
        Ok(decoded.trim_end_matches('\0').to_string())
    }

    /// MDD: fetch a resource (image/css/js/audio) by its in-dictionary path.
    /// Path matching is case-insensitive and slash-agnostic.
    pub fn resource(&self, key: &str) -> Result<Option<Vec<u8>>> {
        match self.resource_map.get(&normalize_resource_key(key)) {
            Some(&offset) => Ok(Some(self.record_bytes(offset)?)),
            None => Ok(None),
        }
    }

    fn get_block(&self, idx: usize) -> Result<Arc<Vec<u8>>> {
        if let Some(v) = self.cache.lock().unwrap().get(idx) {
            return Ok(v);
        }
        let blk = self.record_blocks[idx];
        let raw = read_bytes(&mut self.file.lock().unwrap(), blk.comp_offset, blk.comp_size)?;
        let dec = decode_block(&raw, blk.decomp_size as usize, idx)?;
        let arc = Arc::new(dec);
        self.cache.lock().unwrap().put(idx, arc.clone());
        Ok(arc)
    }
}

// ---------------------------------------------------------------------------
// Section decoding helpers
// ---------------------------------------------------------------------------

fn read_bytes(f: &mut File, offset: u64, n: usize) -> Result<Vec<u8>> {
    // A malicious/corrupt header can claim a huge section size; refuse to
    // allocate a buffer that can't possibly fit in the file (prevents a
    // multi-GB allocation / OOM before any read — audit rust-core §7/§20).
    let file_len = f.metadata().map(|m| m.len()).unwrap_or(0);
    if offset.checked_add(n as u64).is_none_or(|end| end > file_len) {
        return Err(Error::Truncated { context: "读取区块" });
    }
    f.seek(SeekFrom::Start(offset))?;
    let mut buf = vec![0u8; n];
    f.read_exact(&mut buf)
        .map_err(|_| Error::Truncated { context: "读取区块" })?;
    Ok(buf)
}

fn read_key_header(f: &mut File, hdr: &Header, pos: &mut u64) -> Result<(u64, u64, usize, usize)> {
    if hdr.is_v2() {
        let buf = read_bytes(f, *pos, 8 * 5 + 4)?;
        let checksum = u32::from_be_bytes([buf[40], buf[41], buf[42], buf[43]]);
        if adler32(&buf[..40]) != checksum {
            return Err(Error::BadHeader("键区头部校验失败".into()));
        }
        *pos += 44;
        let n = |i: usize| read_be_uint(&buf[i * 8..i * 8 + 8]);
        Ok((n(0), n(1), n(3) as usize, n(4) as usize))
    } else {
        let buf = read_bytes(f, *pos, 4 * 4)?;
        *pos += 16;
        let n = |i: usize| read_be_uint(&buf[i * 4..i * 4 + 4]);
        Ok((n(0), n(1), n(2) as usize, n(3) as usize))
    }
}

fn read_record_header(
    f: &mut File,
    hdr: &Header,
    pos: &mut u64,
) -> Result<(usize, u64, usize, usize)> {
    let nw = hdr.num_width();
    let buf = read_bytes(f, *pos, nw * 4)?;
    *pos += (nw * 4) as u64;
    let n = |i: usize| read_be_uint(&buf[i * nw..i * nw + nw]);
    Ok((n(0) as usize, n(1), n(2) as usize, n(3) as usize))
}

/// Decode the key-block-info section into `(compressed, decompressed)` sizes.
fn decode_key_block_info(hdr: &Header, kbi: &[u8]) -> Result<Vec<(usize, u64)>> {
    let info: Vec<u8> = if hdr.is_v2() {
        if kbi.len() < 8 || kbi[0..4] != [0x02, 0x00, 0x00, 0x00] {
            return Err(Error::BadHeader("键块索引标记无效".into()));
        }
        let adler_bytes = [kbi[4], kbi[5], kbi[6], kbi[7]];
        let body = &kbi[8..];
        let deobfuscated;
        let body: &[u8] = if hdr.key_index_encrypted() {
            let key = decrypt::key_info_key(adler_bytes);
            deobfuscated = decrypt::fast_decrypt(body, &key);
            &deobfuscated
        } else {
            body
        };
        let decompressed = inflate(body)?;
        if adler32(&decompressed) != u32::from_be_bytes(adler_bytes) {
            return Err(Error::ChecksumMismatch { block: 0 });
        }
        decompressed
    } else {
        kbi.to_vec()
    };

    let nw = hdr.num_width();
    let (byte_width, text_term): (usize, usize) = if hdr.is_v2() { (2, 1) } else { (1, 0) };
    let mult = if hdr.encoding == Encoding::Utf16Le { 2 } else { 1 };

    let mut out = Vec::new();
    let mut i = 0usize;
    while i < info.len() {
        // num entries in this block (skipped) + first/last headword (skipped).
        i += nw;
        let head = read_uint_width(&info, &mut i, byte_width)? as usize;
        i += (head + text_term) * mult;
        let tail = read_uint_width(&info, &mut i, byte_width)? as usize;
        i += (tail + text_term) * mult;
        let comp = read_be_slice(&info, &mut i, nw)? as usize;
        let decomp = read_be_slice(&info, &mut i, nw)?;
        out.push((comp, decomp));
    }
    Ok(out)
}

/// Split a decompressed key block into `(offset, headword)` entries.
fn split_key_block(hdr: &Header, block: &[u8], out: &mut Vec<KeyEntry>) {
    let nw = hdr.num_width();
    let tw = hdr.encoding.terminator_width();
    let mut i = 0usize;
    while i + nw <= block.len() {
        let offset = read_be_uint(&block[i..i + nw]);
        i += nw;
        let start = i;
        let mut end = block.len();
        let mut j = i;
        while j + tw <= block.len() {
            let is_term = if tw == 1 {
                block[j] == 0
            } else {
                block[j] == 0 && block[j + 1] == 0
            };
            if is_term {
                end = j;
                break;
            }
            j += tw;
        }
        let text = hdr.encoding.decode(&block[start..end]);
        out.push(KeyEntry { offset, text });
        i = end + tw;
    }
}

/// Decode one compressed data block (type/adler prefix), verifying its adler-32.
fn decode_block(raw: &[u8], expect_decomp: usize, block_index: usize) -> Result<Vec<u8>> {
    if raw.len() < 8 {
        return Err(Error::Truncated { context: "数据块头" });
    }
    let comp_type = raw[0];
    // Block adler-32 is stored big-endian (unlike the header's little-endian).
    let stored = u32::from_be_bytes([raw[4], raw[5], raw[6], raw[7]]);
    let payload = &raw[8..];
    let out = match comp_type {
        0 => payload.to_vec(),
        1 => lzo::decompress(payload, expect_decomp)?,
        2 => inflate(payload)?,
        other => return Err(Error::UnsupportedCompression(other)),
    };
    if adler32(&out) != stored {
        return Err(Error::ChecksumMismatch { block: block_index });
    }
    Ok(out)
}

fn inflate(data: &[u8]) -> Result<Vec<u8>> {
    let mut d = ZlibDecoder::new(data);
    let mut out = Vec::new();
    d.read_to_end(&mut out)
        .map_err(|_| Error::Other("zlib 解压失败".into()))?;
    Ok(out)
}

// ---------------------------------------------------------------------------
// Small numeric / path helpers
// ---------------------------------------------------------------------------

fn read_be_uint(bytes: &[u8]) -> u64 {
    let mut v = 0u64;
    for &b in bytes {
        v = (v << 8) | b as u64;
    }
    v
}

fn read_be_slice(data: &[u8], i: &mut usize, width: usize) -> Result<u64> {
    let slice = data
        .get(*i..*i + width)
        .ok_or(Error::Truncated { context: "键块索引" })?;
    *i += width;
    Ok(read_be_uint(slice))
}

fn read_uint_width(data: &[u8], i: &mut usize, width: usize) -> Result<u64> {
    let slice = data
        .get(*i..*i + width)
        .ok_or(Error::Truncated { context: "键块索引" })?;
    *i += width;
    Ok(read_be_uint(slice))
}

/// Normalize an MDD resource path: lowercase, backslash-separated, leading `\`.
fn normalize_resource_key(key: &str) -> String {
    let mut s: String = key.trim().replace('/', "\\").to_lowercase();
    if !s.starts_with('\\') {
        s.insert(0, '\\');
    }
    s
}

/// adler-32 with the standard NMAX chunking to keep it fast on large blocks.
pub(crate) fn adler32(data: &[u8]) -> u32 {
    const MOD: u32 = 65521;
    const NMAX: usize = 5552;
    let mut a: u32 = 1;
    let mut b: u32 = 0;
    for chunk in data.chunks(NMAX) {
        for &byte in chunk {
            a += byte as u32;
            b += a;
        }
        a %= MOD;
        b %= MOD;
    }
    (b << 16) | a
}

// ---------------------------------------------------------------------------
// Byte-bounded LRU for decompressed record blocks
// ---------------------------------------------------------------------------

struct BlockCache {
    budget: usize,
    used: usize,
    map: HashMap<usize, Arc<Vec<u8>>>,
    order: VecDeque<usize>, // front = most recently used
}

impl BlockCache {
    fn new(budget: usize) -> Self {
        BlockCache {
            budget,
            used: 0,
            map: HashMap::new(),
            order: VecDeque::new(),
        }
    }

    fn get(&mut self, k: usize) -> Option<Arc<Vec<u8>>> {
        if let Some(v) = self.map.get(&k).cloned() {
            self.touch(k);
            Some(v)
        } else {
            None
        }
    }

    fn touch(&mut self, k: usize) {
        if let Some(pos) = self.order.iter().position(|&x| x == k) {
            self.order.remove(pos);
        }
        self.order.push_front(k);
    }

    fn put(&mut self, k: usize, v: Arc<Vec<u8>>) {
        if self.map.contains_key(&k) {
            self.touch(k);
            return;
        }
        self.used += v.len();
        self.map.insert(k, v);
        self.order.push_front(k);
        while self.used > self.budget && self.order.len() > 1 {
            if let Some(old) = self.order.pop_back() {
                if let Some(ov) = self.map.remove(&old) {
                    self.used -= ov.len();
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adler_matches_reference() {
        // adler32("Wikipedia") == 0x11E60398
        assert_eq!(adler32(b"Wikipedia"), 0x11E6_0398);
        assert_eq!(adler32(b""), 1);
    }

    #[test]
    fn normalize_keys() {
        assert_eq!(normalize_resource_key("Image/A.PNG"), "\\image\\a.png");
        assert_eq!(normalize_resource_key("\\Sound\\b.spx"), "\\sound\\b.spx");
    }

    #[test]
    fn block_cache_evicts() {
        let mut c = BlockCache::new(10);
        c.put(0, Arc::new(vec![0u8; 6]));
        c.put(1, Arc::new(vec![0u8; 6])); // exceeds 10 → evicts block 0
        assert!(c.get(0).is_none());
        assert!(c.get(1).is_some());
    }
}
