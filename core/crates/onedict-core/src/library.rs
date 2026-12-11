//! `Library`: the high-level façade the UI drives (the future UniFFI surface).
//!
//! Owns the SQLite index and the set of open dictionaries, and implements
//! import (F1), suggestion + aggregated lookup (F2/F3), resource serving for
//! the `onedict://` scheme (§4), plus favorites/history/wiki passthroughs.

use std::fs;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

use serde::{Deserialize, Serialize};

use crate::error::{Error, Result};
use crate::index::{DictRow, Index};
use crate::mdict::Mdict;
use crate::server::{self, guess_mime, link_redirect, RenderEntry, RenderOptions};
use crate::store;
use crate::wiki::{self, WikiLang, WikiSummary};
use crate::{lemmatize, normalize::normalize};

const MAX_LINK_DEPTH: u32 = 8;

/// One dictionary's contribution to an aggregated lookup.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct DictEntry {
    pub dict_id: i64,
    pub dict_name: String,
    pub headword: String,
    /// `true` when reached via word-form reduction (F2 marks "词形还原").
    pub via_lemma: bool,
    pub html: String,
}

struct LoadedDict {
    row: DictRow,
    mdx: Mdict,
    mdds: Vec<Mdict>,
    /// Same-basename `foo.css` / `foo.js` beside `foo.mdx` (the MDict/欧路
    /// convention): the dictionary's global stylesheet & script, auto-injected
    /// into every entry. Loaded once at open; `None` when absent.
    extra_css: Option<String>,
    extra_js: Option<String>,
}

impl LoadedDict {
    /// Wrap an entry body with the dict's same-basename CSS/JS so it renders
    /// exactly as MDict/欧路/GoldenDict show it. Shadow-DOM isolation (in the
    /// renderer) keeps the `<style>` scoped to this dictionary's section.
    fn with_assets(&self, body: String) -> String {
        let css = self
            .extra_css
            .as_deref()
            .map(|c| format!("<style>{c}</style>"))
            .unwrap_or_default();
        let js = self
            .extra_js
            .as_deref()
            .map(|j| format!("<script>{j}</script>"))
            .unwrap_or_default();
        if css.is_empty() && js.is_empty() {
            body
        } else {
            format!("{css}{body}{js}")
        }
    }
}

pub struct Library {
    data_dir: PathBuf,
    index: Index,
    dicts: Vec<LoadedDict>,
}

impl Library {
    /// Open a library rooted at `data_dir` (default
    /// `~/Library/Application Support/Onedict/`), loading all registered
    /// dictionaries. Dictionaries whose files have vanished are skipped, not fatal.
    pub fn open<P: AsRef<Path>>(data_dir: P) -> Result<Library> {
        let data_dir = data_dir.as_ref().to_path_buf();
        fs::create_dir_all(&data_dir)?;
        let index = Index::open(data_dir.join("onedict.db"))?;
        let mut lib = Library {
            data_dir,
            index,
            dicts: Vec::new(),
        };
        for row in lib.index.dictionaries()? {
            if let Ok(loaded) = load_dict(row) {
                lib.dicts.push(loaded);
            }
        }
        lib.sort_loaded();
        Ok(lib)
    }

    pub fn data_dir(&self) -> &Path {
        &self.data_dir
    }

    // ---- F1 import & management -------------------------------------------

