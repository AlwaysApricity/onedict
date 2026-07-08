//! Keyword-index de-obfuscation for `Encrypted="2"` MDX files.
//!
//! This is a clean-room implementation from the publicly reverse-engineered
//! algorithm description (writemdict / mdict-analysis notes), NOT a copy of any
//! GPL source. It only covers the *keyword index* obfuscation. Record-level
//! commercial RegCode encryption (`Encrypted & 1`) is deliberately unsupported
//! and surfaced as [`crate::Error::RegCodeEncrypted`].

use ripemd::{Digest, Ripemd128};

/// The reversible byte scramble applied to an encrypted key-block-info section.
///
/// `key` is the 16-byte RIPEMD-128 digest produced by [`key_info_key`].
pub fn fast_decrypt(data: &[u8], key: &[u8]) -> Vec<u8> {
    debug_assert!(!key.is_empty());
    let mut b = data.to_vec();
    let mut previous: u8 = 0x36;
    for (i, byte) in b.iter_mut().enumerate() {
        let enc = *byte;
        // Swap nibbles, then XOR with the running state, position and key byte.
        let mut t = enc.rotate_left(4);
        t ^= previous;
        t ^= (i & 0xff) as u8;
        t ^= key[i % key.len()];
        *byte = t;
        previous = enc;
    }
    b
}

/// Derive the 16-byte key for the key-block-info scramble.
///
/// The seed is the block's stored adler-32 (4 bytes, little-endian as they sit
/// in the file) concatenated with the constant `0x3695` (little-endian u32),
/// run through RIPEMD-128.
pub fn key_info_key(adler_bytes: [u8; 4]) -> [u8; 16] {
    let mut hasher = Ripemd128::new();
    hasher.update(adler_bytes);
    hasher.update(0x3695u32.to_le_bytes());
    let digest = hasher.finalize();
    let mut key = [0u8; 16];
    key.copy_from_slice(&digest);
    key
}

#[cfg(test)]
mod tests {
    use super::*;

    /// `fast_decrypt` must be its own inverse-companion: encrypting with the
    /// mirror transform then decrypting returns the original bytes. We validate
    /// the round trip via the reference encrypt below.
    fn fast_encrypt(data: &[u8], key: &[u8]) -> Vec<u8> {
        let mut b = data.to_vec();
        let mut previous: u8 = 0x36;
        for (i, byte) in b.iter_mut().enumerate() {
            // Inverse of decrypt: undo XOR chain first, then swap nibbles back.
            let mut t = *byte;
            t ^= key[i % key.len()];
            t ^= (i & 0xff) as u8;
            t ^= previous;
            let plain = t.rotate_left(4);
            *byte = plain;
            previous = plain;
        }
        b
    }

    #[test]
    fn round_trips() {
        let key = key_info_key([0x11, 0x22, 0x33, 0x44]);
        let msg = b"\x02\x00\x00\x00the quick brown fox jumps over 13 lazy dogs";
        let enc = fast_encrypt(msg, &key);
        assert_ne!(&enc, msg);
        let dec = fast_decrypt(&enc, &key);
        assert_eq!(&dec, msg);
    }

    #[test]
    fn key_is_deterministic_16_bytes() {
        let a = key_info_key([1, 2, 3, 4]);
        let b = key_info_key([1, 2, 3, 4]);
        assert_eq!(a, b);
        assert_ne!(a, key_info_key([1, 2, 3, 5]));
    }
}
