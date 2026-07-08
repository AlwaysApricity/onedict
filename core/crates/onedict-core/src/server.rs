//! Rendering & resource helpers for the WKWebView layer (§4 词条渲染).
//!
//! The Swift side owns the `WKURLSchemeHandler`; this module provides the
//! platform-independent pieces: `@@@LINK=` redirect detection, MIME guessing
//! for MDD resources, and the aggregation shell HTML that isolates each
//! dictionary entry in its own Shadow DOM (防 CSS 互染, §4 / 技术方案 §4).

/// If a record is a pure redirect (`@@@LINK=target`), return the target headword.
pub fn link_redirect(record: &str) -> Option<String> {
    let t = record.trim_start();
    t.strip_prefix("@@@LINK=").map(|rest| {
        rest.trim()
            .trim_end_matches(['\r', '\n', '\0'])
            .trim()
            .to_string()
    })
}

/// Guess a MIME type for an MDD resource path (served over `onedict://`).
pub fn guess_mime(path: &str) -> &'static str {
    let ext = path
        .rsplit(['.', '\\', '/'])
        .next()
        .unwrap_or("")
        .to_ascii_lowercase();
    match ext.as_str() {
        "html" | "htm" => "text/html; charset=utf-8",
        "css" => "text/css; charset=utf-8",
        "js" => "text/javascript; charset=utf-8",
        "json" => "application/json; charset=utf-8",
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "svg" => "image/svg+xml",
        "webp" => "image/webp",
        "bmp" => "image/bmp",
        "ico" => "image/x-icon",
        "mp3" => "audio/mpeg",
        "wav" => "audio/wav",
        "ogg" | "opus" => "audio/ogg",
        "spx" => "audio/speex",
        "m4a" | "aac" => "audio/aac",
        "ttf" => "font/ttf",
        "otf" => "font/otf",
        "woff" => "font/woff",
        "woff2" => "font/woff2",
        "eot" => "application/vnd.ms-fontobject",
        _ => "application/octet-stream",
    }
}

/// Render a Wikipedia summary as an entry card (F4): optional thumbnail +
/// extract + "在维基百科中查看全文" link, styled to match Apple 词典.
pub fn wiki_card_html(w: &crate::wiki::WikiSummary) -> String {
    let img = match &w.thumbnail {
        Some(url) if !url.is_empty() => format!(
            "<img src=\"{}\" alt=\"\" style=\"float:right;width:132px;height:auto;\
             margin:0 0 10px 18px;border-radius:6px\"/>",
            html_escape(url)
        ),
        _ => String::new(),
    };
    format!(
        "<div style=\"line-height:1.72\">{img}<p style=\"margin:0 0 10px\">{extract}</p>\
         <a href=\"{url}\" style=\"color:#C7442E;text-decoration:none;font-size:.9em\">\
         在维基百科中查看全文 ↗</a></div>",
        extract = html_escape(&w.extract),
        url = html_escape(&w.page_url),
    )
}

/// Brand color for a dictionary's section heading (§4.1). Matched by name;
/// dark-mode variants are lightened. Falls back to the neutral secondary color.
pub fn brand_color(dict_name: &str, dark: bool) -> &'static str {
    let n = dict_name.to_lowercase();
    let has = |kws: &[&str]| kws.iter().any(|k| n.contains(k));
    if has(&["牛津", "oxford"]) {
        if dark { "#5A8AC0" } else { "#3E6B9E" }
    } else if has(&["朗文", "longman"]) {
        if dark { "#D67E56" } else { "#B85C38" }
    } else if has(&["韦氏", "merriam", "webster"]) {
        if dark { "#6E9A7A" } else { "#4E7A5A" }
    } else if has(&["维基", "wiki"]) {
        if dark { "#AAAAA6" } else { "#8A8A85" }
    } else if dark {
        "#98989D"
    } else {
        "#8A8A85"
    }
}

/// A single dictionary's rendered entry for the aggregation page.
pub struct RenderEntry {
    pub dict_id: i64,
    pub dict_name: String,
    /// Brand color for the section heading (§4.1), e.g. `#3E6B9E`.
    pub brand_color: String,
    /// The dictionary's own entry HTML (rendered verbatim inside a Shadow root).
    pub html: String,
}