    /// Import an `.mdx` (auto-associating `.mdd` / `.N.mdd`). If the file is
    /// unchanged since last import (path+mtime+size fingerprint), the cached
    /// index is reused and only the in-memory handle is (re)opened.
    pub fn import<P: AsRef<Path>>(&mut self, mdx_path: P) -> Result<i64> {
        let mdx_path = mdx_path.as_ref();
        let path_str = path_string(mdx_path);
        let fp = fingerprint(mdx_path)?;

        if let Some(existing) = self.index.dictionary_by_path(&path_str)? {
            if existing.fingerprint == fp {
                self.ensure_loaded(&existing)?;
                return Ok(existing.id);
            }
        }

        let mdx = Mdict::open_mdx(mdx_path)?;
        let name = mdx
            .header
            .title()
            .map(str::to_string)
            .filter(|s| is_meaningful_title(s))
            .unwrap_or_else(|| file_stem(mdx_path));
        let mdd_paths = discover_mdds(mdx_path);
        let entry_count = mdx.entry_count() as i64;

        let id = self
            .index
            .upsert_dictionary(&name, &path_str, &mdd_paths, entry_count, &fp)?;
        self.index.index_entries(id, &mdx)?;

        let mdds = mdd_paths
            .iter()
            .filter_map(|p| Mdict::open_mdd(p).ok())
            .collect();
        let row = self
            .index
            .dictionary_by_path(&path_str)?
            .ok_or(Error::Other("导入后未能读回词典记录".into()))?;
        self.dicts.retain(|d| d.row.id != id);
        let mdx_path = Path::new(&path_str);
        let extra_css = read_sibling_asset(mdx_path, "css");
        let extra_js = read_sibling_asset(mdx_path, "js");
        self.dicts.push(LoadedDict { row, mdx, mdds, extra_css, extra_js });
        self.sort_loaded();
        Ok(id)
    }

    fn ensure_loaded(&mut self, row: &DictRow) -> Result<()> {
        if self.dicts.iter().any(|d| d.row.id == row.id) {
            return Ok(());
        }
        if let Ok(loaded) = load_dict(row.clone()) {
            self.dicts.push(loaded);
            self.sort_loaded();
        }
        Ok(())
    }

    pub fn dictionaries(&self) -> Result<Vec<DictRow>> {
        self.index.dictionaries()
    }

    pub fn set_enabled(&mut self, dict_id: i64, enabled: bool) -> Result<()> {
        self.index.set_enabled(dict_id, enabled)?;
        if let Some(d) = self.dicts.iter_mut().find(|d| d.row.id == dict_id) {
            d.row.enabled = enabled;
        }
        Ok(())
    }

    pub fn reorder(&mut self, ordered_ids: &[i64]) -> Result<()> {
        self.index.reorder(ordered_ids)?;
        for (i, id) in ordered_ids.iter().enumerate() {
            if let Some(d) = self.dicts.iter_mut().find(|d| d.row.id == *id) {
                d.row.sort_order = i as i64;
            }
        }
        self.sort_loaded();
        Ok(())
    }

    pub fn remove(&mut self, dict_id: i64) -> Result<()> {
        self.index.delete_dictionary(dict_id)?;
        self.dicts.retain(|d| d.row.id != dict_id);
        Ok(())
    }

    /// Rename a dictionary for display only (the `.mdx/.mdd` files are untouched).
    pub fn rename_dictionary(&mut self, dict_id: i64, name: &str) -> Result<()> {
        let name = name.trim();
        if name.is_empty() {
            return Err(Error::Other("词典名称不能为空".into()));
        }
        self.index.rename_dictionary(dict_id, name)?;
        if let Some(d) = self.dicts.iter_mut().find(|d| d.row.id == dict_id) {
            d.row.name = name.to_string();
        }
        Ok(())
    }

    // ---- F2 suggestion / lookup -------------------------------------------

    /// Prefix suggestions (or wildcard results if the query holds `*`/`?`).
    pub fn suggest(&self, query: &str, limit: usize) -> Result<Vec<String>> {
        if query.contains('*') || query.contains('?') {
            self.index.wildcard(query, limit)
        } else {
            self.index.prefix(query, limit)
        }
    }

    /// Near-miss suggestions (edit distance ≤ 2) for a not-found query (F2).
    pub fn did_you_mean(&self, query: &str, limit: usize) -> Result<Vec<String>> {
        self.index.suggest(query, 2, limit)
    }

    /// Neighboring headwords around `word` (F3 邻近词 / 翻词典).
    pub fn neighbors(&self, word: &str, count: usize) -> Result<Vec<String>> {
        self.index.neighbors(word, count)
    }

