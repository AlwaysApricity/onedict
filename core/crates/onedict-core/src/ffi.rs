//! UniFFI surface (M2): the Swift↔Rust bridge (技术方案 §1).
//!
//! `OnedictEngine` wraps [`Library`] behind a `Mutex` so it is `Send + Sync`
//! (UniFFI objects are `Arc`-shared across threads). Methods are synchronous;
//! the Swift layer is expected to call them off the main thread (Swift
//! concurrency / a background actor), satisfying the "查询永不阻塞主线程"
//! requirement at the concurrency boundary. Errors cross as human-readable
//! strings (PRD §4.6), never codes.

use std::sync::Mutex;

use crate::error::Error;
use crate::library::{DictEntry, Library};
use crate::store::{Favorite, HistoryItem};
use crate::wiki::{WikiLang, WikiSummary};

/// Flat FFI error: only the human-readable message crosses the boundary.
#[derive(Debug, thiserror::Error, uniffi::Error)]
#[uniffi(flat_error)]
pub enum FfiError {
    #[error("{0}")]
    Message(String),
}

impl From<Error> for FfiError {
    fn from(e: Error) -> Self {
        FfiError::Message(e.to_string())
    }
}

type FfiResult<T> = std::result::Result<T, FfiError>;

// ---- record types (plain data crossing the boundary) -----------------------

#[derive(uniffi::Record)]
pub struct FfiDictInfo {
    pub id: i64,
    pub name: String,
    /// Absolute path of the `.mdx` this row indexes (inside the app library when
    /// the user chose to copy it there).
    pub path: String,
    pub entry_count: i64,
    pub enabled: bool,
    pub sort_order: i64,
    pub mdd_count: u32,
}

#[derive(uniffi::Record)]
pub struct FfiEntry {
    pub dict_id: i64,
    pub dict_name: String,
    pub headword: String,
    pub via_lemma: bool,
    pub html: String,
}

impl From<DictEntry> for FfiEntry {
    fn from(e: DictEntry) -> Self {
        FfiEntry {
            dict_id: e.dict_id,
            dict_name: e.dict_name,
            headword: e.headword,
            via_lemma: e.via_lemma,
            html: e.html,
        }
    }
}

#[derive(uniffi::Record)]
pub struct FfiResource {
    pub mime: String,
    pub bytes: Vec<u8>,
}

#[derive(uniffi::Record)]
pub struct FfiFavorite {
    pub id: i64,
    pub headword: String,
    pub dict_id: i64,
    pub source_app: String,
    pub created_at: String,
}

impl From<Favorite> for FfiFavorite {
    fn from(f: Favorite) -> Self {
        FfiFavorite {
            id: f.id,
            headword: f.headword,
            dict_id: f.dict_id,
            source_app: f.source_app,
            created_at: f.created_at,
        }
    }
}

#[derive(uniffi::Record)]
pub struct FfiHistoryItem {
    pub headword: String,
    pub queried_at: String,
}

impl From<HistoryItem> for FfiHistoryItem {
    fn from(h: HistoryItem) -> Self {
        FfiHistoryItem {
            headword: h.headword,
            queried_at: h.queried_at,
        }
    }
}

#[derive(uniffi::Record)]
pub struct FfiWiki {
    pub title: String,
    pub extract: String,
    pub thumbnail: Option<String>,
    pub page_url: String,
    pub lang: String,
}

impl From<WikiSummary> for FfiWiki {
    fn from(w: WikiSummary) -> Self {
        FfiWiki {
            title: w.title,
            extract: w.extract,
            thumbnail: w.thumbnail,
            page_url: w.page_url,
            lang: w.lang,
        }
    }
}

// ---- the engine object -----------------------------------------------------

#[derive(uniffi::Object)]
pub struct OnedictEngine {
    inner: Mutex<Library>,
}

#[uniffi::export]
impl OnedictEngine {
    /// Open (or create) a library at `data_dir`
    /// (`~/Library/Application Support/Onedict/`).
    #[uniffi::constructor]
    pub fn new(data_dir: String) -> FfiResult<std::sync::Arc<Self>> {
        let lib = Library::open(&data_dir)?;
        Ok(std::sync::Arc::new(OnedictEngine {
            inner: Mutex::new(lib),
        }))
    }

    /// The core version string (About screen).
    pub fn version(&self) -> String {
        crate::VERSION.to_string()
    }

    // ---- F1 import & management ----
    pub fn import(&self, mdx_path: String) -> FfiResult<i64> {
        Ok(self.inner.lock().unwrap().import(&mdx_path)?)
    }

    pub fn dictionaries(&self) -> FfiResult<Vec<FfiDictInfo>> {
        let rows = self.inner.lock().unwrap().dictionaries()?;
        Ok(rows
            .into_iter()
            .map(|d| FfiDictInfo {
                id: d.id,
                name: d.name,
                path: d.path,
                entry_count: d.entry_count,
                enabled: d.enabled,
                sort_order: d.sort_order,
                mdd_count: d.mdd_paths.len() as u32,
            })
            .collect())
    }

    pub fn set_enabled(&self, dict_id: i64, enabled: bool) -> FfiResult<()> {
        Ok(self.inner.lock().unwrap().set_enabled(dict_id, enabled)?)
    }

    /// Rename for display only — the dictionary files are never modified.
    pub fn rename_dictionary(&self, dict_id: i64, name: String) -> FfiResult<()> {
        Ok(self.inner.lock().unwrap().rename_dictionary(dict_id, &name)?)
    }

    pub fn reorder(&self, ordered_ids: Vec<i64>) -> FfiResult<()> {
        Ok(self.inner.lock().unwrap().reorder(&ordered_ids)?)
    }

