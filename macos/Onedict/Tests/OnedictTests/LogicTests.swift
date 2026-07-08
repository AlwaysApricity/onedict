import XCTest
@testable import Onedict

/// Deterministic unit tests for the app's pure logic — the parts that don't
/// need the GUI. Verifies the fixes reported by the user plus core helpers.
final class LogicTests: XCTestCase {

    // MARK: 外观 toggle bug (light ↔ dark ↔ system) — the reported regression.

    func testAppearanceResolvesBothDirections() {
        XCTAssertFalse(AppearanceMode.light.resolvedIsDark(systemIsDark: true))
        XCTAssertTrue(AppearanceMode.dark.resolvedIsDark(systemIsDark: false))
        // The bug was: dark → light didn't take effect. Explicit modes must be
        // absolute, independent of the system value.
        XCTAssertFalse(AppearanceMode.light.resolvedIsDark(systemIsDark: true))
        XCTAssertTrue(AppearanceMode.dark.resolvedIsDark(systemIsDark: true))
    }

    func testAppearanceSystemFollowsSystem() {
        XCTAssertTrue(AppearanceMode.system.resolvedIsDark(systemIsDark: true))
        XCTAssertFalse(AppearanceMode.system.resolvedIsDark(systemIsDark: false))
    }

    func testAppearanceColorSchemeMapping() {
        XCTAssertNil(AppearanceMode.system.colorScheme)
        XCTAssertEqual(AppearanceMode.light.colorScheme, .light)
        XCTAssertEqual(AppearanceMode.dark.colorScheme, .dark)
    }

    // MARK: HUD brief extraction (划词).

    func testPlainBriefStripsTagsAndEntities() {
        let html = "<b>hello</b>&nbsp;&amp; <i>world</i>\n\n  again"
        XCTAssertEqual(HUDController.plainBrief(from: html), "hello & world again")
    }

    func testPlainBriefTruncates() {
        let long = String(repeating: "a", count: 500)
        let brief = HUDController.plainBrief(from: long, limit: 100)
        XCTAssertEqual(brief.count, 101) // 100 chars + ellipsis
        XCTAssertTrue(brief.hasSuffix("…"))
    }

    /// Regression: the same-basename CSS/JS injected into an entry (#6) must not
    /// leak into the HUD preview. `<style>`/`<script>` blocks are dropped whole —
    /// tag AND content — not just their tags. (The "shows CSS not the word" bug.)
    func testPlainBriefDropsStyleAndScriptContent() {
        let html = "<style>/*全局*/ .entry-body{font-family:\"PingFang SC\";} .di{margin:0}</style>"
            + "<div class=\"di\">swarm 一大群昆虫</div>"
            + "<script>function toggle(){ return 1 }</script>"
        let brief = HUDController.plainBrief(from: html)
        XCTAssertEqual(brief, "swarm 一大群昆虫")
        XCTAssertFalse(brief.contains("font-family"))
        XCTAssertFalse(brief.contains("function"))
    }

    // MARK: Pronunciation language selection (F6).

    func testPronunciationLanguageByScript() {
        XCTAssertEqual(Pronunciation.language(for: "serendipity"), "en-US")
        XCTAssertEqual(Pronunciation.language(for: "café"), "en-US")
        XCTAssertEqual(Pronunciation.language(for: "图书馆"), "zh-CN")
        XCTAssertEqual(Pronunciation.language(for: "hello 世界"), "zh-CN") // any CJK → zh
    }

    // MARK: Font size cycling (Aa / 设置).

    func testFontSizeCycleAndValues() {
        XCTAssertEqual(FontSize.small.next(), .medium)
        XCTAssertEqual(FontSize.medium.next(), .large)
        XCTAssertEqual(FontSize.large.next(), .small) // wraps
        XCTAssertEqual(FontSize.small.px, 14)
        XCTAssertEqual(FontSize.large.px, 17)
    }

    // MARK: 词条内查找 state machine (R9).

    @MainActor
    func testFindStateMachine() {
        let app = AppState()
        // Typing always resets the search direction to forward.
        app.findForward = false
        app.findText = "make"
        XCTAssertTrue(app.findForward)

        // Prev/next flip direction and bump the nonce so the WebView re-runs find.
        let n0 = app.findNonce
        app.findPrev()
        XCTAssertFalse(app.findForward)
        XCTAssertEqual(app.findNonce, n0 + 1)
        app.findNext()
        XCTAssertTrue(app.findForward)
        XCTAssertEqual(app.findNonce, n0 + 2)

        // Result → status mapping drives the "无结果" label.
        app.onFindResult(false)
        XCTAssertEqual(app.findStatus, .notFound)
        app.onFindResult(true)
        XCTAssertEqual(app.findStatus, .found)

        // Closing clears everything.
        app.closeFind()
        XCTAssertFalse(app.findVisible)
        XCTAssertTrue(app.findText.isEmpty)
        XCTAssertEqual(app.findStatus, .idle)
    }

    // MARK: AppState wiring (constructs the real object).

    @MainActor
    func testAppStateAppearanceIsSynchronous() {
        let app = AppState()
        app.appearanceMode = .dark
        XCTAssertTrue(app.isDark)
        app.appearanceMode = .light
        XCTAssertFalse(app.isDark) // regression guard: must flip back
        app.appearanceMode = .system
        app.systemIsDark = true
        XCTAssertTrue(app.isDark)
    }
}