    /// Aggregated lookup across enabled dictionaries, in user order (F2/F3).
    /// Follows `@@@LINK=` redirects and falls back to word-form reduction.
    pub fn lookup(&self, word: &str) -> Result<Vec<DictEntry>> {
        let mut out = Vec::new();
        for d in &self.dicts {
            if !d.row.enabled {
                continue;
            }
            let mut via_lemma = false;
            let mut hits = self.index.exact_in_dict(d.row.id, word)?;
            if hits.is_empty() {
                // Try word-form reduction (F2 marks these "词形还原").
                for cand in lemmatize::candidates(&word.to_ascii_lowercase()) {
                    let c = self.index.exact_in_dict(d.row.id, &cand)?;
                    if !c.is_empty() {
                        hits = c;
                        via_lemma = true;
                        break;
                    }
                }
            }
            // Dedup on the RESOLVED offset: a `@@@LINK=` alias and its target (or
            // two headwords pointing at one record) otherwise render as duplicate
            // sections — e.g. Cambridge's "think" alias + "Think" grammar article.
            let mut seen_offsets = Vec::new();
            for h in hits {
                let Some((resolved, html)) = self.resolve_record(d, h.record_offset, 0)? else {
                    continue;
                };
                if seen_offsets.contains(&resolved) {
                    continue;
                }
                seen_offsets.push(resolved);
                out.push(DictEntry {
                    dict_id: d.row.id,
                    dict_name: d.row.name.clone(),
                    headword: h.headword,
                    via_lemma,
                    html: d.with_assets(html), // inject same-basename css/js
                });
            }
        }
        Ok(out)
    }

    /// Resolve a record, chasing `@@@LINK=` redirects within the same dict.
    /// Returns `(resolved_offset, html)` — the offset is the FINAL record after
    /// chasing redirects, so callers can dedup a `@@@LINK=` alias against its
    /// target (see `lookup`).
    fn resolve_record(&self, d: &LoadedDict, offset: u64, depth: u32) -> Result<Option<(u64, String)>> {
        if depth > MAX_LINK_DEPTH {
            return Ok(None);
        }
        let text = d.mdx.record_text(offset)?;
        if let Some(target) = link_redirect(&text) {
            let norm = normalize(&target);
            let hits = self.index.exact_in_dict(d.row.id, &norm)?;
            if let Some(h) = hits.into_iter().find(|h| h.record_offset != offset) {
                return self.resolve_record(d, h.record_offset, depth + 1);
            }
            return Ok(None);
        }
        Ok(Some((offset, text)))
    }

    /// `<script src>` code referenced by an entry, resolved from the dictionary's
    /// `.mdd` volumes or the files beside the `.mdx`.
    ///
    /// Bundled into the render payload because the page itself cannot fetch it
    /// (`connect-src 'none'`), and a bare `<script src>` would run against the
    /// page's own `document`, which cannot see the entry's Shadow root.
    fn entry_scripts(&self, dict_id: i64, html: &str) -> Vec<(String, String)> {
        let mut out = Vec::new();
        let mut seen = std::collections::HashSet::new();
        for src in crate::server::scan_script_srcs(html) {
            if !seen.insert(src.clone()) {
                continue;
            }
            if let Ok(Some((_mime, bytes))) = self.resource(dict_id, &src) {
                match String::from_utf8(bytes) {
                    Ok(code) if !code.trim().is_empty() => out.push((src, code)),
                    Ok(_) => {}
                    Err(_) => continue, // binary "script" — ignore
                }
            }
        }
        out
    }

    /// Aggregated lookup rendered to a full WKWebView page (§4): each entry
    /// isolated in its own Shadow DOM, dictionary brand colors applied, dark
    /// mode + font size injected. `None` when nothing matched.
    pub fn render_page(
        &self,
        word: &str,
        dark: bool,
        font_px: f32,
        smart_invert: bool,
    ) -> Result<Option<String>> {
        let entries = self.lookup(word)?;
        if entries.is_empty() {
            return Ok(None);
        }
        let render_entries: Vec<RenderEntry> = entries
            .into_iter()
            .map(|e| {
                let scripts = self.entry_scripts(e.dict_id, &e.html);
                RenderEntry {
                    brand_color: server::brand_color(&e.dict_name, dark).to_string(),
                    dict_id: e.dict_id,
                    dict_name: e.dict_name,
                    html: e.html,
                    scripts,
                }
            })
            .collect();
        let opts = RenderOptions {
            font_size_px: font_px,
            dark,
            smart_invert,
            compact: false,
        };
        Ok(Some(server::render_aggregate(&render_entries, &opts)))
    }

