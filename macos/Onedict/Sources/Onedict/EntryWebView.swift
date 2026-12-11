import AVFoundation
import SwiftUI
import WebKit

/// Renders the aggregated entry page (§4). Each dictionary entry is isolated in
/// its own Shadow DOM by the Rust renderer; here we host it in a `WKWebView`,
/// serve `onedict://` resource requests, and handle the in-entry link protocol
/// (`entry://` / `@@@LINK=` jump-to-word, `sound://` embedded audio) that the
/// render template posts to `messageHandlers.onedict`.
struct EntryWebView: NSViewRepresentable {
    let html: String
    let engine: Engine?
    var scrollTarget: Int64?
    var onActiveSection: ((Int64) -> Void)?
    // R9 · in-page find (⌘F)
    var findText: String = ""
    var findNonce: Int = 0
    var findForward: Bool = true
    var findVisible: Bool = false
    var onFindResult: ((Bool) -> Void)?
    var onSelection: ((String) -> Void)? // R4 · ⌘D 词条内跳查

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        context.coordinator.engine = engine
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(OnedictSchemeHandler(engine: engine), forURLScheme: "onedict")
        config.userContentController.add(context.coordinator, name: "onedict")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.setValue(false, forKey: "drawsBackground")
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        context.coordinator.engine = engine
        context.coordinator.onActiveSection = onActiveSection
        context.coordinator.onSelection = onSelection
        let htmlChanged = context.coordinator.lastHTML != html
        if htmlChanged {
            context.coordinator.lastHTML = html
            context.coordinator.lastScroll = nil
            // The `dict-<id>` element doesn't exist until the new page loads, so defer
            // the jump to didFinish (HUD ⌘↩ opens at the dictionary you were viewing).
            context.coordinator.pendingScroll = scrollTarget
            web.loadHTMLString(html, baseURL: URL(string: "onedict://dict/"))
        }
        // Same-page jump (capsule bar): the section already exists → scroll now.
        if !htmlChanged, let target = scrollTarget, target != context.coordinator.lastScroll {
            context.coordinator.lastScroll = target
            let js = """
            (function(){var el=document.getElementById('dict-\(target)');\
            if(el)el.scrollIntoView({behavior:'smooth',block:'start'});})();
            """
            web.evaluateJavaScript(js, completionHandler: nil)
        }

