//! SQLite index & data store (PRD §8, single file `onedict.db`).
//!
//! Holds the dictionary registry, the per-entry headword index (for prefix
//! suggestion / wildcard / exact aggregation), favorites, history and the wiki
//! cache. Query latency target: keystroke → candidates < 50 ms on 1M+ entries,
//! met via a covering index on `normalized`.

use std::path::Path;

use rusqlite::{params, Connection, OptionalExtension};

use crate::error::Result;
use crate::mdict::Mdict;
use crate::normalize::normalize;

/// A dictionary as registered in the index.
#[derive(Clone, Debug)]
pub struct DictRow {
    pub id: i64,
    pub name: String,
    pub path: String,
    pub mdd_paths: Vec<String>,
    pub entry_count: i64,
    pub enabled: bool,
    pub sort_order: i64,
    pub fingerprint: String,
}

/// A single index hit.
#[derive(Clone, Debug)]
pub struct EntryHit {
    pub dict_id: i64,
    pub headword: String,
    pub record_offset: u64,
    pub record_size: u64,
}

/// Max index rows scanned for a single suggestion query. Bounds worst-case
/// latency for very wide prefixes; exact for any prefix matching ≤ this many.
const CANDIDATE_CAP: i64 = 4000;

pub struct Index {
    conn: Connection,
}

impl Index {
    /// Open (creating if needed) the index database and ensure the schema.
    pub fn open<P: AsRef<Path>>(path: P) -> Result<Index> {
        let conn = Connection::open(path)?;
        Index::init(&conn)?;
        Ok(Index { conn })
    }

    /// In-memory index (tests / ephemeral use).
    pub fn open_in_memory() -> Result<Index> {
        let conn = Connection::open_in_memory()?;
        Index::init(&conn)?;
        Ok(Index { conn })
    }

    fn init(conn: &Connection) -> Result<()> {
        conn.pragma_update(None, "journal_mode", "WAL")?;
        conn.pragma_update(None, "synchronous", "NORMAL")?;
        // Keep GROUP BY / ORDER BY temp b-trees in RAM — otherwise each query
        // creates a temp file (~25ms of syscalls) regardless of row count.
        conn.pragma_update(None, "temp_store", "MEMORY")?;
        conn.pragma_update(None, "cache_size", -16000)?; // ~16 MB page cache
        conn.execute_batch(
            r#"
            CREATE TABLE IF NOT EXISTS dictionaries(
                id INTEGER PRIMARY KEY,
                name TEXT,
                path TEXT UNIQUE,
                mdd_paths TEXT,
                entry_count INTEGER,
                enabled INTEGER DEFAULT 1,
                sort_order INTEGER,
                fingerprint TEXT,
                added_at TEXT DEFAULT (datetime('now','localtime')),
                -- 1 = the user renamed this dictionary; re-importing the same
                -- path must keep the display name instead of the header title.
                custom_name INTEGER DEFAULT 0
            );

            CREATE TABLE IF NOT EXISTS entries(
                dict_id INTEGER,
                headword TEXT,
                normalized TEXT,
                record_offset INTEGER,
                record_size INTEGER
            );
            -- Covering index: prefix/exact/glob queries are served from the
            -- index alone (no table lookup) → sub-10ms on millions of rows.
            CREATE INDEX IF NOT EXISTS idx_norm
                ON entries(normalized, dict_id, record_offset, record_size, headword);

            CREATE TABLE IF NOT EXISTS favorites(
                id INTEGER PRIMARY KEY,
                headword TEXT,
                dict_id INTEGER,
                source_app TEXT,
                context TEXT,
                created_at TEXT DEFAULT (datetime('now','localtime'))
            );

            CREATE TABLE IF NOT EXISTS history(
                headword TEXT,
                queried_at TEXT DEFAULT (datetime('now','localtime'))
            );

            CREATE TABLE IF NOT EXISTS wiki_cache(
                title TEXT,
                lang TEXT,
                payload TEXT,
                fetched_at TEXT,
                PRIMARY KEY(title, lang)
            );
            "#,
        )?;
        // Older databases predate `custom_name`: add it in place (SQLite has no
        // ADD COLUMN IF NOT EXISTS).
        Self::ensure_column(conn, "dictionaries", "custom_name", "INTEGER DEFAULT 0")?;
        Ok(())
    }