    /// Like `render_page` but also appends Wikipedia sections (F4). zh/en are the
    /// two built-in online "dictionaries"; each is fetched only when enabled and
    /// silently omitted on a cache miss / offline / timeout (never blocks or
    /// errors the local result). Wiki sections sort last, per spec.
    pub fn render_page_ext(
        &self,
        word: &str,
        dark: bool,
        font_px: f32,
        wiki_zh: bool,
        wiki_en: bool,
        smart_invert: bool,
    ) -> Result<Option<String>> {
        let entries = self.lookup(word)?;
        let mut render_entries: Vec<RenderEntry> = entries
            .into_iter()
            .map(|e| {
                let scripts = self.entry_scripts(e.dict_id, &e.html);
                RenderEntry {
                    brand_color: server::brand_color(&e.dict_name, dark).to_string(),
                    dict_id: e.dict_id,
                    dict_name: e.dict_name,
                    html: e.html,
                    scripts,
                }
            })
            .collect();

        for (enabled, lang, id) in [
            (wiki_zh, crate::wiki::WikiLang::Zh, -1i64),
            (wiki_en, crate::wiki::WikiLang::En, -2i64),
        ] {
            if !enabled {
                continue;
            }
            // Cache-only: never do a network fetch while the Library mutex is
            // held (that would serialize all queries behind it). The network
            // happens lock-free in `prefetch_wiki`.
            if let Ok(Some(w)) = crate::wiki::cached(self.index.conn(), word, lang) {
                render_entries.push(RenderEntry {
                    dict_id: id,
                    dict_name: lang.display_name().to_string(),
                    brand_color: server::brand_color("维基", dark).to_string(),
                    html: server::wiki_card_html(&w),
                    scripts: Vec::new(),
                });
            }
        }

        if render_entries.is_empty() {
            return Ok(None);
        }
        let opts = RenderOptions {
            font_size_px: font_px,
            dark,
            smart_invert,
            compact: false,
        };
        Ok(Some(server::render_aggregate(&render_entries, &opts)))
    }

    /// Render ONE dictionary's entry for the 划词 HUD (R3 · §4.5): the same
    /// Shadow-DOM isolated shell as the main view, but a single dict and `compact`
    /// (no dict-name head — the HUD chrome already names it and shows a switcher).
    /// Returns `None` when the word has no entry in that dictionary.
    pub fn render_hud(
        &self,
        word: &str,
        dict_id: i64,
        dark: bool,
        font_px: f32,
        smart_invert: bool,
    ) -> Result<Option<String>> {
        let Some(e) = self.lookup(word)?.into_iter().find(|e| e.dict_id == dict_id) else {
            return Ok(None);
        };
        let scripts = self.entry_scripts(e.dict_id, &e.html);
        let render_entries = vec![RenderEntry {
            brand_color: server::brand_color(&e.dict_name, dark).to_string(),
            dict_id: e.dict_id,
            dict_name: e.dict_name,
            html: e.html,
            scripts,
        }];
        let opts = RenderOptions {
            font_size_px: font_px,
            dark,
            smart_invert,
            compact: true,
        };
        Ok(Some(server::render_aggregate(&render_entries, &opts)))
    }

    // ---- §4 resource serving (onedict://) ---------------------------------