    pub fn remove(&self, dict_id: i64) -> FfiResult<()> {
        Ok(self.inner.lock().unwrap().remove(dict_id)?)
    }

    // ---- F2 suggest / lookup ----
    pub fn suggest(&self, query: String, limit: u32) -> FfiResult<Vec<String>> {
        Ok(self.inner.lock().unwrap().suggest(&query, limit as usize)?)
    }

    pub fn did_you_mean(&self, query: String, limit: u32) -> FfiResult<Vec<String>> {
        Ok(self
            .inner
            .lock()
            .unwrap()
            .did_you_mean(&query, limit as usize)?)
    }

    /// Neighboring headwords around `word` for the 翻词典 left pane (F3).
    pub fn neighbors(&self, word: String, count: u32) -> FfiResult<Vec<String>> {
        Ok(self.inner.lock().unwrap().neighbors(&word, count as usize)?)
    }

    pub fn lookup(&self, word: String) -> FfiResult<Vec<FfiEntry>> {
        let entries = self.inner.lock().unwrap().lookup(&word)?;
        Ok(entries.into_iter().map(FfiEntry::from).collect())
    }

    /// Aggregated lookup rendered to a full WKWebView HTML page (§4). `None`
    /// when nothing matched (caller shows the "查无此词" state).
    pub fn render_page(
        &self,
        word: String,
        dark: bool,
        font_px: f32,
        smart_invert: bool,
    ) -> FfiResult<Option<String>> {
        Ok(self
            .inner
            .lock()
            .unwrap()
            .render_page(&word, dark, font_px, smart_invert)?)
    }

    /// Aggregated lookup + Wikipedia (F4). zh/en fetched only when enabled.
    pub fn render_page_ext(
        &self,
        word: String,
        dark: bool,
        font_px: f32,
        wiki_zh: bool,
        wiki_en: bool,
        smart_invert: bool,
    ) -> FfiResult<Option<String>> {
        Ok(self
            .inner
            .lock()
            .unwrap()
            .render_page_ext(&word, dark, font_px, wiki_zh, wiki_en, smart_invert)?)
    }

    /// Render ONE dictionary's entry for the 划词 HUD (R3): a compact, Shadow-DOM
    /// isolated page for the chosen dict. `None` when the word isn't in that dict.
    pub fn render_hud(
        &self,
        word: String,
        dict_id: i64,
        dark: bool,
        font_px: f32,
        smart_invert: bool,
    ) -> FfiResult<Option<String>> {
        Ok(self
            .inner
            .lock()
            .unwrap()
            .render_hud(&word, dict_id, dark, font_px, smart_invert)?)
    }

    // ---- §4 resource serving (onedict://) ----
    pub fn resource(&self, dict_id: i64, path: String) -> FfiResult<Option<FfiResource>> {
        let res = self.inner.lock().unwrap().resource(dict_id, &path)?;
        Ok(res.map(|(mime, bytes)| FfiResource {
            mime: mime.to_string(),
            bytes,
        }))
    }

    // ---- F7 favorites / F8 history ----
    pub fn toggle_favorite(
        &self,
        headword: String,
        dict_id: i64,
        source_app: String,
    ) -> FfiResult<bool> {
        Ok(self
            .inner
            .lock()
            .unwrap()
            .toggle_favorite(&headword, dict_id, &source_app)?)
    }

    pub fn is_favorited(&self, headword: String, dict_id: i64) -> FfiResult<bool> {
        Ok(self.inner.lock().unwrap().is_favorited(&headword, dict_id)?)
    }

    pub fn favorites(&self, filter: Option<String>) -> FfiResult<Vec<FfiFavorite>> {
        let favs = self
            .inner
            .lock()
            .unwrap()
            .favorites(filter.as_deref())?;
        Ok(favs.into_iter().map(FfiFavorite::from).collect())
    }

    pub fn record_history(&self, headword: String) -> FfiResult<()> {
        Ok(self.inner.lock().unwrap().record_history(&headword)?)
    }

    pub fn history(&self, limit: u32) -> FfiResult<Vec<FfiHistoryItem>> {
        let items = self.inner.lock().unwrap().history(limit as usize)?;
        Ok(items.into_iter().map(FfiHistoryItem::from).collect())
    }

    pub fn clear_history(&self) -> FfiResult<()> {
        Ok(self.inner.lock().unwrap().clear_history()?)
    }

    pub fn delete_history(&self, headword: String) -> FfiResult<()> {
        Ok(self.inner.lock().unwrap().delete_history(&headword)?)
    }

    // ---- F4 wiki ----
    pub fn wiki(&self, query: String, lang: String) -> FfiResult<Option<FfiWiki>> {
        let l = if lang.eq_ignore_ascii_case("zh") {
            WikiLang::Zh
        } else {
            WikiLang::En
        };
        let res = self.inner.lock().unwrap().wiki(&query, l)?;
        Ok(res.map(FfiWiki::from))
    }

    /// Warm the Wikipedia cache for `word` WITHOUT holding the Library mutex
    /// during the HTTP request, so foreground queries never serialize behind a
    /// slow wiki fetch. The lock is taken only for the brief cache read/write.
    pub fn prefetch_wiki(&self, word: String, wiki_zh: bool, wiki_en: bool) -> FfiResult<()> {
        for (enabled, lang) in [(wiki_zh, WikiLang::Zh), (wiki_en, WikiLang::En)] {
            if !enabled {
                continue;
            }
            let already = { self.inner.lock().unwrap().wiki_cached(&word, lang)? };
            if already.is_some() {
                continue;
            }
            // Network fetch happens here, with NO lock held.
            if let Ok(Some(summary)) = crate::wiki::fetch(&word, lang) {
                let _ = self.inner.lock().unwrap().wiki_store(&word, lang, &summary);
            }
        }
        Ok(())
    }
}