/// Reading options injected as CSS variables (§4.2 three font sizes; dark mode).
pub struct RenderOptions {
    /// 14 / 15.5 / 17 px per PRD §4.2.
    pub font_size_px: f32,
    pub dark: bool,
    /// R8b: invert light-only dictionary CSS in dark mode (user-toggleable).
    pub smart_invert: bool,
    /// R3: compact mode for the 划词 HUD — omit the per-section dict-name head
    /// (the HUD chrome already names the dictionary and shows a switcher).
    pub compact: bool,
}

impl Default for RenderOptions {
    fn default() -> Self {
        RenderOptions {
            font_size_px: 15.5,
            dark: false,
            smart_invert: true,
            compact: false,
        }
    }
}

/// Minimal reset injected into each Shadow root — line-height/margins/font-size
/// only. It must NOT override the dictionary's own colors/typography (§4.2:
/// "牛津的蓝、朗文的红是内容资产的一部分").
const SHADOW_RESET: &str = "\
:host{all:initial;display:block;font-family:-apple-system,'PingFang SC','PingFang TC',sans-serif;\
font-size:var(--od-fs,15.5px);line-height:1.6;color:var(--od-text,#1A1A1A);\
overflow-wrap:break-word;}\
*{box-sizing:border-box;}\
img{max-width:100%;height:auto;}\
a{color:inherit;}\
table{max-width:100%;}\
pre{overflow-x:auto;white-space:pre-wrap;}\
::selection{background:#FFD54F;color:#1A1A1A;}";