    /// Serve an MDD resource for a given dictionary: returns `(mime, bytes)`.
    /// Searches the dictionary's associated `.mdd` volumes in order.
    pub fn resource(&self, dict_id: i64, path: &str) -> Result<Option<(&'static str, Vec<u8>)>> {
        let Some(d) = self.dicts.iter().find(|d| d.row.id == dict_id) else {
            return Ok(None);
        };
        for mdd in &d.mdds {
            if let Some(bytes) = mdd.resource(path)? {
                return Ok(Some((guess_mime(path), bytes)));
            }
        }
        // Fallback: many dictionaries ship loose resources (css/js/img/fonts)
        // BESIDE the .mdx, referenced by name and NOT packed into any .mdd —
        // e.g. LDOCE's `ldoce6ec.css`. Serve them from disk, like GoldenDict.
        if let Some(bytes) = read_loose_resource(&d.row.path, path) {
            return Ok(Some((guess_mime(path), bytes)));
        }
        Ok(None)
    }

    // ---- F7 favorites / F8 history ----------------------------------------

    pub fn toggle_favorite(&self, headword: &str, dict_id: i64, source_app: &str) -> Result<bool> {
        store::toggle_favorite(self.index.conn(), headword, dict_id, source_app)
    }

    pub fn is_favorited(&self, headword: &str, dict_id: i64) -> Result<bool> {
        store::is_favorited(self.index.conn(), headword, dict_id)
    }

    pub fn favorites(&self, filter: Option<&str>) -> Result<Vec<store::Favorite>> {
        store::list_favorites(self.index.conn(), filter)
    }

    pub fn record_history(&self, headword: &str) -> Result<()> {
        store::record_history(self.index.conn(), headword)
    }

    pub fn history(&self, limit: usize) -> Result<Vec<store::HistoryItem>> {
        store::list_history(self.index.conn(), limit)
    }

    pub fn clear_history(&self) -> Result<()> {
        store::clear_history(self.index.conn())
    }

    pub fn delete_history(&self, headword: &str) -> Result<()> {
        store::delete_history(self.index.conn(), headword)
    }

    // ---- F4 wiki -----------------------------------------------------------

    /// Wikipedia summary (cache-first; offline → `Ok(None)`, silently hidden).
    pub fn wiki(&self, query: &str, lang: WikiLang) -> Result<Option<WikiSummary>> {
        wiki::lookup(self.index.conn(), query, lang)
    }

    /// Cache-only read (brief lock) — used by the lock-free prefetch path.
    pub fn wiki_cached(&self, query: &str, lang: WikiLang) -> Result<Option<WikiSummary>> {
        wiki::cached(self.index.conn(), query, lang)
    }

    /// Store a fetched summary (brief lock) — used after a lock-free network fetch.
    pub fn wiki_store(&self, query: &str, lang: WikiLang, s: &WikiSummary) -> Result<()> {
        wiki::store_cache(self.index.conn(), query, lang, s)
    }

    fn sort_loaded(&mut self) {
        self.dicts.sort_by_key(|d| d.row.sort_order);
    }
}

// ---- helpers ---------------------------------------------------------------

fn load_dict(row: DictRow) -> Result<LoadedDict> {
    let mdx = Mdict::open_mdx(&row.path)?;
    let mdds = row
        .mdd_paths
        .iter()
        .filter_map(|p| Mdict::open_mdd(p).ok())
        .collect();
    let mdx_path = Path::new(&row.path);
    let extra_css = read_sibling_asset(mdx_path, "css");
    let extra_js = read_sibling_asset(mdx_path, "js");
    Ok(LoadedDict { row, mdx, mdds, extra_css, extra_js })
}

/// Read a same-basename sibling asset (`foo.css` next to `foo.mdx`). Capped so a
/// pathological file can't bloat every rendered entry; invalid UTF-8 is skipped.
fn read_sibling_asset(mdx_path: &Path, ext: &str) -> Option<String> {
    const MAX: u64 = 2 * 1024 * 1024; // 2 MiB is far above any real dict CSS/JS
    let path = mdx_path.with_extension(ext);
    let meta = fs::metadata(&path).ok()?;
    if !meta.is_file() || meta.len() > MAX {
        return None;
    }
    fs::read_to_string(&path).ok().filter(|s| !s.trim().is_empty())
}