    /// Add `column` to `table` when an existing database doesn't have it yet.
    fn ensure_column(conn: &Connection, table: &str, column: &str, ddl: &str) -> Result<()> {
        let mut stmt = conn.prepare(&format!("PRAGMA table_info({table})"))?;
        let existing: Vec<String> = stmt
            .query_map([], |r| r.get::<_, String>(1))?
            .collect::<rusqlite::Result<Vec<_>>>()?;
        if !existing.iter().any(|c| c == column) {
            conn.execute_batch(&format!("ALTER TABLE {table} ADD COLUMN {column} {ddl}"))?;
        }
        Ok(())
    }

    // ---- dictionary registry ----------------------------------------------

    /// Register (or update by path) a dictionary; returns its id.
    pub fn upsert_dictionary(
        &self,
        name: &str,
        path: &str,
        mdd_paths: &[String],
        entry_count: i64,
        fingerprint: &str,
    ) -> Result<i64> {
        let mdd_json = serde_json::to_string(mdd_paths).unwrap_or_else(|_| "[]".into());
        let next_order: i64 = self
            .conn
            .query_row("SELECT COALESCE(MAX(sort_order), -1) + 1 FROM dictionaries", [], |r| r.get(0))?;
        self.conn.execute(
            r#"INSERT INTO dictionaries(name, path, mdd_paths, entry_count, enabled, sort_order, fingerprint)
               VALUES(?1, ?2, ?3, ?4, 1, ?5, ?6)
               ON CONFLICT(path) DO UPDATE SET
                   name=CASE WHEN dictionaries.custom_name=1 THEN dictionaries.name ELSE excluded.name END,
                   mdd_paths=excluded.mdd_paths,
                   entry_count=excluded.entry_count, fingerprint=excluded.fingerprint"#,
            params![name, path, mdd_json, entry_count, next_order, fingerprint],
        )?;
        let id: i64 = self
            .conn
            .query_row("SELECT id FROM dictionaries WHERE path=?1", params![path], |r| r.get(0))?;
        Ok(id)
    }

    /// Existing dictionary row for a path, if any (fingerprint-based cache check).
    pub fn dictionary_by_path(&self, path: &str) -> Result<Option<DictRow>> {
        let row = self
            .conn
            .query_row(
                "SELECT id, name, path, mdd_paths, entry_count, enabled, sort_order, fingerprint
                 FROM dictionaries WHERE path=?1",
                params![path],
                Self::map_dict,
            )
            .optional()?;
        Ok(row)
    }

    /// All dictionaries ordered by user sort order.
    pub fn dictionaries(&self) -> Result<Vec<DictRow>> {
        let mut stmt = self.conn.prepare_cached(
            "SELECT id, name, path, mdd_paths, entry_count, enabled, sort_order, fingerprint
             FROM dictionaries ORDER BY sort_order",
        )?;
        let rows = stmt.query_map([], Self::map_dict)?;
        Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
    }

    fn map_dict(r: &rusqlite::Row) -> rusqlite::Result<DictRow> {
        let mdd: String = r.get(3)?;
        Ok(DictRow {
            id: r.get(0)?,
            name: r.get(1)?,
            path: r.get(2)?,
            mdd_paths: serde_json::from_str(&mdd).unwrap_or_default(),
            entry_count: r.get(4)?,
            enabled: r.get::<_, i64>(5)? != 0,
            sort_order: r.get(6)?,
            fingerprint: r.get(7)?,
        })
    }

