//! MDX/MDD header: a big-endian length, a UTF-16LE XML tag, and an adler-32.

use std::collections::HashMap;

use crate::error::{Error, Result};

/// Text encoding declared by the header (`Encoding` attribute).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Encoding {
    Utf8,
    Utf16Le,
    Gbk,
    Big5,
}

impl Encoding {
    fn from_attr(s: &str) -> Result<Self> {
        let norm = s.trim().to_ascii_uppercase().replace(['-', '_'], "");
        Ok(match norm.as_str() {
            "" | "UTF8" => Encoding::Utf8,
            "UTF16" | "UTF16LE" | "UNICODE" => Encoding::Utf16Le,
            "GBK" | "GB2312" | "GB18030" => Encoding::Gbk,
            "BIG5" | "BIG5HKSCS" => Encoding::Big5,
            _ => return Err(Error::UnsupportedEncoding(s.to_string())),
        })
    }

    /// Decode a headword / record-key byte slice into a `String`.
    pub fn decode(self, bytes: &[u8]) -> String {
        let enc = match self {
            Encoding::Utf8 => encoding_rs::UTF_8,
            Encoding::Utf16Le => encoding_rs::UTF_16LE,
            Encoding::Gbk => encoding_rs::GBK,
            Encoding::Big5 => encoding_rs::BIG5,
        };
        enc.decode(bytes).0.into_owned()
    }

    /// Width of the null terminator between key entries (bytes).
    pub fn terminator_width(self) -> usize {
        match self {
            Encoding::Utf16Le => 2,
            _ => 1,
        }
    }
}

/// Parsed MDX/MDD header.
#[derive(Clone, Debug)]
pub struct Header {
    /// Engine version, e.g. `1.2` or `2.0`. Governs integer widths & checksums.
    pub version: f32,
    pub encoding: Encoding,
    /// Raw `Encrypted` flag. bit0 = record (RegCode) encryption (unsupported);
    /// bit1 = keyword-index obfuscation (supported).
    pub encrypted: u32,
    pub is_mdd: bool,
    /// All header attributes (Title, Description, StyleSheet, …) for metadata.
    pub attributes: HashMap<String, String>,
}

impl Header {
    /// Integer width used across the key/record sections (8 for v2, 4 for v1).
    pub fn num_width(&self) -> usize {
        if self.version >= 2.0 {
            8
        } else {
            4
        }
    }

    /// v2 uses adler-32-checked, zlib-compressed key-block info; v1 does not.
    pub fn is_v2(&self) -> bool {
        self.version >= 2.0
    }

    pub fn key_index_encrypted(&self) -> bool {
        self.encrypted & 0x02 != 0
    }

    pub fn record_encrypted(&self) -> bool {
        self.encrypted & 0x01 != 0
    }

    pub fn title(&self) -> Option<&str> {
        self.attributes.get("Title").map(String::as_str).filter(|s| !s.is_empty())
    }

    pub fn description(&self) -> Option<&str> {
        self.attributes.get("Description").map(String::as_str).filter(|s| !s.is_empty())
    }

    /// Parse from the start of a file. Returns the header plus the byte offset
    /// where the key section begins.
    pub fn parse(data: &[u8], is_mdd: bool) -> Result<(Header, usize)> {
        if data.len() < 8 {
            return Err(Error::NotMdict);
        }
        let len = u32::from_be_bytes([data[0], data[1], data[2], data[3]]) as usize;
        // Sanity: header length must fit and be even (UTF-16).
        if len == 0 || len % 2 != 0 || 4 + len + 4 > data.len() {
            return Err(Error::NotMdict);
        }
        let xml_bytes = &data[4..4 + len];
        let stored_adler = u32::from_le_bytes([
            data[4 + len],
            data[5 + len],
            data[6 + len],
            data[7 + len],
        ]);
        if super::adler32(xml_bytes) != stored_adler {
            return Err(Error::BadHeader("头部校验和不匹配".into()));
        }

        let xml = encoding_rs::UTF_16LE.decode(xml_bytes).0;
        let xml = xml.trim_end_matches('\0');
        let attributes = parse_attributes(xml)?;

        let version: f32 = attributes
            .get("GeneratedByEngineVersion")
            .and_then(|v| v.trim().parse().ok())
            .unwrap_or(2.0);

        // v3 (MdxBuilder 4.x) reports engine version >= 3.0 — explicitly unsupported.
        if version >= 3.0 {
            return Err(Error::UnsupportedV3);
        }

        let encoding = if is_mdd {
            Encoding::Utf16Le // MDD keys are always UTF-16LE resource paths.
        } else {
            Encoding::from_attr(attributes.get("Encoding").map(String::as_str).unwrap_or(""))?
        };

        let encrypted = parse_encrypted(attributes.get("Encrypted").map(String::as_str));

        let header = Header {
            version,
            encoding,
            encrypted,
            is_mdd,
            attributes,
        };

        // A RegCode-encrypted commercial dictionary cannot be opened.
        if header.record_encrypted() {
            return Err(Error::RegCodeEncrypted);
        }

        Ok((header, 4 + len + 4))
    }
}