/// Serve a loose resource referenced by an entry (e.g. `<link href="ldoce6ec.css">`)
/// from the dictionary's own folder. Guards against path traversal: the resolved
/// path must stay inside the dict directory.
fn read_loose_resource(mdx_path: &str, resource_path: &str) -> Option<Vec<u8>> {
    const MAX: u64 = 16 * 1024 * 1024; // fonts/images can be a few MB
    let dir = Path::new(mdx_path).parent()?;
    // Normalize the URL-ish path: drop leading slashes, unify separators, and
    // refuse any `.`/`..` component so it can't escape the dict folder.
    let rel = resource_path.trim_start_matches(['/', '\\']).replace('\\', "/");
    if rel.is_empty() || rel.split('/').any(|c| c.is_empty() || c == "." || c == "..") {
        return None;
    }
    let full = dir.join(&rel).canonicalize().ok()?;
    let base = dir.canonicalize().ok()?;
    if !full.starts_with(&base) {
        return None; // symlink / traversal escape
    }
    let meta = fs::metadata(&full).ok()?;
    if !meta.is_file() || meta.len() > MAX {
        return None;
    }
    fs::read(&full).ok()
}

fn path_string(p: &Path) -> String {
    fs::canonicalize(p)
        .unwrap_or_else(|_| p.to_path_buf())
        .to_string_lossy()
        .into_owned()
}

fn file_stem(p: &Path) -> String {
    p.file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_else(|| "词典".into())
}

/// A header title is trustworthy only when it isn't an MDX-tool placeholder —
/// many dicts ship "Title (No HTML code allowed)", leave it blank, or stuff HTML
/// in it. In those cases fall back to the filename (matches 欧路/GoldenDict).
fn is_meaningful_title(t: &str) -> bool {
    let s = t.trim();
    if s.is_empty() || s.chars().count() > 80 || s.contains('<') {
        return false;
    }
    let low = s.to_ascii_lowercase();
    if low.contains("no html code") {
        return false;
    }
    !matches!(low.as_str(), "title" | "untitled" | "unnamed" | "无标题" | "未命名")
}

fn fingerprint(p: &Path) -> Result<String> {
    let m = fs::metadata(p)?;
    let mtime = m
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs())
        .unwrap_or(0);
    Ok(format!("{}:{}", mtime, m.len()))
}

/// Discover `foo.mdd`, `foo.1.mdd`, `foo.2.mdd`, … alongside `foo.mdx`.
fn discover_mdds(mdx_path: &Path) -> Vec<String> {
    let mut out = Vec::new();
    let stem = match mdx_path.file_stem() {
        Some(s) => s.to_string_lossy().into_owned(),
        None => return out,
    };
    let dir = mdx_path.parent().unwrap_or_else(|| Path::new("."));

    let plain = dir.join(format!("{stem}.mdd"));
    if plain.exists() {
        out.push(path_string(&plain));
    }
    for n in 1..=32 {
        let vol = dir.join(format!("{stem}.{n}.mdd"));
        if vol.exists() {
            out.push(path_string(&vol));
        } else if n > 1 {
            // Volumes are contiguous; stop at the first gap after .1.
            break;
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn placeholder_titles_fall_back_to_filename() {
        // Real dictionaries ship these junk header titles — must be rejected so
        // the filename is used instead (e.g. 吴光华汉英's "Title (No HTML...)").
        assert!(!is_meaningful_title("Title (No HTML code allowed)"));
        assert!(!is_meaningful_title("  "));
        assert!(!is_meaningful_title("Untitled"));
        assert!(!is_meaningful_title("无标题"));
        assert!(!is_meaningful_title("<div>whatever</div>"));
        // Genuine names pass through.
        assert!(is_meaningful_title("牛津高阶英汉双解词典"));
        assert!(is_meaningful_title("Collins COBUILD"));
    }

    #[test]
    fn discover_is_stable_without_files() {
        // No files on disk → empty, never panics.
        let v = discover_mdds(Path::new("/nonexistent/foo.mdx"));
        assert!(v.is_empty());
    }
}