/// Build the aggregation shell page. Each entry is mounted into its own Shadow
/// DOM so dictionaries can't leak CSS into one another; anchors (`#dict-<id>`)
/// back the 胶囊栏 jump navigation, and link/sound/entry clicks are forwarded to
/// the native layer via `window.webkit.messageHandlers.onedict`.
pub fn render_aggregate(entries: &[RenderEntry], opts: &RenderOptions) -> String {
    // A dictionary is designed light. Render a DARK page ONLY when dark+invert is on
    // (the invert flips the light design to a legible dark theme). Dark-mode WITHOUT
    // invert keeps the native light design on a LIGHT page — otherwise the dictionary's
    // dark text is invisible on a dark background (the "faded definition" bug, in the
    // main window too, not just the HUD).
    let (bg, text) = if opts.dark && opts.smart_invert {
        ("#1C1C1E", "#E8E8E6")
    } else if opts.dark {
        // Dark mode + invert OFF → native (light-designed) colors, but on a SOFT warm
        // off-white instead of stark white, so a light content page is gentler inside
        // the dark app (user request). (HUD keeps its own white card — the compact
        // override below makes this page transparent anyway.)
        ("#EDEAE1", "#1A1A1A")
    } else {
        ("#FAFAF8", "#1A1A1A")
    };
    // R3: the HUD page is transparent — the native SwiftUI HUD paints one cohesive
    // card behind BOTH the chrome and this content (see `HUDView.cardColor`), so the
    // frosted `.behindWindow` panel can't leak the page behind it through the chrome.
    // The card is dark ONLY for dark+invert; otherwise it's a LIGHT card, so force
    // dark inherited text — else dark-mode's light `--od-text` is invisible on it
    // (the "faded definition" bug: only dict-set colors showed, inherited text didn't).
    let (bg, text) = if opts.compact {
        if opts.dark && opts.smart_invert {
            ("transparent", text) // dark SwiftUI card; the invert reset drives text
        } else {
            ("transparent", "#1A1A1A") // light SwiftUI card → dark inherited text
        }
    } else {
        (bg, text)
    };

    let mut sections = String::new();
    let mut payload = serde_json::Map::new();
    let mut seen_dicts: std::collections::HashSet<i64> = std::collections::HashSet::new();
    for (i, e) in entries.iter().enumerate() {
        // A dictionary can contribute SEVERAL entries for one word (e.g. a
        // bilingual entry plus grammar articles). Each section needs a UNIQUE
        // payload key — keying by dict_id alone collapses them to the last one
        // (the "make/think shows no Chinese" bug). The `dict-<id>` anchor the
        // capsule jumps to goes on that dict's FIRST section only.
        let anchor = if seen_dicts.insert(e.dict_id) {
            format!("id=\"dict-{}\" ", e.dict_id)
        } else {
            String::new()
        };
        // R3: the HUD passes `compact` to drop the dict-name head.
        let head = if opts.compact {
            String::new()
        } else {
            format!(
                "<div class=\"od-section-head\" style=\"color:{color}\">{name}</div>",
                color = html_escape(&e.brand_color),
                name = html_escape(&e.dict_name),
            )
        };
        sections.push_str(&format!(
            "<section {anchor}class=\"od-entry\" data-dictid=\"{did}\">\
               {head}\
               <div class=\"od-host\" data-key=\"{i}\" data-dict=\"{did}\"></div>\
             </section>",
            anchor = anchor,
            head = head,
            did = e.dict_id,
            i = i,
        ));
        payload.insert(i.to_string(), serde_json::Value::String(e.html.clone()));
    }
    let payload_json = serde_json::Value::Object(payload).to_string();
    // Base64 so the payload can never contain `</script>`: an entry that includes
    // a literal `</script>` (extremely common in real dictionaries) otherwise
    // terminates our <script> early and dumps the rest as visible garbage.
    let payload_b64 = base64_std(payload_json.as_bytes());
    // R8 · 深色智能反色: dictionaries are designed light, so in dark mode we
    // render them in their natural colors then invert the whole shadow (the
    // Dark-Reader / GoldenDict "article dark mode" technique) and re-invert real MEDIA
    // (img/svg/…) so photos/icons stay right. We do NOT re-invert `background-image`
    // elements: in dictionaries those are mostly decorative bars/section headers (e.g.
    // Oxford's "+ Collocations" banners) that must invert with the page, or their text
    // ends up light-on-light and unreadable. Photos are virtually always <img>, which
    // is still protected. Base text is forced light-mode (#1A1A1A) so it inverts to
    // legible light; each dict's own colors invert with hue-preserved.
    let reset_css = if opts.dark && opts.smart_invert {
        format!(
            "{SHADOW_RESET}\
:host{{color:#1A1A1A;filter:invert(1) hue-rotate(180deg);}}\
img,picture,video,svg,canvas{{filter:invert(1) hue-rotate(180deg);}}"
        )
    } else {
        SHADOW_RESET.to_string()
    };
    let reset_js = serde_json::Value::String(reset_css).to_string();

    // Bootstrap: decode the base64 payload, mount each entry into its own Shadow
    // root, RE-CREATE the entry's <script> tags so the dictionary's own JS runs
    // (innerHTML never executes scripts — §1 原样渲染 JS), and forward
    // link/sound/entry clicks to native.
    let script_body = format!(
        "(function(){{\
var data=JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(\"{payload_b64}\"),function(c){{return c.charCodeAt(0);}})));\
var reset={reset_js};\
document.querySelectorAll('.od-host').forEach(function(h){{\
var key=h.getAttribute('data-key');var id=h.getAttribute('data-dict');\
var root=h.attachShadow({{mode:'open'}});\
root.innerHTML='<style>'+reset+'</style>'+(data[key]||'');\
root.host.style.setProperty('--od-fs',getComputedStyle(document.documentElement).getPropertyValue('--od-fs'));\
root.host.style.setProperty('--od-text',getComputedStyle(document.documentElement).getPropertyValue('--od-text'));\
root.querySelectorAll('script').forEach(function(o){{var s=document.createElement('script');\
for(var i=0;i<o.attributes.length;i++){{s.setAttribute(o.attributes[i].name,o.attributes[i].value);}}\
if(!o.src){{s.textContent=o.textContent;}}o.parentNode.replaceChild(s,o);}});\
root.addEventListener('click',function(ev){{\
var a=ev.target.closest('a');if(!a)return;var href=a.getAttribute('href')||'';\
if(href.indexOf('entry://')===0||href.indexOf('sound://')===0||href.indexOf('@@@LINK=')===0){{\
ev.preventDefault();\
if(window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.onedict){{\
window.webkit.messageHandlers.onedict.postMessage({{dict:id,href:href}});}}}}\
}});}});\
}})();\
(function(){{var last=null;function pick(){{var s=document.querySelectorAll('.od-entry');if(!s.length)return;\
var c=s[0].getAttribute('data-dictid');\
for(var i=0;i<s.length;i++){{if(s[i].getBoundingClientRect().top<=110)c=s[i].getAttribute('data-dictid');else break;}}\
if(window.innerHeight+window.scrollY>=document.documentElement.scrollHeight-2)c=s[s.length-1].getAttribute('data-dictid');\
if(c!==last){{last=c;var h=window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.onedict;\
if(h)h.postMessage({{spy:c}});}}}}\
var t=false;function sched(){{if(t)return;t=true;requestAnimationFrame(function(){{t=false;pick();}});}}\
window.addEventListener('scroll',sched,{{passive:true}});window.addEventListener('resize',sched,{{passive:true}});pick();\
}})();\
(function(){{var last='';\
function cur(){{var s=(window.getSelection&&''+window.getSelection()||'').trim();if(s)return s;\
var hs=document.querySelectorAll('.od-host');\
for(var i=0;i<hs.length;i++){{var sr=hs[i].shadowRoot;\
if(sr&&sr.getSelection){{var t=(''+sr.getSelection()).trim();if(t)return t;}}}}return '';}}\
document.addEventListener('selectionchange',function(){{var s=cur();if(s===last)return;last=s;\
var h=window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.onedict;\
if(h)h.postMessage({{sel:s}});}});}})();"
    );

    // Dictionaries render their OWN CSS/JS/fonts/images from their MDD over
    // onedict:// (§1 原样渲染) — a trust-your-imported-dictionaries model like
    // GoldenDict. So inline styles/scripts and onedict: resources are allowed;
    // network egress (connect-src) stays denied to limit any data exfiltration.
    let csp = "default-src 'none'; img-src onedict: https: data:; media-src onedict: https: data:; \
style-src 'unsafe-inline' onedict:; font-src onedict: data:; connect-src 'none'; base-uri 'none'; \
form-action 'none'; script-src 'unsafe-inline' onedict:";

    // R3: the shell padding is tuned for the wide main window; tighten it for the
    // compact 360pt HUD so the popup isn't mostly whitespace.
    let (root_pad, entry_pad) = if opts.compact {
        ("14px 18px", "0 0 2px")
    } else {
        ("24px", "8px 0 28px")
    };

    format!(
        "<!doctype html><html><head><meta charset=\"utf-8\">\
<meta http-equiv=\"Content-Security-Policy\" content=\"{csp}\">\
<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\
<style>\
:root{{--od-fs:{fs}px;--od-bg:{bg};--od-text:{text};}}\
html,body{{margin:0;background:var(--od-bg);color:var(--od-text);\
font-family:-apple-system,'PingFang SC',sans-serif;}}\
::selection{{background:#FFD54F;color:#1A1A1A;}}\
#od-root{{max-width:680px;margin:0 auto;padding:{root_pad};}}\
.od-entry{{padding:{entry_pad};overflow-x:auto;}}\
.od-section-head{{font-size:11px;font-weight:600;letter-spacing:.14em;\
text-transform:uppercase;padding-bottom:6px;margin-bottom:12px;\
border-bottom:1px solid var(--od-sep,#E5E5E1);}}\
@media (prefers-reduced-motion: reduce){{*{{animation:none!important;transition:none!important;}}}}\
</style></head><body><div id=\"od-root\">{sections}</div>\
<script>{script}</script></body></html>",
        csp = csp,
        fs = opts.font_size_px,
        bg = bg,
        text = text,
        sections = sections,
        script = script_body,
        root_pad = root_pad,
        entry_pad = entry_pad,
    )
}