        // R9 in-page find: WebKit's native find highlights + scrolls, and it
        // reaches into the per-dict Shadow DOM (a JS-based find would not).
        let textChanged = findText != context.coordinator.lastFindText
        context.coordinator.lastFindText = findText
        let findKey = "\(findVisible)|\(findText)|\(findNonce)"
        if findKey != context.coordinator.lastFindKey {
            context.coordinator.lastFindKey = findKey
            if findVisible, !findText.isEmpty {
                let cfg = WKFindConfiguration()
                cfg.backwards = !findForward
                cfg.wraps = true
                cfg.caseSensitive = false
                let onResult = onFindResult
                let doFind = { web.find(findText, configuration: cfg) { onResult?($0.matchFound) } }
                if textChanged {
                    // A new/edited query starts from the FIRST match (like a
                    // browser): clear the selection so the find cursor resets to
                    // the top, then ⏎/⇧⏎ step predictably. Without this, find-as-
                    // you-type leaves the cursor mid-list → "next 不全 / prev 乱".
                    web.evaluateJavaScript(
                        "(function(){var s=window.getSelection&&window.getSelection();if(s)s.removeAllRanges();})();"
                    ) { _, _ in doFind() }
                } else {
                    doFind()
                }
            } else {
                web.evaluateJavaScript(
                    "(function(){var s=window.getSelection&&window.getSelection();if(s)s.removeAllRanges();})();",
                    completionHandler: nil)
            }
        }
    }

    /// Break the WKUserContentController → Coordinator retain when the WebView
    /// is torn down (WKScriptMessageHandler is retained strongly otherwise).
    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "onedict")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var lastHTML: String?
        var lastScroll: Int64?
        var pendingScroll: Int64? // section to jump to once the new page finishes loading
        var lastFindKey: String?
        var lastFindText: String = ""
        var engine: Engine?
        var onActiveSection: ((Int64) -> Void)?
        var onSelection: ((String) -> Void)?
        private var audioPlayer: AVAudioPlayer?

        /// After a fresh page finishes loading, jump to the requested dictionary
        /// section (HUD ⌘↩ 展开 opens at the dictionary you were viewing, not the top).
        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            guard let t = pendingScroll else { return }
            pendingScroll = nil
            lastScroll = t
            // Let the per-dict Shadow DOM mount + lay out before measuring positions.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak web] in
                web?.evaluateJavaScript(
                    "(function(){var el=document.getElementById('dict-\(t)');" +
                    "if(el)el.scrollIntoView({behavior:'auto',block:'start'});})();",
                    completionHandler: nil)
            }
        }

        /// Open external http(s) links (e.g. the Wikipedia "查看全文" link) in the
        /// user's browser instead of navigating the entry WebView.
        func webView(_ webView: WKWebView,
                     decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if navigationAction.navigationType == .linkActivated,
               let url = navigationAction.request.url,
               let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                NSWorkspace.shared.open(url)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }

        /// `{dict: "<id>", href: "<href>"}` from the render template's click hook.
        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            // R1 scroll-spy: `{spy: "<dictId>"}` reports the section now on top.
            if let spy = body["spy"] {
                let id = (spy as? String).flatMap(Int64.init) ?? (spy as? NSNumber)?.int64Value
                if let id { onActiveSection?(id) } // already on the main thread
                return
            }
            // R4 ⌘D: `{sel: "<text>"}` reports the current in-entry selection.
            if let sel = body["sel"] as? String {
                onSelection?(sel)
                return
            }
            guard let href = body["href"] as? String else { return }
            let dictId = Int64((body["dict"] as? String) ?? "") ?? 0

            if let word = jumpTarget(href) {
                // In-entry jump / @@@LINK redirect → look it up in the main window.
                NotificationCenter.default.post(name: .onedictOpenWord, object: word)
            } else if href.hasPrefix("sound://") {
                playSound(dictId: dictId, path: String(href.dropFirst("sound://".count)))
            }
        }

        private func jumpTarget(_ href: String) -> String? {
            let raw: String
            if href.hasPrefix("entry://") { raw = String(href.dropFirst(8)) }
            else if href.hasPrefix("@@@LINK=") { raw = String(href.dropFirst(8)) }
            else { return nil }
            let decoded = raw.removingPercentEncoding ?? raw
            let cleaned = decoded.trimmingCharacters(
                in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
            return cleaned.isEmpty ? nil : cleaned
        }

        /// Play embedded MDD audio (F6, MDD-first). Native formats (mp3/wav/aac/…)
        /// go straight to AVAudioPlayer; Ogg/Speex (`.spx`, used by Collins
        /// COBUILD and many other dictionaries) is decoded to PCM first — see
        /// `EmbeddedAudio` / `SpeexAudio`.
        private func playSound(dictId: Int64, path: String) {
            guard let res = engine?.resource(dictId, path) else { return }
            audioPlayer = EmbeddedAudio.makePlayer(from: res.bytes)
            audioPlayer?.play()
        }
    }
}

/// Serves `onedict://…` requests from the MDD resources of the loaded dictionaries.
final class OnedictSchemeHandler: NSObject, WKURLSchemeHandler {
    private let engine: Engine?

    init(engine: Engine?) {
        self.engine = engine
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let engine else {
            task.didFailWithError(URLError(.badURL))
            return
        }
        let path = url.path
        if let dicts = try? engine.dictionaries() {
            for d in dicts where d.enabled {
                if let res = engine.resource(d.id, path) {
                    var data = res.bytes
                    var mime = res.mime
                    // AVFoundation can't open Ogg/Speex, so `<audio src="…spx">`
                    // requests are transcoded to WAV for WebKit as well.
                    if mime == "audio/speex",
                       let wav = SpeexAudio.wavData(fromOggSpeex: data) {
                        data = wav
                        mime = "audio/wav"
                    }
                    let resp = URLResponse(url: url, mimeType: mime,
                                           expectedContentLength: data.count, textEncodingName: nil)
                    task.didReceive(resp)
                    task.didReceive(data)
                    task.didFinish()
                    return
                }
            }
        }
        if let resp = HTTPURLResponse(url: url, statusCode: 404, httpVersion: nil, headerFields: nil) {
            task.didReceive(resp)
            task.didFinish()
        } else {
            task.didFailWithError(URLError(.fileDoesNotExist))
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}
