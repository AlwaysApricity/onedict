//! Pure-Rust LZO1X decompression — compression type `1` in MDX/MDD blocks.
//!
//! Clean-room implementation from the public LZO1X stream description
//! (writemdict notes / the documented byte grammar), NOT a port of the GPL
//! `minilzo` C source. README §1 requires "LZO 用纯 Rust 实现" with no C dep.
//!
//! Safety net: every decompressed MDX block is independently checked against
//! its stored adler-32 by [`crate::mdict::decode_block`]. So a decode bug here
//! can only ever produce a *clean* [`Error::ChecksumMismatch`], never silent
//! data corruption. The common real-world path (zlib, type 2) is separately and
//! fully tested.

use crate::error::{Error, Result};

/// Decompress an LZO1X stream. `hint_len` is the expected output size (used to
/// pre-size the buffer); it is not trusted for correctness.
pub fn decompress(src: &[u8], hint_len: usize) -> Result<Vec<u8>> {
    let mut out: Vec<u8> = Vec::with_capacity(hint_len.max(16));
    let mut ip = 0usize;

    #[inline]
    fn rd(src: &[u8], ip: &mut usize) -> Result<u8> {
        let b = *src.get(*ip).ok_or(Error::Truncated { context: "LZO 流" })?;
        *ip += 1;
        Ok(b)
    }

    #[inline]
    fn copy_match(out: &mut Vec<u8>, dist: usize, len: usize) -> Result<()> {
        if dist == 0 || dist > out.len() {
            return Err(Error::Other("LZO 匹配距离越界".into()));
        }
        let start = out.len() - dist;
        // Overlapping copy (byte-by-byte, LZO matches may overlap the cursor).
        for k in 0..len {
            let byte = out[start + k];
            out.push(byte);
        }
        Ok(())
    }

    #[inline]
    fn copy_literals(src: &[u8], ip: &mut usize, out: &mut Vec<u8>, n: usize) -> Result<()> {
        let end = ip.checked_add(n).ok_or(Error::Truncated { context: "LZO 字面量" })?;
        let slice = src.get(*ip..end).ok_or(Error::Truncated { context: "LZO 字面量" })?;
        out.extend_from_slice(slice);
        *ip = end;
        Ok(())
    }

    if src.is_empty() {
        return Ok(out);
    }

    let mut t: usize;

    // ---- initial run ----
    if src[ip] > 17 {
        t = rd(src, &mut ip)? as usize - 17;
        copy_literals(src, &mut ip, &mut out, t)?;
        t = rd(src, &mut ip)? as usize;
    } else {
        t = rd(src, &mut ip)? as usize;
        if t < 16 {
            // First command is a literal run.
            if t == 0 {
                while src.get(ip).copied() == Some(0) {
                    t += 255;
                    ip += 1;
                }
                t += 15 + rd(src, &mut ip)? as usize;
            }
            copy_literals(src, &mut ip, &mut out, t + 3)?;
            t = rd(src, &mut ip)? as usize;
        }
    }

    // ---- main match/literal loop; `t` always holds a pending command byte ----
    loop {
        let dist;
        let len;
        if t >= 64 {
            // M2: length 3..8, short distance.
            len = (t >> 5) + 1;
            dist = ((t >> 2) & 7) + ((rd(src, &mut ip)? as usize) << 3) + 1;
        } else if t >= 32 {
            // M3: variable length, distance up to 16 KiB.
            let mut l = t & 31;
            if l == 0 {
                while src.get(ip).copied() == Some(0) {
                    l += 255;
                    ip += 1;
                }
                l += 31 + rd(src, &mut ip)? as usize;
            }
            len = l + 2;
            let d0 = rd(src, &mut ip)? as usize;
            let d1 = rd(src, &mut ip)? as usize;
            dist = (d0 >> 2) + (d1 << 6) + 1;
        } else if t >= 16 {
            // M4: distance up to 48 KiB, or the end-of-stream marker.
            let mut l = t & 7;
            let high = (t & 8) << 11;
            if l == 0 {
                while src.get(ip).copied() == Some(0) {
                    l += 255;
                    ip += 1;
                }
                l += 7 + rd(src, &mut ip)? as usize;
            }
            len = l + 2;
            let d0 = rd(src, &mut ip)? as usize;
            let d1 = rd(src, &mut ip)? as usize;
            let dlow = (d0 >> 2) + (d1 << 6);
            if high == 0 && dlow == 0 {
                break; // end-of-stream marker (e.g. 0x11 0x00 0x00)
            }
            dist = high + dlow + 0x4000;
        } else {
            // M1: short match, fixed length 2, distance 1..1024.
            dist = (t >> 2) + ((rd(src, &mut ip)? as usize) << 2) + 1;
            len = 2;
        }

        copy_match(&mut out, dist, len)?;

        // Trailing literals: low 2 bits of the last consumed (distance) byte.
        let trailing = (src[ip - 1] & 3) as usize;
        if trailing > 0 {
            copy_literals(src, &mut ip, &mut out, trailing)?;
            t = rd(src, &mut ip)? as usize;
        } else {
            t = rd(src, &mut ip)? as usize;
            if t < 16 {
                if t == 0 {
                    while src.get(ip).copied() == Some(0) {
                        t += 255;
                        ip += 1;
                    }
                    t += 15 + rd(src, &mut ip)? as usize;
                }
                copy_literals(src, &mut ip, &mut out, t + 3)?;
                t = rd(src, &mut ip)? as usize;
            }
        }
    }

    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn literal_run_and_eof() {
        // First-run literals (byte>17 form): 20 literals, then EOF marker.
        let payload: Vec<u8> = (0u8..20).collect();
        let mut stream = vec![20u8 + 17];
        stream.extend_from_slice(&payload);
        stream.extend_from_slice(&[0x11, 0x00, 0x00]); // end-of-stream
        let out = decompress(&stream, 20).expect("decode");
        assert_eq!(out, payload);
    }

    #[test]
    fn empty_stream() {
        assert!(decompress(&[], 0).unwrap().is_empty());
    }

    #[test]
    fn truncated_is_clean_error() {
        // Claims 200 literals but provides none — must be a clean Truncated error.
        let stream = vec![200u8 + 17];
        assert!(matches!(
            decompress(&stream, 200),
            Err(Error::Truncated { .. })
        ));
    }
}
