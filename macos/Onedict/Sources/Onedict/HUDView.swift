import AVFoundation
import SwiftUI
import WebKit

/// 划词 HUD content (§4.5). Headword (serif) + speak + star | rule | the chosen
/// dictionary's REAL entry HTML (R3: Shadow-DOM isolated, not stripped text — so
/// phonetics/styling/structure survive) | footer: dictionary switcher (remembered)
/// + ⌘↩ 展开. No input field, no tabs, no settings — it does one thing.
struct HUDView: View {
    let result: HUDResult
    let onSpeak: (String) -> Void
    let onExpand: () -> Void
    let onClose: () -> Void
    // R3 render inputs, computed at show time by HUDController.
    var dark: Bool = false
    var fontPx: Float = 15.5
    var smartInvert: Bool = true
    /// Max body height — set by HUDController to the space available on screen so
    /// the popup is always fully visible (scrolls internally past that).
    var maxBody: CGFloat = 300
    /// Called when the rendered body height changes so the panel can resize to fit.
    var onResize: (() -> Void)?
    /// Reports the dictionary currently shown (so ⌘↩ 展开 opens at it in the main window).
    var onDictChange: ((Int64) -> Void)?

    @State private var index = 0
    @State private var isFavorite = false
    @State private var html: String?

    /// Unified, fixed body height (screen-capped). Switching dictionaries never
    /// changes the popup size — short entries get consistent space, long ones scroll.
    private var bodyHeight: CGFloat { min(320, maxBody) }

    // Vibrancy-friendly colors so text stays legible on the .hudWindow blur.
    private let primary = Color(nsColor: .labelColor)
    private let secondary = Color(nsColor: .secondaryLabelColor)

    private var entry: HUDEntry? {
        result.entries.indices.contains(index) ? result.entries[index] : nil
    }

    /// Cohesive card behind the WHOLE HUD (chrome + content) so the frosted panel
    /// can't leak the page behind it through the chrome. Matches the rendered
    /// content: dark only when the user's dark+invert combo is active, else light.
    /// Slightly translucent for a hint of the vibrancy underneath.
    private var cardColor: Color {
        (dark && smartInvert)
            ? Color(red: 30 / 255, green: 30 / 255, blue: 32 / 255).opacity(0.96)
            : Color.white.opacity(0.97) // dictionaries render on white — match it (no cream/grey bars)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text(result.word)
                    .font(.system(size: 19, weight: .semibold, design: .serif))
                    .foregroundStyle(primary)
                    .lineLimit(1).truncationMode(.tail)
                Spacer()
                Button { onSpeak(result.word) } label: {
                    Image(systemName: "speaker.wave.2").font(.system(size: 14)).foregroundStyle(secondary)
                }.buttonStyle(.plain).help(Loc.tr("发音", "Pronounce")).accessibilityLabel(Loc.tr("发音", "Pronounce"))
                Button(action: toggleFavorite) {
                    Image(systemName: isFavorite ? "star.fill" : "star")
                        .font(.system(size: 15))
                        .foregroundStyle(isFavorite ? Theme.accent : secondary)
                }.buttonStyle(.plain).help(Loc.tr("收藏", "Favorite"))
                    .accessibilityLabel(isFavorite ? Loc.tr("取消收藏", "Unfavorite") : Loc.tr("收藏", "Favorite"))
            }
            .padding(.horizontal, 18).padding(.top, 13)

            Rectangle().fill(secondary.opacity(0.25)).frame(height: 1)
                .padding(.horizontal, 18).padding(.vertical, 9)

            // R3: render the dictionary's real HTML (Shadow-DOM isolated, edge-to-
            // edge; the compact shell provides matching 18px inner padding). Fall
            // back to a plain-text brief if the entry can't be rendered.
            if let html {
                HUDWebView(
                    html: html,
                    engine: Engine.shared,
                    onExpandWord: { word in
                        NotificationCenter.default.post(name: .onedictOpenWord, object: word)
                        onClose()
                    }
                )
                .frame(maxWidth: .infinity)
                .frame(height: bodyHeight)
            } else {
                Text(entry?.brief ?? Loc.tr("没有找到这个词。", "No entry for this word."))
                    .font(.system(size: 13.5)).foregroundStyle(primary)
                    .lineSpacing(3)
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .frame(height: bodyHeight) // match the web view so the popup doesn't jump on render
            }

