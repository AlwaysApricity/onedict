//! Favorites (F7) and history (F8). Operates on the shared `onedict.db`
//! connection owned by [`crate::index::Index`]. Local only, never uploaded.

use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};

use crate::error::Result;

/// A favorite (生词本) row. `source_scene` is "主窗口" or "划词 · <App 名>".
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Favorite {
    pub id: i64,
    pub headword: String,
    pub dict_id: i64,
    pub source_app: String,
    pub created_at: String,
}

/// A history entry.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct HistoryItem {
    pub headword: String,
    pub queried_at: String,
}

// ---- favorites -------------------------------------------------------------

/// Add a favorite (no-op-ish if the same headword+dict already exists → we keep
/// one row, refreshing its timestamp so it sorts to the top).
pub fn add_favorite(
    conn: &Connection,
    headword: &str,
    dict_id: i64,
    source_app: &str,
) -> Result<()> {
    conn.execute(
        "DELETE FROM favorites WHERE headword=?1 AND dict_id=?2",
        params![headword, dict_id],
    )?;
    conn.execute(
        "INSERT INTO favorites(headword, dict_id, source_app, context)
         VALUES(?1, ?2, ?3, NULL)",
        params![headword, dict_id, source_app],
    )?;
    Ok(())
}

pub fn remove_favorite(conn: &Connection, headword: &str, dict_id: i64) -> Result<()> {
    conn.execute(
        "DELETE FROM favorites WHERE headword=?1 AND dict_id=?2",
        params![headword, dict_id],
    )?;
    Ok(())
}

pub fn is_favorited(conn: &Connection, headword: &str, dict_id: i64) -> Result<bool> {
    let n: i64 = conn.query_row(
        "SELECT COUNT(*) FROM favorites WHERE headword=?1 AND dict_id=?2",
        params![headword, dict_id],
        |r| r.get(0),
    )?;
    Ok(n > 0)
}

/// Toggle; returns the new state (`true` = now favorited).
pub fn toggle_favorite(
    conn: &Connection,
    headword: &str,
    dict_id: i64,
    source_app: &str,
) -> Result<bool> {
    if is_favorited(conn, headword, dict_id)? {
        remove_favorite(conn, headword, dict_id)?;
        Ok(false)
    } else {
        add_favorite(conn, headword, dict_id, source_app)?;
        Ok(true)
    }
}

/// All favorites, newest first. `filter` (optional) matches the headword.
pub fn list_favorites(conn: &Connection, filter: Option<&str>) -> Result<Vec<Favorite>> {
    let like = filter.map(|f| format!("%{f}%"));
    let mut stmt = conn.prepare(
        "SELECT id, headword, dict_id, COALESCE(source_app,''), created_at
         FROM favorites
         WHERE (?1 IS NULL OR headword LIKE ?1)
         ORDER BY created_at DESC, id DESC",
    )?;
    let rows = stmt.query_map(params![like], |r| {
        Ok(Favorite {
            id: r.get(0)?,
            headword: r.get(1)?,
            dict_id: r.get(2)?,
            source_app: r.get(3)?,
            created_at: r.get(4)?,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
}

// ---- history ---------------------------------------------------------------

/// Record a query, de-duplicating to the top (F8: 去重置顶).
pub fn record_history(conn: &Connection, headword: &str) -> Result<()> {
    conn.execute("DELETE FROM history WHERE headword=?1", params![headword])?;
    conn.execute(
        "INSERT INTO history(headword, queried_at) VALUES(?1, datetime('now','localtime'))",
        params![headword],
    )?;
    Ok(())
}

pub fn list_history(conn: &Connection, limit: usize) -> Result<Vec<HistoryItem>> {
    let mut stmt = conn.prepare(
        "SELECT headword, queried_at FROM history ORDER BY queried_at DESC, rowid DESC LIMIT ?1",
    )?;
    let rows = stmt.query_map(params![limit as i64], |r| {
        Ok(HistoryItem {
            headword: r.get(0)?,
            queried_at: r.get(1)?,
        })
    })?;
    Ok(rows.collect::<rusqlite::Result<Vec<_>>>()?)
}

pub fn clear_history(conn: &Connection) -> Result<()> {
    conn.execute("DELETE FROM history", [])?;
    Ok(())
}

/// Remove a single history entry (F8, per-item delete from the idle sidebar).
pub fn delete_history(conn: &Connection, headword: &str) -> Result<()> {
    conn.execute("DELETE FROM history WHERE headword=?1", [headword])?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::index::Index;

    #[test]
    fn favorites_toggle_and_list() {
        let idx = Index::open_in_memory().unwrap();
        let c = idx.conn();
        assert!(toggle_favorite(c, "serendipity", 1, "主窗口").unwrap());
        assert!(is_favorited(c, "serendipity", 1).unwrap());
        assert_eq!(list_favorites(c, None).unwrap().len(), 1);
        assert!(!toggle_favorite(c, "serendipity", 1, "主窗口").unwrap());
        assert!(list_favorites(c, None).unwrap().is_empty());
    }

    #[test]
    fn history_dedup_to_top() {
        let idx = Index::open_in_memory().unwrap();
        let c = idx.conn();
        record_history(c, "alpha").unwrap();
        record_history(c, "beta").unwrap();
        record_history(c, "alpha").unwrap(); // moves alpha to top
        let h = list_history(c, 10).unwrap();
        assert_eq!(h.len(), 2);
        assert_eq!(h[0].headword, "alpha");
    }

    #[test]
    fn delete_history_removes_one_item() {
        let idx = Index::open_in_memory().unwrap();
        let c = idx.conn();
        record_history(c, "alpha").unwrap();
        record_history(c, "beta").unwrap();
        delete_history(c, "alpha").unwrap();
        let h = list_history(c, 10).unwrap();
        assert_eq!(h.len(), 1);
        assert_eq!(h[0].headword, "beta");
        // Deleting a non-existent item is a harmless no-op.
        delete_history(c, "gamma").unwrap();
        assert_eq!(list_history(c, 10).unwrap().len(), 1);
    }
}