fn parse_encrypted(v: Option<&str>) -> u32 {
    match v {
        None | Some("") => 0,
        Some("No") => 0,
        Some("Yes") => 1,
        Some(s) => s.trim().parse().unwrap_or(0),
    }
}

/// Extract `name="value"` pairs from the single header XML tag, unescaping the
/// five predefined XML entities and numeric character references.
fn parse_attributes(xml: &str) -> Result<HashMap<String, String>> {
    let mut map = HashMap::new();
    let bytes: Vec<char> = xml.chars().collect();
    let mut i = 0;
    let n = bytes.len();
    while i < n {
        // Find the start of an attribute name (a letter).
        if !bytes[i].is_ascii_alphabetic() {
            i += 1;
            continue;
        }
        let name_start = i;
        while i < n && (bytes[i].is_ascii_alphanumeric() || bytes[i] == '_' || bytes[i] == '-') {
            i += 1;
        }
        let name: String = bytes[name_start..i].iter().collect();
        // Skip whitespace to a '='.
        while i < n && bytes[i].is_whitespace() {
            i += 1;
        }
        if i >= n || bytes[i] != '=' {
            continue; // Not an attribute (e.g. the tag name itself).
        }
        i += 1;
        while i < n && bytes[i].is_whitespace() {
            i += 1;
        }
        if i >= n || (bytes[i] != '"' && bytes[i] != '\'') {
            continue;
        }
        let quote = bytes[i];
        i += 1;
        let val_start = i;
        while i < n && bytes[i] != quote {
            i += 1;
        }
        let raw: String = bytes[val_start..i.min(n)].iter().collect();
        i += 1; // skip closing quote
        map.insert(name, unescape_xml(&raw));
    }
    if map.is_empty() {
        return Err(Error::BadHeader("头部没有可识别的属性".into()));
    }
    Ok(map)
}

fn unescape_xml(s: &str) -> String {
    if !s.contains('&') {
        return s.to_string();
    }
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars().peekable();
    while let Some(c) = chars.next() {
        if c != '&' {
            out.push(c);
            continue;
        }
        // Read up to ';'.
        let mut entity = String::new();
        while let Some(&nc) = chars.peek() {
            if nc == ';' {
                chars.next();
                break;
            }
            entity.push(nc);
            chars.next();
            if entity.len() > 12 {
                break;
            }
        }
        match entity.as_str() {
            "lt" => out.push('<'),
            "gt" => out.push('>'),
            "amp" => out.push('&'),
            "quot" => out.push('"'),
            "apos" => out.push('\''),
            _ if entity.starts_with("#x") || entity.starts_with("#X") => {
                if let Ok(cp) = u32::from_str_radix(&entity[2..], 16) {
                    if let Some(ch) = char::from_u32(cp) {
                        out.push(ch);
                    }
                }
            }
            _ if entity.starts_with('#') => {
                if let Ok(cp) = entity[1..].parse::<u32>() {
                    if let Some(ch) = char::from_u32(cp) {
                        out.push(ch);
                    }
                }
            }
            _ => {
                // Unknown entity — keep verbatim so nothing is silently lost.
                out.push('&');
                out.push_str(&entity);
                out.push(';');
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_common_attributes() {
        let xml = r#"<Dictionary GeneratedByEngineVersion="2.0" Encoding="UTF-8" Encrypted="2" Title="My &amp; Dict" Description="a &lt;b&gt;"/>"#;
        let attrs = parse_attributes(xml).unwrap();
        assert_eq!(attrs.get("GeneratedByEngineVersion").unwrap(), "2.0");
        assert_eq!(attrs.get("Encoding").unwrap(), "UTF-8");
        assert_eq!(attrs.get("Title").unwrap(), "My & Dict");
        assert_eq!(attrs.get("Description").unwrap(), "a <b>");
    }

    #[test]
    fn encoding_from_attr() {
        assert_eq!(Encoding::from_attr("UTF-8").unwrap(), Encoding::Utf8);
        assert_eq!(Encoding::from_attr("").unwrap(), Encoding::Utf8);
        assert_eq!(Encoding::from_attr("GBK").unwrap(), Encoding::Gbk);
        assert_eq!(Encoding::from_attr("Big5").unwrap(), Encoding::Big5);
        assert!(Encoding::from_attr("KOI8-R").is_err());
    }
}