    /// Rename a dictionary for display only; files are never touched. Marks the
    /// row as user-named so a later re-import won't overwrite it.
    pub fn rename_dictionary(&self, dict_id: i64, name: &str) -> Result<()> {
        self.conn.execute(
            "UPDATE dictionaries SET name=?1, custom_name=1 WHERE id=?2",
            params![name, dict_id],
        )?;
        Ok(())
    }

    pub fn set_enabled(&self, dict_id: i64, enabled: bool) -> Result<()> {
        self.conn.execute(
            "UPDATE dictionaries SET enabled=?1 WHERE id=?2",
            params![enabled as i64, dict_id],
        )?;
        Ok(())
    }

    /// Apply a new ordering (dict_ids in desired order).
    pub fn reorder(&self, ordered_ids: &[i64]) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        for (i, id) in ordered_ids.iter().enumerate() {
            tx.execute(
                "UPDATE dictionaries SET sort_order=?1 WHERE id=?2",
                params![i as i64, id],
            )?;
        }
        tx.commit()?;
        Ok(())
    }

    pub fn delete_dictionary(&self, dict_id: i64) -> Result<()> {
        let tx = self.conn.unchecked_transaction()?;
        tx.execute("DELETE FROM entries WHERE dict_id=?1", params![dict_id])?;
        tx.execute("DELETE FROM dictionaries WHERE id=?1", params![dict_id])?;
        tx.commit()?;
        Ok(())
    }

    // ---- entry indexing ----------------------------------------------------

    /// Build the entry index for a dictionary from its parsed keys. Runs in one
    /// transaction; call after `upsert_dictionary`. Replaces any prior rows.
    pub fn index_entries(&self, dict_id: i64, mdict: &Mdict) -> Result<usize> {
        let tx = self.conn.unchecked_transaction()?;
        tx.execute("DELETE FROM entries WHERE dict_id=?1", params![dict_id])?;
        {
            let mut stmt = tx.prepare(
                "INSERT INTO entries(dict_id, headword, normalized, record_offset, record_size)
                 VALUES(?1, ?2, ?3, ?4, ?5)",
            )?;
            for k in mdict.keys() {
                let size = mdict.record_size(k.offset);
                stmt.execute(params![
                    dict_id,
                    k.text,
                    normalize(&k.text),
                    k.offset as i64,
                    size as i64
                ])?;
            }
        }
        let count = mdict.keys().len();
        tx.commit()?;
        Ok(count)
    }

    // ---- lookup ------------------------------------------------------------

    /// Distinct headwords whose normalized form starts with `prefix`, across
    /// enabled dictionaries, ordered by dictionary sort order then headword.
    ///
    /// Uses an index-friendly range predicate (`normalized >= lo AND < hi`)
    /// rather than `LIKE`, so the covering `idx_norm` is used and the query
    /// stays sub-10ms on millions of rows (default case-insensitive `LIKE`
    /// would force a full scan).
    pub fn prefix(&self, prefix: &str, limit: usize) -> Result<Vec<String>> {
        let norm = normalize(prefix);
        if norm.is_empty() {
            return Ok(vec![]);
        }
        // CRITICAL: the upper bound must be a bare `normalized < ?` so SQLite
        // uses it as a range *terminator* on the covering index. Wrapping it in
        // `(?2 IS NULL OR ...)` disables the upper bound and makes every query
        // scan to the end of the index. Two static SQL strings keep both the
        // bounded and (rare) unbounded case cacheable.
        let rows: Vec<String> = match prefix_upper(&norm) {
            Some(hi) => {
                // Inner LIMIT caps work for pathological wide prefixes (e.g. a
                // single common CJK char matching millions): scan at most
                // CANDIDATE_CAP rows in index order, then group/rank those. For
                // any prefix matching ≤ CANDIDATE_CAP entries the result is exact.
                let mut stmt = self.conn.prepare_cached(
                    "SELECT headword, MIN(so) FROM (
                       SELECT e.headword AS headword, d.sort_order AS so
                       FROM entries e JOIN dictionaries d ON d.id = e.dict_id
                       WHERE d.enabled = 1 AND e.normalized >= ?1 AND e.normalized < ?2
                         AND e.headword NOT LIKE '@%' -- hide internal word-list index pages
                       LIMIT ?4)
                     GROUP BY headword
                     ORDER BY MIN(so), LENGTH(headword), headword
                     LIMIT ?3",
                )?;
                let v = stmt
                    .query_map(params![norm, hi, limit as i64, CANDIDATE_CAP], |r| {
                        r.get::<_, String>(0)
                    })?
                    .collect::<rusqlite::Result<Vec<_>>>()?;
                v
            }
            None => {
                let mut stmt = self.conn.prepare_cached(
                    "SELECT headword, MIN(so) FROM (
                       SELECT e.headword AS headword, d.sort_order AS so
                       FROM entries e JOIN dictionaries d ON d.id = e.dict_id
                       WHERE d.enabled = 1 AND e.normalized >= ?1
                         AND e.headword NOT LIKE '@%'
                       LIMIT ?3)
                     GROUP BY headword
                     ORDER BY MIN(so), LENGTH(headword), headword
                     LIMIT ?2",
                )?;
                let v = stmt
                    .query_map(params![norm, limit as i64, CANDIDATE_CAP], |r| {
                        r.get::<_, String>(0)
                    })?
                    .collect::<rusqlite::Result<Vec<_>>>()?;
                v
            }
        };
        Ok(rows)
    }

    /// Exact matches for a word (after normalization) in a given dictionary.
    pub fn exact_in_dict(&self, dict_id: i64, word: &str) -> Result<Vec<EntryHit>> {
        let norm = normalize(word);
        let mut stmt = self.conn.prepare_cached(
            "SELECT dict_id, headword, record_offset, record_size
             FROM entries WHERE normalized=?1 AND dict_id=?2",
        )?;
        let rows = stmt.query_map(params![norm, dict_id], Self::map_hit)?;
        Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
    }

    /// Wildcard search: `*` → `%`, `?` → `_` translated to SQL GLOB semantics.
    pub fn wildcard(&self, pattern: &str, limit: usize) -> Result<Vec<String>> {
        let glob = normalize(pattern)
            .replace('*', "\u{1}") // temp markers to survive normalize
            .replace('?', "\u{2}");
        // normalize strips '*' '?' as punctuation, so translate from the raw input:
        let raw = pattern.to_lowercase();
        let glob = if glob.contains('\u{1}') || glob.contains('\u{2}') {
            glob.replace('\u{1}', "*").replace('\u{2}', "?")
        } else {
            raw
        };
        let mut stmt = self.conn.prepare_cached(
            "SELECT DISTINCT headword FROM entries e JOIN dictionaries d ON d.id=e.dict_id
             WHERE d.enabled=1 AND e.normalized GLOB ?1 AND e.headword NOT LIKE '@%'
             ORDER BY LENGTH(headword), headword LIMIT ?2",
        )?;
        let rows = stmt.query_map(params![glob, limit as i64], |r| r.get::<_, String>(0))?;
        Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
    }

    /// Approximate matches (edit distance ≤ `max_dist`) for a not-found word.
    /// Scans candidates sharing the first character and a similar length.
    pub fn suggest(&self, word: &str, max_dist: usize, limit: usize) -> Result<Vec<String>> {
        let norm = normalize(word);
        if norm.is_empty() {
            return Ok(vec![]);
        }
        let first: String = norm.chars().take(1).collect();
        let lo_len = target_bound(norm.chars().count(), max_dist, true);
        let hi_len = target_bound(norm.chars().count(), max_dist, false);
        // Same range-terminator rule as `prefix` (see there): keep the upper
        // bound a bare `< ?` so the covering index terminates the scan.
        let candidates: Vec<(String, String)> = match prefix_upper(&first) {
            Some(hi) => {
                let mut stmt = self.conn.prepare_cached(
                    "SELECT DISTINCT headword, normalized FROM entries e
                     JOIN dictionaries d ON d.id=e.dict_id
                     WHERE d.enabled=1 AND e.normalized >= ?1 AND e.normalized < ?2
                       AND LENGTH(e.normalized) BETWEEN ?3 AND ?4
                       AND e.headword NOT LIKE '@%'
                     LIMIT 20000",
                )?;
                let v = stmt
                    .query_map(params![first, hi, lo_len, hi_len], |r| {
                        Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
                    })?
                    .collect::<rusqlite::Result<Vec<_>>>()?;
                v
            }
            None => {
                let mut stmt = self.conn.prepare_cached(
                    "SELECT DISTINCT headword, normalized FROM entries e
                     JOIN dictionaries d ON d.id=e.dict_id
                     WHERE d.enabled=1 AND e.normalized >= ?1
                       AND LENGTH(e.normalized) BETWEEN ?2 AND ?3
                       AND e.headword NOT LIKE '@%'
                     LIMIT 20000",
                )?;
                let v = stmt
                    .query_map(params![first, lo_len, hi_len], |r| {
                        Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?))
                    })?
                    .collect::<rusqlite::Result<Vec<_>>>()?;
                v
            }
        };
        let mut scored: Vec<(usize, String)> = Vec::new();
        for (headword, normalized) in candidates {
            let d = levenshtein(&norm, &normalized, max_dist);
            if d <= max_dist {
                scored.push((d, headword));
            }
        }
        scored.sort_by(|a, b| a.0.cmp(&b.0).then_with(|| a.1.len().cmp(&b.1.len())));
        scored.dedup_by(|a, b| a.1 == b.1);
        Ok(scored.into_iter().take(limit).map(|(_, w)| w).collect())
    }

    /// Headwords immediately around `word` in sorted order (F3 邻近词, the
    /// "翻词典" continuity). Up to `count` before and `count` at-or-after,
    /// returned ascending. Index-backed (forward and reverse index walks).
    pub fn neighbors(&self, word: &str, count: usize) -> Result<Vec<String>> {
        let norm = normalize(word);
        let mut before: Vec<String> = {
            let mut stmt = self.conn.prepare_cached(
                "SELECT DISTINCT headword FROM entries e JOIN dictionaries d ON d.id=e.dict_id
                 WHERE d.enabled=1 AND e.normalized < ?1 AND e.headword NOT LIKE '@%'
                 ORDER BY e.normalized DESC LIMIT ?2",
            )?;
            let v = stmt
                .query_map(params![norm, count as i64], |r| r.get::<_, String>(0))?
                .collect::<rusqlite::Result<Vec<_>>>()?;
            v
        };
        before.reverse(); // back to ascending
        let after: Vec<String> = {
            let mut stmt = self.conn.prepare_cached(
                "SELECT DISTINCT headword FROM entries e JOIN dictionaries d ON d.id=e.dict_id
                 WHERE d.enabled=1 AND e.normalized >= ?1 AND e.headword NOT LIKE '@%'
                 ORDER BY e.normalized ASC LIMIT ?2",
            )?;
            let v = stmt
                .query_map(params![norm, (count + 1) as i64], |r| r.get::<_, String>(0))?
                .collect::<rusqlite::Result<Vec<_>>>()?;
            v
        };
        before.extend(after);
        Ok(before)
    }

    fn map_hit(r: &rusqlite::Row) -> rusqlite::Result<EntryHit> {
        Ok(EntryHit {
            dict_id: r.get(0)?,
            headword: r.get(1)?,
            record_offset: r.get::<_, i64>(2)? as u64,
            record_size: r.get::<_, i64>(3)? as u64,
        })
    }

    pub(crate) fn conn(&self) -> &Connection {
        &self.conn
    }
}