            HStack(spacing: 6) {
                if let entry {
                    Button(action: cycleDictionary) {
                        Text("\(entry.name) ⌄").font(.system(size: 11.5)).foregroundStyle(secondary)
                    }.buttonStyle(.plain).help(Loc.tr("切换词典", "Switch dictionary"))
                }
                Spacer()
                Button(action: onExpand) {
                    Text(Loc.tr("⌘↩ 展开", "⌘↩ Expand")).font(.system(size: 11.5)).foregroundStyle(secondary)
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 11)
        }
        .frame(width: 360, alignment: .leading)
        .background(cardColor)
        .onAppear {
            index = rememberedIndex()
            reportDict()
            refreshFavorite()
            renderCurrent()
        }
    }

    /// Render the current dictionary's entry HTML for the HUD. `render_hud` is a
    /// few-ms lock-guarded call, so doing it synchronously here avoids a flash
    /// between the plain-text fallback and the rendered page.
    private func renderCurrent() {
        guard result.entries.indices.contains(index), let engine = Engine.shared else {
            html = nil
            return
        }
        let e = result.entries[index]
        html = try? engine.renderHud(result.word, dictId: e.id, dark: dark,
                                     fontPx: fontPx, smartInvert: smartInvert)
    }

    private func cycleDictionary() {
        guard !result.entries.isEmpty else { return }
        index = (index + 1) % result.entries.count
        if let id = entry?.id { UserDefaults.standard.set(Int(id), forKey: "hudDict") }
        reportDict()
        refreshFavorite()
        renderCurrent()
    }

    /// Tell the controller which dictionary is on screen (for ⌘↩ 展开 scroll target).
    private func reportDict() {
        if result.entries.indices.contains(index) { onDictChange?(result.entries[index].id) }
    }

    /// Default to the last-chosen dictionary if it's among the hits (记忆选择).
    private func rememberedIndex() -> Int {
        let remembered = Int64(UserDefaults.standard.integer(forKey: "hudDict"))
        return result.entries.firstIndex { $0.id == remembered } ?? 0
    }

    private func refreshFavorite() {
        guard let engine = Engine.shared, let id = entry?.id else { return }
        let word = result.word
        Task { isFavorite = (try? await offMain { try engine.isFavorited(word, id) }) ?? false }
    }

    private func toggleFavorite() {
        guard let engine = Engine.shared, let id = entry?.id else { return }
        let word = result.word
        // F7: 来源场景 = "划词 + 前台 App 名" (stored sentinel; localized only on display).
        let source = result.sourceApp.isEmpty ? "划词" : "划词 · \(result.sourceApp)"
        Task {
            isFavorite = (try? await offMain { try engine.toggleFavorite(word, id, source) }) ?? isFavorite
        }
    }
}

/// R3 · a compact `WKWebView` for the 划词 HUD. Renders the chosen dictionary's
/// real HTML (the same `onedict://` resource handler as the main view), self-sizes
/// its height up to a cap (then scrolls), plays embedded `sound://` audio, and
/// expands in-entry jumps into the main window rather than navigating the popup.
struct HUDWebView: NSViewRepresentable {
    let html: String
    let engine: Engine?
    var maxHeight: CGFloat = 300
    var onHeight: ((CGFloat) -> Void)?
    var onExpandWord: ((String) -> Void)?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let c = context.coordinator
        c.engine = engine; c.maxHeight = maxHeight; c.onHeight = onHeight; c.onExpandWord = onExpandWord
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(OnedictSchemeHandler(engine: engine), forURLScheme: "onedict")
        config.userContentController.add(c, name: "onedict")
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = c
        web.setValue(false, forKey: "drawsBackground")
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        let c = context.coordinator
        c.engine = engine; c.maxHeight = maxHeight; c.onHeight = onHeight; c.onExpandWord = onExpandWord
        if c.lastHTML != html {
            c.lastHTML = html
            web.loadHTMLString(html, baseURL: URL(string: "onedict://dict/"))
        }
    }

    static func dismantleNSView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.userContentController.removeScriptMessageHandler(forName: "onedict")
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var lastHTML: String?
        var engine: Engine?
        var maxHeight: CGFloat = 300
        var onHeight: ((CGFloat) -> Void)?
        var onExpandWord: ((String) -> Void)?
        private var audioPlayer: AVAudioPlayer?

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            measure(web)
            // Re-measure once after late layout (images load, dict scripts re-run).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak web] in
                if let web { self?.measure(web) }
            }
        }

        private func measure(_ web: WKWebView) {
            web.evaluateJavaScript("document.body.scrollHeight") { [weak self] r, _ in
                guard let self else { return }
                let h = (r as? NSNumber)?.doubleValue ?? 0
                if h > 0 { self.onHeight?(min(CGFloat(h), self.maxHeight)) }
            }
        }

        /// Open external http(s) links in the browser; keep the popup put otherwise.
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

        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            guard let href = body["href"] as? String else { return } // ignore spy/sel in the HUD
            let dictId = Int64((body["dict"] as? String) ?? "") ?? 0
            if href.hasPrefix("sound://") {
                playSound(dictId: dictId, path: String(href.dropFirst("sound://".count)))
            } else if let word = jumpTarget(href) {
                onExpandWord?(word)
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

        /// Play embedded MDD audio (F6). Native formats go straight to
        /// AVAudioPlayer; Ogg/Speex is decoded to PCM first (see `EmbeddedAudio`).
        private func playSound(dictId: Int64, path: String) {
            guard let res = engine?.resource(dictId, path) else { return }
            audioPlayer = EmbeddedAudio.makePlayer(from: res.bytes)
            audioPlayer?.play()
        }
    }
}
