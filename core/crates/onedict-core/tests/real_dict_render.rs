//! Real-dictionary render audit (TODO R12): open an *actual* imported library
//! and assert the aggregated render is well-formed on REAL entry HTML — exactly
//! the class of input that slipped past the synthetic unit tests and produced
//! the "展示混乱" (`</script>` breakout) regression.
//!
//! Gated behind env so the default `cargo test` stays hermetic and offline:
//!
//! ```sh
//! ONEDICT_REAL_LIB=<library-dir> ONEDICT_REAL_WORD=hello \
//!   cargo test --test real_dict_render -- --nocapture
//! ```
//!
//! `<library-dir>` contains `onedict.db`. Point it at a COPY of the app's
//! `~/Library/Application Support/Onedict` so the live database is never touched.

use onedict_core::Library;
use std::path::PathBuf;

#[test]
fn real_entry_renders_without_script_breakout() {
    let Some(dir) = std::env::var_os("ONEDICT_REAL_LIB").map(PathBuf::from) else {
        eprintln!("skip: set ONEDICT_REAL_LIB=<library data dir> to run the real-dictionary audit");
        return;
    };
    let word = std::env::var("ONEDICT_REAL_WORD").unwrap_or_else(|_| "hello".into());

    let lib = Library::open(&dir).expect("open library");
    let hits = lib.lookup(&word).expect("lookup");
    assert!(
        !hits.is_empty(),
        "no hits for '{word}' — choose a word your dictionaries contain via ONEDICT_REAL_WORD"
    );

    let page = lib
        .render_page(&word, false, 17.0, true)
        .expect("render")
        .expect("some page");

    if let Some(out) = std::env::var_os("ONEDICT_DUMP") {
        std::fs::write(&out, &page).expect("dump page");
        eprintln!("dumped rendered page → {}", PathBuf::from(&out).display());
    }

    // 1) The fix path is active: the payload is base64-decoded at runtime, and
    //    the old vulnerable `var data={…json…}` inline pattern is gone.
    assert!(page.contains("atob("), "render must base64-decode its payload");
    assert!(
        !page.contains("var data={"),
        "old un-encoded payload pattern must not return"
    );

    // 2) Exactly one </script> survives — our bootstrap. A real entry containing
    //    a literal </script> would, under the old code, close our <script> early
    //    and inflate this count; base64 makes that impossible.
    let closers = page.matches("</script>").count();
    assert_eq!(
        closers, 1,
        "expected exactly one </script> (bootstrap); got {closers} — breakout regressed"
    );

    // 3) One Shadow-host mount point per hit, so every dictionary section shows.
    let hosts = page.matches("class=\"od-host\"").count();
    assert_eq!(hosts, hits.len(), "one .od-host per dictionary hit");

    // 4) If a real entry actually contains </script>, prove it does NOT appear
    //    verbatim in the shell — it must exist only base64-encoded.
    if let Some(h) = hits.iter().find(|h| h.html.contains("</script>")) {
        let idx = h.html.find("</script>").unwrap();
        let start = idx.saturating_sub(12);
        let end = (idx + 9).min(h.html.len());
        let needle = &h.html[start..end];
        assert!(
            !page.contains(needle),
            "raw dict HTML around </script> leaked into the page: {needle:?}"
        );
        eprintln!("✓ '{word}': a real entry contained </script>; confirmed no verbatim leak");
    }

    // 5) Resource path (F #2 音标图片 / CSS / audio): every relative src/href a
    //    real entry references must resolve to bytes over the same path the
    //    onedict:// scheme handler uses (`/foo.png` → MDD `\foo.png`). We check
    //    the first few per hit — enough to prove IPA glyphs & stylesheets load.
    let mut checked = 0usize;
    for h in &hits {
        for target in relative_refs(&h.html).into_iter().take(4) {
            let path = format!("/{}", target.trim_start_matches('/'));
            match lib.resource(h.dict_id, &path) {
                Ok(Some((mime, bytes))) => {
                    assert!(!bytes.is_empty(), "empty resource for {path}");
                    checked += 1;
                    eprintln!("  ✓ resource {path} → {} bytes ({mime})", bytes.len());
                }
                Ok(None) => eprintln!("  · resource {path} not in MDD (may be optional)"),
                Err(e) => panic!("resource error for {path}: {e:?}"),
            }
        }
    }

    eprintln!(
        "✓ real-dict render OK: {} hit(s), {} .od-host, {} </script>, {} resource(s) resolved",
        hits.len(),
        hosts,
        closers,
        checked
    );
}

/// Reordering the library must change the order lookups come back in (F #5:
/// "排序后查词栏不按排序顺序展示"). Proves the exact core path the drag-to-reorder
/// UI drives: `reorder(ids)` → `lookup` yields sections in the new order.
#[test]
fn real_lib_reorder_changes_lookup_order() {
    let Some(dir) = std::env::var_os("ONEDICT_REAL_LIB").map(PathBuf::from) else {
        eprintln!("skip: set ONEDICT_REAL_LIB to run the reorder audit");
        return;
    };
    let word = std::env::var("ONEDICT_REAL_WORD").unwrap_or_else(|_| "hello".into());

    let mut lib = Library::open(&dir).expect("open library");
    let enabled: Vec<i64> = lib
        .dictionaries()
        .expect("dicts")
        .into_iter()
        .filter(|d| d.enabled)
        .map(|d| d.id)
        .collect();
    if enabled.len() < 2 {
        eprintln!("skip: need ≥2 enabled dictionaries to test ordering");
        return;
    }

    let head_dict = |lib: &Library| -> i64 { lib.lookup(&word).expect("lookup")[0].dict_id };
    let original_head = head_dict(&lib);

    // Reverse the order; the first section must now come from a different dict.
    let reversed: Vec<i64> = enabled.iter().rev().copied().collect();
    lib.reorder(&reversed).expect("reorder");
    let new_head = head_dict(&lib);
    assert_eq!(
        new_head, reversed[0],
        "after reorder, the first lookup section must be the new top dictionary"
    );
    assert_ne!(
        new_head, original_head,
        "reordering two distinct dicts must change which section is first"
    );

    // Restore the user's original order so the audit is non-destructive.
    lib.reorder(&enabled).expect("restore order");
    assert_eq!(head_dict(&lib), original_head, "order restored");
    eprintln!("✓ reorder audit: head dict {original_head} → {new_head} → {original_head}");
}

/// Extract relative `src="…"` / `href="…"` targets (skip absolute URLs and
/// scheme links) — the assets a WKWebView would request over `onedict://`.
fn relative_refs(html: &str) -> Vec<String> {
    let mut out = Vec::new();
    for attr in ["src=\"", "href=\""] {
        let mut rest = html;
        while let Some(i) = rest.find(attr) {
            rest = &rest[i + attr.len()..];
            if let Some(end) = rest.find('"') {
                let val = &rest[..end];
                let lower = val.to_ascii_lowercase();
                let is_abs = lower.starts_with("http")
                    || lower.starts_with("data:")
                    || lower.starts_with("sound:")
                    || lower.starts_with("entry:")
                    || lower.starts_with('#')
                    || lower.starts_with("mailto:");
                if !val.is_empty() && !is_abs {
                    out.push(val.to_string());
                }
                rest = &rest[end + 1..];
            } else {
                break;
            }
        }
    }
    out
}
