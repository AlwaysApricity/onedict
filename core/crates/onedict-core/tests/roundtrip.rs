//! End-to-end parser + library tests using a synthetic MDX writer.
//!
//! The writer emits the exact on-disk layout the reader expects, so a passing
//! round trip proves the reader is self-consistent with the implemented format
//! across the full matrix: v1/v2 × none/zlib × single/multi-block. This is the
//! M1 acceptance harness ("单测覆盖解析路径") standing in for the 20 real MDX.

use std::io::Write;

use flate2::write::ZlibEncoder;
use flate2::Compression;

use onedict_core::{Library, Mdict};

// ---- tiny helpers duplicated here (test crate can't see crate-private fns) ----

fn adler32(data: &[u8]) -> u32 {
    const MOD: u32 = 65521;
    const NMAX: usize = 5552;
    let (mut a, mut b) = (1u32, 0u32);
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

fn zlib(data: &[u8]) -> Vec<u8> {
    let mut e = ZlibEncoder::new(Vec::new(), Compression::default());
    e.write_all(data).unwrap();
    e.finish().unwrap()
}

/// Big-endian encode `v` in `width` (4 or 8) bytes.
fn nb(v: u64, width: usize) -> Vec<u8> {
    v.to_be_bytes()[8 - width..].to_vec()
}

/// Wrap a payload in the `[type,0,0,0][adler_be][body]` block envelope.
fn make_block(payload: &[u8], comp: u8) -> Vec<u8> {
    let body = match comp {
        0 => payload.to_vec(),
        2 => zlib(payload),
        _ => unreachable!(),
    };
    let mut b = vec![comp, 0, 0, 0];
    b.extend_from_slice(&adler32(payload).to_be_bytes()); // block adler = big-endian
    b.extend_from_slice(&body);
    b
}

/// Build a complete MDX byte image.
fn build_mdx(entries: &[(&str, &str)], version: f32, comp: u8, block_size: usize) -> Vec<u8> {
    let width = if version >= 2.0 { 8 } else { 4 };
    let v2 = version >= 2.0;

    let mut es = entries.to_vec();
    es.sort_by(|a, b| a.0.cmp(b.0));

    // Global decompressed record space; each record null-terminated.
    let mut record_space = Vec::new();
    let mut offsets = Vec::new();
    for (_, def) in &es {
        offsets.push(record_space.len() as u64);
        record_space.extend_from_slice(def.as_bytes());
        record_space.push(0);
    }

    let chunks: Vec<&[(&str, &str)]> = es.chunks(block_size.max(1)).collect();

    // ---- key blocks + key-block-info ----
    let mut key_blocks_bytes = Vec::new();
    let mut info = Vec::new();
    let mut gi = 0usize;
    for chunk in &chunks {
        let mut kb = Vec::new();
        let first = chunk.first().unwrap().0.as_bytes();
        let last = chunk.last().unwrap().0.as_bytes();
        for (hw, _) in chunk.iter() {
            kb.extend_from_slice(&nb(offsets[gi], width));
            kb.extend_from_slice(hw.as_bytes());
            kb.push(0);
            gi += 1;
        }
        let block = make_block(&kb, comp);

        info.extend_from_slice(&nb(chunk.len() as u64, width)); // num entries
        if v2 {
            info.extend_from_slice(&(first.len() as u16).to_be_bytes());
            info.extend_from_slice(first);
            info.push(0); // text_term = 1
            info.extend_from_slice(&(last.len() as u16).to_be_bytes());
            info.extend_from_slice(last);
            info.push(0);
        } else {
            info.push(first.len() as u8);
            info.extend_from_slice(first); // text_term = 0
            info.push(last.len() as u8);
            info.extend_from_slice(last);
        }
        info.extend_from_slice(&nb(block.len() as u64, width)); // key block compressed size
        info.extend_from_slice(&nb(kb.len() as u64, width)); // key block decompressed size

        key_blocks_bytes.extend_from_slice(&block);
    }
    let kb_size_total = key_blocks_bytes.len() as u64;

    let kbi: Vec<u8> = if v2 {
        let mut k = vec![2u8, 0, 0, 0];
        k.extend_from_slice(&adler32(&info).to_be_bytes()); // big-endian
        k.extend_from_slice(&zlib(&info));
        k
    } else {
        info.clone()
    };
    let kbi_size = kbi.len() as u64;
    let kbi_decomp = info.len() as u64;

    // ---- record blocks + record-block-info ----
    let mut record_blocks_bytes = Vec::new();
    let mut rbi = Vec::new();
    let mut gi2 = 0usize;
    for chunk in &chunks {
        let start = offsets[gi2] as usize;
        gi2 += chunk.len();
        let end = if gi2 < offsets.len() {
            offsets[gi2] as usize
        } else {
            record_space.len()
        };
        let slice = &record_space[start..end];
        let block = make_block(slice, comp);
        rbi.extend_from_slice(&nb(block.len() as u64, width));
        rbi.extend_from_slice(&nb(slice.len() as u64, width));
        record_blocks_bytes.extend_from_slice(&block);
    }
    let rbi_size = rbi.len() as u64;
    let rb_size = record_blocks_bytes.len() as u64;

    // ---- header ----
    let ver = if v2 { "2.0" } else { "1.2" };
    let xml = format!(
        "<Dictionary GeneratedByEngineVersion=\"{ver}\" RequiredEngineVersion=\"{ver}\" \
         Encrypted=\"0\" Encoding=\"UTF-8\" Format=\"Html\" Title=\"合成词典\" \
         Description=\"synthetic\"/>"
    );
    let mut header_bytes: Vec<u8> = xml.encode_utf16().flat_map(|u| u.to_le_bytes()).collect();
    header_bytes.extend_from_slice(&[0, 0]); // UTF-16 null terminator

    // ---- assemble ----
    let mut out = Vec::new();
    out.extend_from_slice(&(header_bytes.len() as u32).to_be_bytes());
    out.extend_from_slice(&header_bytes);
    out.extend_from_slice(&adler32(&header_bytes).to_le_bytes()); // header adler = little-endian

    if v2 {
        let mut kh = Vec::new();
        kh.extend_from_slice(&(chunks.len() as u64).to_be_bytes());
        kh.extend_from_slice(&(es.len() as u64).to_be_bytes());
        kh.extend_from_slice(&kbi_decomp.to_be_bytes());
        kh.extend_from_slice(&kbi_size.to_be_bytes());
        kh.extend_from_slice(&kb_size_total.to_be_bytes());
        out.extend_from_slice(&kh);
        out.extend_from_slice(&adler32(&kh).to_be_bytes()); // key-header checksum big-endian
    } else {
        out.extend_from_slice(&(chunks.len() as u32).to_be_bytes());
        out.extend_from_slice(&(es.len() as u32).to_be_bytes());
        out.extend_from_slice(&(kbi_size as u32).to_be_bytes());
        out.extend_from_slice(&(kb_size_total as u32).to_be_bytes());
    }
    out.extend_from_slice(&kbi);
    out.extend_from_slice(&key_blocks_bytes);

    // record header
    out.extend_from_slice(&nb(chunks.len() as u64, width));
    out.extend_from_slice(&nb(es.len() as u64, width));
    out.extend_from_slice(&nb(rbi_size, width));
    out.extend_from_slice(&nb(rb_size, width));
    out.extend_from_slice(&rbi);
    out.extend_from_slice(&record_blocks_bytes);

    out
}

fn write_temp(dir: &std::path::Path, name: &str, bytes: &[u8]) -> std::path::PathBuf {
    let p = dir.join(name);
    std::fs::write(&p, bytes).unwrap();
    p
}

const SAMPLE: &[(&str, &str)] = &[
    ("serendipity", "<b>noun</b> a happy accident"),
    ("serene", "<b>adj</b> calm and peaceful"),
    ("apple", "<b>noun</b> a fruit"),
    ("Zebra", "<b>noun</b> a striped animal"),
    ("naïve", "<b>adj</b> innocent"),
    ("run", "<b>verb</b> to move fast"),
];

// ---- robustness / fuzz: malformed input must error, never panic (§4.6) ----

#[test]
fn truncated_mdx_never_panics() {
    let bytes = build_mdx(SAMPLE, 2.0, 2, 2);
    let dir = tempfile::tempdir().unwrap();
    let p = dir.path().join("t.mdx");
    // Opening every truncated prefix must return Ok/Err — never panic or hang.
    for len in 0..bytes.len() {
        std::fs::write(&p, &bytes[..len]).unwrap();
        let _ = Mdict::open_mdx(&p);
    }
}

#[test]
fn garbage_bytes_error_gracefully() {
    let dir = tempfile::tempdir().unwrap();
    for seed in [0u32, 1, 42, 9999] {
        let g: Vec<u8> = (0..600u32)
            .map(|i| (i.wrapping_mul(2_654_435_761).wrapping_add(seed) >> 11) as u8)
            .collect();
        let p = write_temp(dir.path(), &format!("g{seed}.mdx"), &g);
        assert!(Mdict::open_mdx(&p).is_err());
    }
    let p = write_temp(dir.path(), "empty.mdx", &[]);
    assert!(Mdict::open_mdx(&p).is_err());
}

#[test]
fn v3_reports_friendly_unsupported() {
    // Minimal valid header claiming engine v3 → friendly UnsupportedV3, no hex.
    let xml = "<Dictionary GeneratedByEngineVersion=\"3.0\" Encrypted=\"0\" Encoding=\"UTF-8\"/>";
    let mut hb: Vec<u8> = xml.encode_utf16().flat_map(|u| u.to_le_bytes()).collect();
    hb.extend_from_slice(&[0, 0]);
    let mut out = Vec::new();
    out.extend_from_slice(&(hb.len() as u32).to_be_bytes());
    out.extend_from_slice(&hb);
    out.extend_from_slice(&adler32(&hb).to_le_bytes());
    let dir = tempfile::tempdir().unwrap();
    let p = write_temp(dir.path(), "v3.mdx", &out);
    match Mdict::open_mdx(&p) {
        Ok(_) => panic!("expected v3 to be rejected"),
        Err(e) => assert!(
            e.to_string().contains("v3"),
            "expected a friendly v3 message, got: {e}"
        ),
    }
}

#[test]
fn huge_record_block_count_errors_not_panics() {
    // Regression for the audit's rust-core §1: a malicious `num_record_blocks`
    // must not overflow the length guard into an out-of-bounds panic / OOM.
    let mut bytes = build_mdx(SAMPLE, 2.0, 2, 99); // one chunk → num_record_blocks = 1
    // The v2 record header is [num_record_blocks(8)][num_entries(8)][rbi_size(8)]…
    // With one block, rbi_size = 16, so [1, entries, 16] uniquely locates it.
    let mut pat = 1u64.to_be_bytes().to_vec();
    pat.extend_from_slice(&(SAMPLE.len() as u64).to_be_bytes());
    pat.extend_from_slice(&16u64.to_be_bytes());
    let pos = bytes
        .windows(pat.len())
        .position(|w| w == pat)
        .expect("record header not found");
    // Overwrite num_record_blocks with a value whose ×16 overflows usize.
    bytes[pos..pos + 8].copy_from_slice(&0x1000_0000_0000_0001u64.to_be_bytes());

    let dir = tempfile::tempdir().unwrap();
    let p = write_temp(dir.path(), "evil.mdx", &bytes);
    assert!(Mdict::open_mdx(&p).is_err()); // graceful error, no panic/abort
}

#[test]
fn parse_matrix_all_combinations() {
    let dir = tempfile::tempdir().unwrap();
    for &version in &[1.2f32, 2.0] {
        for &comp in &[0u8, 2] {
            for &bs in &[1usize, 2, 100] {
                let bytes = build_mdx(SAMPLE, version, comp, bs);
                let name = format!("d_{version}_{comp}_{bs}.mdx");
                let path = write_temp(dir.path(), &name, &bytes);
                let mdx = Mdict::open_mdx(&path)
                    .unwrap_or_else(|e| panic!("open {name} failed: {e}"));

                assert_eq!(mdx.entry_count(), SAMPLE.len(), "{name} entry count");

                // Every headword resolves to its exact record text.
                for (hw, def) in SAMPLE {
                    let key = mdx
                        .keys()
                        .iter()
                        .find(|k| &k.text == hw)
                        .unwrap_or_else(|| panic!("{name}: missing key {hw}"));
                    let text = mdx.record_text(key.offset).unwrap();
                    assert_eq!(&text, def, "{name}: record for {hw}");
                }
            }
        }
    }
}

#[test]
fn header_metadata_is_read() {
    let dir = tempfile::tempdir().unwrap();
    let bytes = build_mdx(SAMPLE, 2.0, 2, 2);
    let path = write_temp(dir.path(), "meta.mdx", &bytes);
    let mdx = Mdict::open_mdx(&path).unwrap();
    assert_eq!(mdx.header.title(), Some("合成词典"));
    assert_eq!(mdx.header.description(), Some("synthetic"));
}

#[test]
fn library_import_suggest_lookup() {
    let dir = tempfile::tempdir().unwrap();
    let data = dir.path().join("data");

    // Two dictionaries; the second contains a redirect and is lower priority.
    let d1 = build_mdx(SAMPLE, 2.0, 2, 2);
    let p1 = write_temp(dir.path(), "primary.mdx", &d1);

    let d2 = build_mdx(
        &[
            ("colour", "@@@LINK=color"),
            ("color", "<b>noun</b> a hue (US)"),
            ("serene", "<i>tranquil</i>"),
        ],
        2.0,
        2,
        2,
    );
    let p2 = write_temp(dir.path(), "second.mdx", &d2);

    let mut lib = Library::open(&data).unwrap();
    let id1 = lib.import(&p1).unwrap();
    let id2 = lib.import(&p2).unwrap();
    assert_ne!(id1, id2);

    // Re-import unchanged file → cached (same id, still one dictionary row).
    let id1_again = lib.import(&p1).unwrap();
    assert_eq!(id1, id1_again);
    assert_eq!(lib.dictionaries().unwrap().len(), 2);

    // Prefix suggestion (case/accent-insensitive), first-priority ordering.
    let sugg = lib.suggest("ser", 10).unwrap();
    assert!(sugg.contains(&"serene".to_string()));
    assert!(sugg.contains(&"serendipity".to_string()));

    // Accent-insensitive: "naive" finds "naïve".
    let sugg2 = lib.suggest("naive", 10).unwrap();
    assert!(sugg2.contains(&"naïve".to_string()));

    // Aggregated lookup: "serene" appears in BOTH dicts, primary first.
    let hits = lib.lookup("serene").unwrap();
    assert_eq!(hits.len(), 2, "serene should hit both dictionaries");
    assert_eq!(hits[0].dict_id, id1, "primary dictionary ordered first");
    assert!(hits[0].html.contains("calm and peaceful"));

    // @@@LINK redirect: "colour" resolves through to color's definition.
    let redirect = lib.lookup("colour").unwrap();
    assert_eq!(redirect.len(), 1);
    assert!(redirect[0].html.contains("a hue (US)"));

    // Word-form reduction: "running" → "run" (F2 marks via_lemma).
    let lemma = lib.lookup("running").unwrap();
    assert!(lemma.iter().any(|e| e.via_lemma && e.html.contains("to move fast")));

    // Wildcard.
    let wild = lib.suggest("ser*", 10).unwrap();
    assert!(wild.contains(&"serene".to_string()));

    // Did-you-mean for a near miss (edit distance ≤ 2): "serena" → "serene".
    let dym = lib.did_you_mean("serena", 5).unwrap();
    assert!(dym.contains(&"serene".to_string()));

    // Neighbors (翻词典): a window of headwords around "serene".
    let neigh = lib.neighbors("serene", 3).unwrap();
    assert!(neigh.contains(&"serene".to_string()));
    assert!(neigh.contains(&"serendipity".to_string()));
    // Ascending order preserved.
    let pos_a = neigh.iter().position(|w| w == "serendipity");
    let pos_b = neigh.iter().position(|w| w == "serene");
    assert!(pos_a < pos_b);
}

/// Dev helper: when `ONEDICT_SAMPLE_DIR` is set, emit a real sample.mdx there
/// so the CLI can be exercised against an on-disk dictionary. No-op otherwise.
#[test]
fn emit_sample_dictionary() {
    let Ok(dir) = std::env::var("ONEDICT_SAMPLE_DIR") else {
        return;
    };
    let entries: &[(&str, &str)] = &[
        ("serendipity", "<b>noun</b> the occurrence of events by chance in a happy way"),
        ("serene", "<b>adjective</b> calm, peaceful, and untroubled"),
        ("serenade", "<b>noun</b> a piece of music sung or played in the open air"),
        ("ephemeral", "<b>adjective</b> lasting for a very short time"),
        ("colour", "@@@LINK=color"),
        ("color", "<b>noun</b> (US) the property of an object of producing sensations of hue"),
        ("run", "<b>verb</b> move at a speed faster than a walk"),
        ("naïve", "<b>adjective</b> showing a lack of experience or judgement"),
        ("图书馆", "名词 收藏图书供人阅读的机构"),
    ];
    // Large synthetic dictionary for perf checks: set ONEDICT_SAMPLE_COUNT=N.
    if let Ok(count) = std::env::var("ONEDICT_SAMPLE_COUNT") {
        let n: usize = count.parse().unwrap_or(0);
        // Own the strings, then borrow into the (&str,&str) the writer wants.
        let owned: Vec<(String, String)> = (0..n)
            .map(|i| {
                (
                    format!("word{i:07}"),
                    format!("<b>entry {i}</b> a synthetic definition for benchmarking, number {i}."),
                )
            })
            .collect();
        let refs: Vec<(&str, &str)> =
            owned.iter().map(|(k, v)| (k.as_str(), v.as_str())).collect();
        let bytes = build_mdx(&refs, 2.0, 2, 512);
        let path = std::path::Path::new(&dir).join("large.mdx");
        std::fs::write(&path, &bytes).unwrap();
        let len = bytes.len();
        let shown = path.display().to_string();
        eprintln!("wrote {shown} ({n} entries, {len} bytes)");
        return;
    }

    let bytes = build_mdx(entries, 2.0, 2, 4);
    let path = std::path::Path::new(&dir).join("sample.mdx");
    std::fs::write(&path, &bytes).unwrap();
    eprintln!("wrote {}", path.display());
}

#[test]
fn favorites_and_history_via_library() {
    let dir = tempfile::tempdir().unwrap();
    let data = dir.path().join("data");
    let bytes = build_mdx(SAMPLE, 2.0, 2, 2);
    let path = write_temp(dir.path(), "d.mdx", &bytes);

    let mut lib = Library::open(&data).unwrap();
    let id = lib.import(&path).unwrap();

    assert!(lib.toggle_favorite("serene", id, "主窗口").unwrap());
    assert!(lib.is_favorited("serene", id).unwrap());
    assert_eq!(lib.favorites(None).unwrap().len(), 1);

    lib.record_history("serene").unwrap();
    lib.record_history("apple").unwrap();
    lib.record_history("serene").unwrap(); // dedup to top
    let h = lib.history(10).unwrap();
    assert_eq!(h[0].headword, "serene");
    assert_eq!(h.len(), 2);

    // Enable/disable + reorder are persisted in the index.
    lib.set_enabled(id, false).unwrap();
    assert!(lib.lookup("serene").unwrap().is_empty());
    lib.set_enabled(id, true).unwrap();
    assert!(!lib.lookup("serene").unwrap().is_empty());
}
