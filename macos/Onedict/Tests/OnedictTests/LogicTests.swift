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

    // MARK: Speex (MDD .spx) pronunciation decoding.
    //
    // A 0.15 s 440 Hz mono / 16 kHz tone encoded with libspeex 1.2.1,
    // base64-embedded so the decoder can be verified without shipping a
    // dictionary asset (Collins COBUILD stores all of its audio as .spx).

    private static let speexFixtureBase64 = "T2dnUwACAAAAAAAAAABC/25zAAAAALTGSzcBUFNwZWV4ICAgc3BlZXgtMS4yLjEAAAAAAAAAAAABAAAAUAAAAIA+AAABAAAABAAAAAEAAAD/////QAEAAAAAAAABAAAAAAAAAAAAAAAAAAAAT2dnUwAAAAAAAAAAAABC/25zAQAAAG6ZKMMBJh4AAABFbmNvZGVkIHdpdGggU3BlZXggc3BlZXgtMS4yLjEAAAAAT2dnUwAEYAkAAAAAAABC/25zAgAAAMGD7fYIRkZGRkZGRkYwVJgi0gAAaOjo6Ojo6OiB+fR0dGBIjZp0QPbYfSCOEZw9K6TrpCLFPSxPK0QrusWrq6urqwq6u9q6sKurq6urCrq6urq3MFSYItADXVotNd15pIcg0/izfqg6cyU1jGU4K6HXvmZOPnIynBUZu2C9picWGztgq6urq6sKurq6urCrq6urqwq6urq6tzBUgiDQlByBALXuSCj4NdOaynCUYRx8FFxlUSnvrJv6OjI6Moegb0Bh7RcZGRs7YKurq6urCrq6urqwq6urq6sKurq6urcwVJgi0Ll9FJEo+LWwqIhcbLGaZBMUoPVvZXabqBO9OiZQchK7I4ARItiMHxPbOACrq6urqwq6urq6sKurq6urCrq6urq3MFSYItCVHUJeoIa0mMgY0/h3z2BuvMBdAqU4DRkhjfOYaDvynAnTKpTB1AEDGztgq6urq6sKurq6urCrq6urqwq6urq6tzBUgiDQlByAvogCSO41+FOagaWkGth8JqRlUVOgK6w+Gjo6MoeQyeKV/iaYOas7YKurq6urCrq6urqwq6urq6sKurq6urcwVJgi0KYlwxI4qIg4LqjcbE2AYxAFf0dqZXZoN6Gb8joyEjK7PZImk9CprzYbO2Crq6urqwq6urq6sKurq6urCrq6urq3NW6nRZKD8N3UyEgo6Mh4OA8zaFx8NHRMFGUHUdGmggk+GjouWvkT2RnKRpUVG7tgq6urq6sKurq6urCrq6urqwq6sVq6tw=="

    func testSpeexFixtureDecodesToWav() throws {
        let data = try XCTUnwrap(Data(base64Encoded: Self.speexFixtureBase64))
        XCTAssertTrue(SpeexAudio.looksLikeOggSpeex(data))

        let wav = try XCTUnwrap(SpeexAudio.wavData(fromOggSpeex: data))
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")

        func byte(_ offset: Int) -> UInt32 { UInt32(wav[offset]) }
        func u16(_ offset: Int) -> UInt32 { byte(offset) | byte(offset + 1) << 8 }
        func u32(_ offset: Int) -> UInt32 {
            byte(offset) | byte(offset + 1) << 8 | byte(offset + 2) << 16 | byte(offset + 3) << 24
        }

        XCTAssertEqual(u16(20), 1, "format: PCM")
        XCTAssertEqual(u16(22), 1, "channels: mono")
        XCTAssertEqual(u32(24), 16_000, "sample rate")
        XCTAssertEqual(u16(34), 16, "bits per sample")
        XCTAssertEqual(u32(40), UInt32(wav.count - 44), "data chunk size")
        // 0.175 s (0.15 s tone + codec lookahead) at 16 kHz mono 16-bit.
        XCTAssertEqual(wav.count - 44, 5_600)
    }

    func testSpeexDecoderRejectsNonSpeexPayload() {
        XCTAssertFalse(SpeexAudio.looksLikeOggSpeex(Data("not an audio file".utf8)))
        let oggOnly = Data("OggS".utf8) + Data(repeating: 0, count: 200)
        XCTAssertFalse(SpeexAudio.looksLikeOggSpeex(oggOnly))
        XCTAssertNil(SpeexAudio.wavData(fromOggSpeex: oggOnly))
    }

    // MARK: Optional "copy into the app library" on import.

    private func makeDictionaryFolder() throws -> URL {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("onedict-plan-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("mdx".utf8).write(to: dir.appendingPathComponent("Demo.mdx"))
        try Data("mdd".utf8).write(to: dir.appendingPathComponent("Demo.mdd"))
        try Data("vol".utf8).write(to: dir.appendingPathComponent("Demo.1.mdd"))
        try Data("css".utf8).write(to: dir.appendingPathComponent("Demo.css"))
        try Data("other".utf8).write(to: dir.appendingPathComponent("Other.mdx"))
        try Data("other".utf8).write(to: dir.appendingPathComponent("Other.mdd"))
        try fm.createDirectory(at: dir.appendingPathComponent("assets"), withIntermediateDirectories: true)
        try Data("img".utf8).write(to: dir.appendingPathComponent("assets/pic.png"))
        return dir
    }

    func testCopyPlanIncludesOwnFilesAndLooseAssets() throws {
        let fm = FileManager.default
        let dir = try makeDictionaryFolder()
        defer { try? fm.removeItem(at: dir) }

        let library = dir.appendingPathComponent("Library")
        let plan = try XCTUnwrap(DictionaryLibrary.makePlan(
            for: dir.appendingPathComponent("Demo.mdx"), libraryRoot: library))

        XCTAssertEqual(Set(plan.items.map(\.relativePath)),
                       ["Demo.mdx", "Demo.mdd", "Demo.1.mdd", "Demo.css", "assets/pic.png"])
        XCTAssertEqual(plan.totalBytes, 15) // five 3-byte files
        // A dictionary already inside the library must not be copied again.
        XCTAssertNil(DictionaryLibrary.makePlan(for: library.appendingPathComponent("Demo/Demo.mdx"),
                                                libraryRoot: library))
    }

    func testCopyIntoLibraryIsAtomicAndReusable() throws {
        let fm = FileManager.default
        let dir = try makeDictionaryFolder()
        defer { try? fm.removeItem(at: dir) }

        let library = dir.appendingPathComponent("Library")
        let plan = try XCTUnwrap(DictionaryLibrary.makePlan(
            for: dir.appendingPathComponent("Demo.mdx"), libraryRoot: library))

        let copied = try DictionaryLibrary.copy(plan, into: library)
        XCTAssertEqual(copied.path, library.appendingPathComponent("Demo/Demo.mdx").path)
        XCTAssertTrue(fm.fileExists(atPath: library.appendingPathComponent("Demo/Demo.mdd").path))
        XCTAssertTrue(fm.fileExists(atPath: library.appendingPathComponent("Demo/assets/pic.png").path))
        XCTAssertTrue(DictionaryLibrary.isManaged(copied.path, libraryRoot: library))
        XCTAssertNil(DictionaryLibrary.makePlan(for: copied, libraryRoot: library))

        // Importing the same source again reuses the existing copy…
        let again = try DictionaryLibrary.copy(plan, into: library)
        XCTAssertEqual(again.path, copied.path)
        // …and never leaves a staging folder behind.
        let leftovers = try fm.contentsOfDirectory(atPath: library.path).filter { $0.hasPrefix(".") }
        XCTAssertTrue(leftovers.isEmpty, "staging folders left: \(leftovers)")
    }

    // MARK: Reading layout & capsule tint (设置：词头位置 / 正文宽度 / 高亮色).

    func testHeadwordAlignmentMapping() {
        XCTAssertEqual(HeadwordAlignment.left.alignment, .leading)
        XCTAssertEqual(HeadwordAlignment.center.alignment, .center)
        XCTAssertEqual(HeadwordAlignment.right.alignment, .trailing)
        XCTAssertEqual(HeadwordAlignment.center.textAlignment, .center)
        XCTAssertEqual(HeadwordAlignment.right.textAlignment, .trailing)
    }

    func testCapsuleTintColorMath() {
        XCTAssertFalse(CapsuleTint.prefersDarkText(hex: 0x3E6B9E)) // Oxford blue → white text
        XCTAssertTrue(CapsuleTint.prefersDarkText(hex: 0xF2E6C9))  // pale cream → dark text
        XCTAssertEqual(CapsuleTint.hex(from: CapsuleTint.color(hex: 0xC7442E)), 0xC7442E)
    }

    func testReadingWidthInjection() {
        let html = "<html><head><title>t</title></head><body>x</body></html>"
        let styled = ReadingLayout.styling(html, contentWidth: 900)
        XCTAssertTrue(styled.contains("#od-root{max-width:900px;}"))
        XCTAssertTrue(styled.contains("</head><body>x</body></html>"))
        // Missing </head> → untouched (defensive).
        XCTAssertEqual(ReadingLayout.styling("no head here", contentWidth: 900), "no head here")
    }

    func testCapsuleTintHexParsing() {
        XCTAssertEqual(CapsuleTint.parse("#C7442E"), 0xC7442E)
        XCTAssertEqual(CapsuleTint.parse(" c7442e "), 0xC7442E)
        XCTAssertEqual(CapsuleTint.parse("#c74"), 0xCC7744) // shorthand
        XCTAssertNil(CapsuleTint.parse("#12345"))
        XCTAssertNil(CapsuleTint.parse("hello"))
        XCTAssertEqual(CapsuleTint.hexString(0x3E6B9E), "#3E6B9E")
        XCTAssertEqual(CapsuleTint.hex(red: 300, green: -5, blue: 0x6B), 0xFF006B)
        XCTAssertEqual(CapsuleTint.red(0x3E6B9E), 0x3E)
        XCTAssertEqual(CapsuleTint.green(0x3E6B9E), 0x6B)
        XCTAssertEqual(CapsuleTint.blue(0x3E6B9E), 0x9E)
    }
}