/// Length window bound for approximate matching (`len ± max_dist`).
fn target_bound(len: usize, max_dist: usize, low: bool) -> i64 {
    if low {
        len.saturating_sub(max_dist) as i64
    } else {
        (len + max_dist) as i64
    }
}

/// Exclusive upper bound for a prefix range scan: the smallest string strictly
/// greater than every string starting with `prefix`. `None` means unbounded
/// (the prefix's final characters are already at the top of Unicode).
fn prefix_upper(prefix: &str) -> Option<String> {
    let mut chars: Vec<char> = prefix.chars().collect();
    while let Some(last) = chars.pop() {
        let mut next = last as u32 + 1;
        // Skip the UTF-16 surrogate gap, which is not a valid scalar value.
        if (0xD800..=0xDFFF).contains(&next) {
            next = 0xE000;
        }
        if let Some(c) = char::from_u32(next) {
            chars.push(c);
            return Some(chars.into_iter().collect());
        }
        // `last` was char::MAX — drop it and carry into the previous char.
    }
    None
}

/// Levenshtein distance with early cutoff at `max` (returns `max+1` if exceeded).
pub fn levenshtein(a: &str, b: &str, max: usize) -> usize {
    let a: Vec<char> = a.chars().collect();
    let b: Vec<char> = b.chars().collect();
    if a.len().abs_diff(b.len()) > max {
        return max + 1;
    }
    let mut prev: Vec<usize> = (0..=b.len()).collect();
    let mut curr = vec![0usize; b.len() + 1];
    for (i, &ca) in a.iter().enumerate() {
        curr[0] = i + 1;
        let mut row_min = curr[0];
        for (j, &cb) in b.iter().enumerate() {
            let cost = if ca == cb { 0 } else { 1 };
            curr[j + 1] = (prev[j] + cost).min(prev[j + 1] + 1).min(curr[j] + 1);
            row_min = row_min.min(curr[j + 1]);
        }
        if row_min > max {
            return max + 1;
        }
        std::mem::swap(&mut prev, &mut curr);
    }
    prev[b.len()]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn levenshtein_basic() {
        assert_eq!(levenshtein("kitten", "sitting", 3), 3);
        assert_eq!(levenshtein("serene", "serena", 2), 1);
        assert_eq!(levenshtein("abc", "xyz", 2), 3); // 3 > max(2) → returns 3 (max+1)
    }

    #[test]
    fn prefix_upper_bounds() {
        // Only the final scalar is incremented (no carry unless it's char::MAX).
        assert_eq!(prefix_upper("word").as_deref(), Some("wore")); // 'd' → 'e'
        assert_eq!(prefix_upper("az").as_deref(), Some("a{")); // 'z' → '{'
        assert_eq!(prefix_upper("a").as_deref(), Some("b"));
        assert!(prefix_upper("").is_none());
        // Every entry starting with "word" sorts within [ "word", "wore" ).
        assert!("word0001000" >= "word");
        assert!("word0001000" < "wore");
    }

    #[test]
    fn registry_roundtrip() {
        let idx = Index::open_in_memory().unwrap();
        let id = idx
            .upsert_dictionary("Test", "/x/test.mdx", &["/x/test.mdd".into()], 3, "fp1")
            .unwrap();
        let got = idx.dictionary_by_path("/x/test.mdx").unwrap().unwrap();
        assert_eq!(got.id, id);
        assert_eq!(got.name, "Test");
        assert_eq!(got.mdd_paths, vec!["/x/test.mdd".to_string()]);
        assert!(got.enabled);
    }

    #[test]
    fn rename_survives_reimport() {
        let idx = Index::open_in_memory().unwrap();
        let id = idx
            .upsert_dictionary("Header Title", "/x/a.mdx", &[], 1, "fp1")
            .unwrap();
        idx.rename_dictionary(id, "我的牛津").unwrap();
        assert_eq!(
            idx.dictionary_by_path("/x/a.mdx").unwrap().unwrap().name,
            "我的牛津"
        );

        // The file changed → import re-runs upsert with a new header title, but
        // the user's display name must win.
        let again = idx
            .upsert_dictionary("New Header", "/x/a.mdx", &[], 2, "fp2")
            .unwrap();
        assert_eq!(again, id);
        assert_eq!(
            idx.dictionary_by_path("/x/a.mdx").unwrap().unwrap().name,
            "我的牛津"
        );
    }
}