fn html_escape(s: &str) -> String {
    s.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

/// Standard base64 (with `+/` and `=` padding) — small local impl, no dep.
fn base64_std(bytes: &[u8]) -> String {
    const T: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let mut out = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for chunk in bytes.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = *chunk.get(1).unwrap_or(&0) as u32;
        let b2 = *chunk.get(2).unwrap_or(&0) as u32;
        let n = (b0 << 16) | (b1 << 8) | b2;
        out.push(T[((n >> 18) & 63) as usize] as char);
        out.push(T[((n >> 12) & 63) as usize] as char);
        out.push(if chunk.len() > 1 { T[((n >> 6) & 63) as usize] as char } else { '=' });
        out.push(if chunk.len() > 2 { T[(n & 63) as usize] as char } else { '=' });
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn detects_link_redirect() {
        assert_eq!(link_redirect("@@@LINK=colour\r\n").as_deref(), Some("colour"));
        assert_eq!(link_redirect("  @@@LINK=go\0").as_deref(), Some("go"));
        assert_eq!(link_redirect("<b>real entry</b>"), None);
    }

    #[test]
    fn mime_by_ext() {
        assert_eq!(guess_mime("\\img\\a.PNG"), "image/png");
        assert_eq!(guess_mime("sound/b.spx"), "audio/speex");
        assert_eq!(guess_mime("x.unknown"), "application/octet-stream");
    }

    #[test]
    fn brand_colors_match() {
        assert_eq!(brand_color("牛津高阶", false), "#3E6B9E");
        assert_eq!(brand_color("Longman DOCE", false), "#B85C38");
        assert_eq!(brand_color("维基百科", false), "#8A8A85");
        assert_eq!(brand_color("某本词典", false), "#8A8A85"); // fallback
        assert_ne!(brand_color("牛津高阶", true), brand_color("牛津高阶", false));
    }

    #[test]
    fn aggregate_isolates_and_escapes() {
        let entries = vec![RenderEntry {
            dict_id: 7,
            dict_name: "牛津 <A&B>".into(),
            brand_color: "#3E6B9E".into(),
            html: "<div class=\"x\">hi</div>".into(),
        }];
        let page = render_aggregate(&entries, &RenderOptions::default());
        assert!(page.contains("attachShadow"));
        assert!(page.contains("id=\"dict-7\""));
        assert!(page.contains("牛津 &lt;A&amp;B&gt;")); // heading escaped
        assert!(page.contains("prefers-reduced-motion")); // §4.4 reduce-motion
    }

    #[test]
    fn base64_matches_rfc4648_vectors() {
        assert_eq!(base64_std(b""), "");
        assert_eq!(base64_std(b"f"), "Zg==");
        assert_eq!(base64_std(b"fo"), "Zm8=");
        assert_eq!(base64_std(b"foo"), "Zm9v");
        assert_eq!(base64_std(b"foob"), "Zm9vYg==");
        assert_eq!(base64_std(b"foobar"), "Zm9vYmFy");
    }

    #[test]
    fn dict_html_with_closing_script_cannot_break_out() {
        // Regression for the "garbled real dictionary" bug: an entry containing a
        // literal </script> must not terminate our bootstrap <script> early.
        let entries = vec![RenderEntry {
            dict_id: 1,
            dict_name: "X".into(),
            brand_color: "#000".into(),
            html: "<b>see</b> </script><script>alert(1)</script> more".into(),
        }];
        let page = render_aggregate(&entries, &RenderOptions::default());
        // Payload is base64-embedded, so the raw </script> can't appear literally.
        assert!(page.contains("atob("));
        assert!(!page.contains("</script><script>alert"));
        // CSP present; network egress denied (data can't be exfiltrated).
        assert!(page.contains("Content-Security-Policy"));
        assert!(page.contains("connect-src 'none'"));
    }

    #[test]
    fn dark_mode_smart_inverts_only_in_dark() {
        let entries = vec![RenderEntry {
            dict_id: 1,
            dict_name: "X".into(),
            brand_color: "#000".into(),
            html: "<b>hi</b>".into(),
        }];
        let opt = |dark: bool, inv: bool| RenderOptions {
            font_size_px: 16.0,
            dark,
            smart_invert: inv,
            compact: false,
        };
        let dark = render_aggregate(&entries, &opt(true, true));
        let light = render_aggregate(&entries, &opt(false, true));
        let dark_off = render_aggregate(&entries, &opt(true, false));
        assert!(dark.contains("invert(1) hue-rotate(180deg)")); // R8 article dark mode
        assert!(!light.contains("invert(1)")); // light mode untouched
        assert!(!dark_off.contains("invert(1)")); // R8b: toggle off disables invert
    }

    #[test]
    fn compact_mode_omits_dict_head_for_hud() {
        // R3: the HUD renders one dict compactly — no per-section dict-name head,
        // but the entry is still mounted into its own isolated Shadow root.
        let entries = vec![RenderEntry {
            dict_id: 3,
            dict_name: "牛津高阶".into(),
            brand_color: "#3E6B9E".into(),
            html: "<b>hi</b>".into(),
        }];
        let full = render_aggregate(&entries, &RenderOptions::default());
        let compact = render_aggregate(
            &entries,
            &RenderOptions {
                compact: true,
                ..Default::default()
            },
        );
        // Full mode emits the dict-name head element; compact omits it.
        assert!(full.contains("<div class=\"od-section-head\""));
        assert!(!compact.contains("<div class=\"od-section-head\""));
        // Both still mount the entry host into an isolated Shadow root.
        assert!(compact.contains("class=\"od-host\""));
        assert!(compact.contains("attachShadow"));
        assert!(compact.contains("data-key=\"0\""));
    }
}
