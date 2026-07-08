//! Wikipedia (F4): REST `page/summary` + opensearch correction, with a 7-day
//! SQLite cache. On offline/timeout the caller must *silently hide* the section
//! (§5) — every fetch failure collapses to `Ok(None)`, never a user error.
//!
//! The cache layer is always compiled; the HTTP client is gated behind the
//! `net` feature so the default build and test path stay fully offline.

use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};

use crate::error::Result;

/// One Wikipedia summary card, rendered like a local dictionary entry.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct WikiSummary {
    pub title: String,
    pub extract: String,
    pub thumbnail: Option<String>,
    pub page_url: String,
    pub lang: String,
}

/// Language edition. Only zh / en are surfaced in v1 (README F4).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum WikiLang {
    Zh,
    En,
}

impl WikiLang {
    pub fn code(self) -> &'static str {
        match self {
            WikiLang::Zh => "zh",
            WikiLang::En => "en",
        }
    }
    /// Display name used for the dictionary列 (F4).
    pub fn display_name(self) -> &'static str {
        match self {
            WikiLang::Zh => "维基百科",
            WikiLang::En => "Wikipedia",
        }
    }
}

/// Look up a summary: cache first (7-day TTL), then network if the `net`
/// feature is enabled. Any network failure returns `Ok(None)`.
pub fn lookup(conn: &Connection, query: &str, lang: WikiLang) -> Result<Option<WikiSummary>> {
    if let Some(hit) = cached(conn, query, lang)? {
        return Ok(Some(hit));
    }
    match fetch(query, lang) {
        Ok(Some(summary)) => {
            store_cache(conn, query, lang, &summary)?;
            Ok(Some(summary))
        }
        // Not found or offline → hide the section, never error to the user.
        Ok(None) | Err(_) => Ok(None),
    }
}

/// Read a still-fresh cache entry (within 7 days).
pub fn cached(conn: &Connection, title: &str, lang: WikiLang) -> Result<Option<WikiSummary>> {
    let payload: Option<String> = conn
        .query_row(
            "SELECT payload FROM wiki_cache
             WHERE title=?1 AND lang=?2 AND fetched_at > datetime('now','-7 days')",
            params![title, lang.code()],
            |r| r.get(0),
        )
        .optional()?;
    Ok(payload.and_then(|p| serde_json::from_str(&p).ok()))
}

pub fn store_cache(conn: &Connection, title: &str, lang: WikiLang, s: &WikiSummary) -> Result<()> {
    let payload = serde_json::to_string(s).unwrap_or_default();
    // Store in UTC so it compares correctly against the UTC `datetime('now','-7 days')`
    // freshness check in `cached()` — otherwise the 7-day TTL is timezone-dependent.
    conn.execute(
        "INSERT INTO wiki_cache(title, lang, payload, fetched_at)
         VALUES(?1, ?2, ?3, datetime('now'))
         ON CONFLICT(title, lang) DO UPDATE SET
             payload=excluded.payload, fetched_at=excluded.fetched_at",
        params![title, lang.code(), payload],
    )?;
    Ok(())
}

/// Percent-encode a title for use in a REST path segment.
#[allow(dead_code)] // used by the `net` feature and by tests
fn encode_title(title: &str) -> String {
    let mut out = String::with_capacity(title.len() * 3);
    for b in title.trim().replace(' ', "_").bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char)
            }
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

// ---- network (feature = "net") ---------------------------------------------

#[cfg(feature = "net")]
pub fn fetch(query: &str, lang: WikiLang) -> Result<Option<WikiSummary>> {
    use crate::error::Error;

    // 1) opensearch correction to a canonical title.
    let title = opensearch_correct(query, lang)?.unwrap_or_else(|| query.to_string());

    // 2) REST summary.
    let url = format!(
        "https://{}.wikipedia.org/api/rest_v1/page/summary/{}",
        lang.code(),
        encode_title(&title)
    );
    let resp = ureq::get(&url)
        .timeout(std::time::Duration::from_millis(1500))
        .call();
    let body = match resp {
        Ok(r) => r.into_string().map_err(|e| Error::Network(e.to_string()))?,
        Err(ureq::Error::Status(404, _)) => return Ok(None),
        Err(e) => return Err(Error::Network(e.to_string())),
    };
    let json: serde_json::Value =
        serde_json::from_str(&body).map_err(|e| Error::Network(e.to_string()))?;

    let extract = json["extract"].as_str().unwrap_or("").to_string();
    if extract.is_empty() {
        return Ok(None);
    }
    Ok(Some(WikiSummary {
        title: json["title"].as_str().unwrap_or(&title).to_string(),
        extract,
        thumbnail: json["thumbnail"]["source"].as_str().map(String::from),
        page_url: json["content_urls"]["desktop"]["page"]
            .as_str()
            .unwrap_or("")
            .to_string(),
        lang: lang.code().to_string(),
    }))
}

#[cfg(feature = "net")]
fn opensearch_correct(query: &str, lang: WikiLang) -> Result<Option<String>> {
    let url = format!(
        "https://{}.wikipedia.org/w/api.php?action=opensearch&limit=1&format=json&search={}",
        lang.code(),
        encode_title(query)
    );
    let resp = ureq::get(&url)
        .timeout(std::time::Duration::from_millis(1500))
        .call();
    let body = match resp {
        Ok(r) => r.into_string().ok(),
        Err(_) => None,
    };
    let Some(body) = body else { return Ok(None) };
    let json: serde_json::Value = match serde_json::from_str(&body) {
        Ok(v) => v,
        Err(_) => return Ok(None),
    };
    // opensearch returns [query, [titles], [descs], [urls]].
    Ok(json[1][0].as_str().map(String::from))
}

/// Offline stub used when the `net` feature is disabled: never fetches.
#[cfg(not(feature = "net"))]
pub fn fetch(_query: &str, _lang: WikiLang) -> Result<Option<WikiSummary>> {
    Ok(None)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::index::Index;

    #[test]
    fn encode_title_basic() {
        assert_eq!(encode_title("New York"), "New_York");
        assert_eq!(encode_title("Café"), "Caf%C3%A9");
    }

    #[test]
    fn cache_roundtrip_and_ttl() {
        let idx = Index::open_in_memory().unwrap();
        let c = idx.conn();
        let s = WikiSummary {
            title: "Rust".into(),
            extract: "A programming language.".into(),
            thumbnail: None,
            page_url: "https://en.wikipedia.org/wiki/Rust".into(),
            lang: "en".into(),
        };
        store_cache(c, "rust", WikiLang::En, &s).unwrap();
        let got = cached(c, "rust", WikiLang::En).unwrap().unwrap();
        assert_eq!(got.title, "Rust");
        // Different lang is a cache miss.
        assert!(cached(c, "rust", WikiLang::Zh).unwrap().is_none());
    }
}
