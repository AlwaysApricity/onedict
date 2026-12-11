import AppKit
import SwiftUI

/// In-window screens (§3: 内容区整页替换, not modal sheets).
enum Screen: Equatable {
    case welcome, lookup, favorites, history, dictionaries, settings, about
}

/// One hit dictionary in the current entry (backs the 胶囊 anchor bar, §4.3).
struct DictSection: Identifiable, Equatable {
    let id: Int64
    let name: String
    let color: Color
}

/// Import progress (R15): which dictionary is being copied/indexed, and where
/// in the batch. `phase` distinguishes the optional copy into the app library
/// from the index build so the overlay can say the right thing.
struct ImportProgress: Equatable {
    enum Phase: Equatable { case copying, indexing }
    let name: String
    let current: Int
    let total: Int
    var phase: Phase = .indexing
}

/// UI language (R31). Default 简体中文; the whole interface switches reactively.
enum AppLanguage: Int { case zh, en }

/// Global mirror of the UI language for the few non-SwiftUI call sites (HUD panel,
/// AppDelegate). SwiftUI views localize via `app.tr(_:_:)` so they re-render on a
/// change; this static stays in sync (set from `AppState.language`).
enum Loc {
    static var lang: AppLanguage = .zh
    static func tr(_ zh: String, _ en: String) -> String { lang == .en ? en : zh }
}

@MainActor
final class AppState: ObservableObject {
    /// The single live view model. AppKit entry points that live outside the
    /// SwiftUI tree (AppDelegate's 「打开方式」/拖拽 file handling) need a way back
    /// in without threading an environment object through C callbacks.
    static private(set) weak var shared: AppState?

    // Navigation
    @Published var screen: Screen = .lookup

    // Search
    @Published var query = ""
    @Published var suggestions: [Suggestion] = []
    @Published var selected = 0

    // Entry view
    @Published var pageHTML: String?
    @Published var currentHeadword: String?
    @Published var neighbors: [String] = []
    @Published var sections: [DictSection] = []
    @Published var scrollToDict: Int64?
    /// When the HUD ⌘↩ expands, the dictionary the user was viewing — the fresh page
    /// scrolls to it instead of starting at the top. Consumed once in `showEntry`.
    private var pendingScrollDict: Int64?
    /// Dictionary section currently at the top of the scroll (R1 scroll-spy); the
    /// capsule bar highlights it. Fed by the WebView's scroll listener.
    @Published var activeSection: Int64?

    // R9 · 词条内查找 (⌘F). Uses WKWebView's native find so highlight/scroll works
    // across the per-dict Shadow DOM; ⌘L focuses the headword search instead.
    @Published var findVisible = false
    @Published var findText = "" { didSet { findForward = true } } // typing = search forward
    @Published var findStatus: FindStatus = .idle
    @Published var findNonce = 0 // bump to re-run find on the same text (next/prev)
    var findForward = true
    enum FindStatus { case idle, found, notFound }

    /// Current text selected inside the entry WebView (R4 · ⌘D 词条内跳查).
    @Published var webSelection = ""

    // 查无此词
    @Published var notFoundWord: String?
    @Published var didYouMean: [String] = []
    /// Recently looked-up headwords (F8) surfaced in the idle left column, so the
    /// sidebar is useful before the user types — like Apple 词典 / 欧路.
    @Published var recentHistory: [String] = []

    // Favorite state for the current headword
    @Published var isFavorite = false
    private var favoriteDictId: Int64?

    @Published var dictionaries: [FfiDictInfo] = []
    @Published var fontSize: FontSize = .medium { didSet { persist() } }

    // Reading layout (设置): headword alignment and the centered entry column
    // width. Wider column = smaller side margins (and vice versa).
    @Published var headwordAlignment: HeadwordAlignment = .left { didSet { persist() } }
    @Published var bodyWidth: Double = 680 { didSet { persist() } }

    // Selected-capsule tint. Off = each dictionary's own brand color.
    @Published var customCapsuleTint = false { didSet { persist() } }
    @Published var capsuleTintHex: Int = 0x34C759 { didSet { persist() } } // 默认活泼的绿色
    /// Manual 外观 override (设置 浅/深); `.system` follows macOS.
    @Published var appearanceMode: AppearanceMode = .system {
        didSet { if oldValue != appearanceMode { persist(); rerenderCurrent() } }
    }
    /// Live system appearance (only consulted when `appearanceMode == .system`).
    @Published var systemIsDark = false
    /// Effective dark mode — computed synchronously so the 外观 control and the
    /// WebView reflect the choice immediately (no async colorScheme round-trip).
    var isDark: Bool { appearanceMode.resolvedIsDark(systemIsDark: systemIsDark) }
    @Published var leftCollapsed = false { didSet { persist() } }
    @Published var dropActive = false
    @Published var toast: String?
    @Published var importProgress: ImportProgress? // R15 导入进度
    @Published var banner = true // AX guidance banner (non-blocking)

    // Settings toggles (persisted)
    @Published var swipeLookupEnabled = true { didSet { persist() } }
    @Published var menubarIcon = true {
        didSet { persist(); NotificationCenter.default.post(name: .onedictMenubarToggled, object: menubarIcon) }
    }
    @Published var restoreWindow = true { didSet { persist() } }
    // F4 online dictionaries: 维基百科·中文 default on, Wikipedia·EN default off.
    @Published var wikiZh = true { didSet { persist(); rerenderCurrent() } }
    @Published var wikiEn = false { didSet { persist(); rerenderCurrent() } }
    @Published var smartInvert = true { didSet { persist(); rerenderCurrent() } } // R8b 深色反色
    /// R31 界面语言(简中/英,全局反应式切换)。
    @Published var language: AppLanguage = .zh {
        didSet {
            Loc.lang = language
            persist()
            // The AppKit main menu, standard dialogs and locale-localized SF Symbols
            // (e.g. the title-bar font-size glyph) follow the app's *locale*, not our
            // in-app toggle. Set AppleLanguages so a relaunch renders them to match.
            UserDefaults.standard.set([language == .en ? "en" : "zh-Hans"], forKey: "AppleLanguages")
            if loaded && oldValue != language {
                DispatchQueue.main.async { [weak self] in self?.promptRelaunchForLanguage() }
            }
        }
    }
    /// Localize a UI string: `tr("中文", "English")`. Reading it in a view body
    /// registers a dependency on `language`, so switching re-renders everything.
    func tr(_ zh: String, _ en: String) -> String { language == .en ? en : zh }

    /// Locale for SwiftUI rendering — makes locale-localized SF Symbols (the
    /// title-bar font-size glyph, which shows 「大小」in zh / 「AA」in en) follow the
    /// in-app language without a relaunch.
    var uiLocale: Locale { Locale(identifier: language == .en ? "en" : "zh-Hans") }

    /// The menu bar / system menus are built by AppKit at launch from the app
    /// locale, so they only switch after a relaunch — offer one when the user flips
    /// the language (the in-window UI has already switched live via `tr`).
    func promptRelaunchForLanguage() {
        let alert = NSAlert()
        alert.messageText = tr("界面语言已切换", "Interface language changed")
        alert.informativeText = tr("菜单栏与系统菜单需要重启后才会更新为所选语言。",
                                   "The menu bar and system menus update to the chosen language after you relaunch.")
        alert.addButton(withTitle: tr("立即重启", "Relaunch now"))
        alert.addButton(withTitle: tr("稍后", "Later"))
        if alert.runModal() == .alertFirstButtonReturn { relaunchApp() }
    }

    /// Relaunch so AppKit rebuilds the menu bar in the new locale.
    func relaunchApp() {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        proc.arguments = ["-n", Bundle.main.bundlePath]
        try? proc.run()
        NSApp.terminate(nil)
    }
    // 划词快捷键(可自定义,避开与截图等工具冲突)—— Carbon virtual key + modifier mask + 显示串。
    @Published var hotKeyCode: Int = 2       // kVK_ANSI_D
    @Published var hotKeyMods: Int = 2048    // optionKey
    @Published var hotKeyLabel: String = "⌥D"

    /// Rebind the 划词 hotkey (from the settings recorder) and re-register it.
    func setHotKey(code: Int, mods: Int, label: String) {
        hotKeyCode = code; hotKeyMods = mods; hotKeyLabel = label
        persist()
        NotificationCenter.default.post(name: .onedictHotKeyChanged, object: nil)
    }

    let engine: Engine?

    private var navStack: [String] = []
    private var navIndex = -1
    private var searchTask: Task<Void, Never>?
    private var welcomeDismissed = false
    /// The last value `query` was set to programmatically (by committing a word);
    /// the search field's onChange skips exactly that value so it doesn't replace
    /// 邻近词 with a single 候选. Comparing values (not a one-shot bool) is robust
    /// against dropped/duplicated onChange deliveries.
    private var lastProgrammaticQuery: String?
    /// Monotonic navigation id — a background wiki upgrade only applies if it is
    /// still the current navigation (prevents a stale A→B→A upgrade clobbering).
    private var navGeneration = 0

    init() {
        engine = Engine.shared
        if engine == nil { toast = tr("内核初始化失败", "Engine failed to initialize") }
        let d = UserDefaults.standard
        if d.object(forKey: "swipeLookup") != nil {
            swipeLookupEnabled = d.bool(forKey: "swipeLookup")
            menubarIcon = d.bool(forKey: "menubarIcon")
            restoreWindow = d.bool(forKey: "restoreWindow")
        }
        if d.object(forKey: "wikiZh") != nil { wikiZh = d.bool(forKey: "wikiZh") }
        if d.object(forKey: "wikiEn") != nil { wikiEn = d.bool(forKey: "wikiEn") }
        if restoreWindow { leftCollapsed = d.bool(forKey: "leftCollapsed") }
        if d.object(forKey: "appearance") != nil {
            appearanceMode = AppearanceMode(rawValue: d.integer(forKey: "appearance")) ?? .system
        }
        if d.object(forKey: "fontSize") != nil {
            fontSize = FontSize(rawValue: d.integer(forKey: "fontSize")) ?? .medium
        }
        if d.object(forKey: "headwordAlignment") != nil {
            headwordAlignment = HeadwordAlignment(rawValue: d.integer(forKey: "headwordAlignment")) ?? .left
        }
        if d.object(forKey: "bodyWidth") != nil {
            bodyWidth = min(1200, max(480, d.double(forKey: "bodyWidth")))
        }
        if d.object(forKey: "customCapsuleTint") != nil {
            customCapsuleTint = d.bool(forKey: "customCapsuleTint")
        }
        if d.object(forKey: "capsuleTintHex") != nil {
            capsuleTintHex = d.integer(forKey: "capsuleTintHex")
        }
        if d.object(forKey: "smartInvert") != nil { smartInvert = d.bool(forKey: "smartInvert") }
        if d.object(forKey: "hotKeyCode") != nil {
            hotKeyCode = d.integer(forKey: "hotKeyCode")
            hotKeyMods = d.integer(forKey: "hotKeyMods")
            hotKeyLabel = d.string(forKey: "hotKeyLabel") ?? "⌥D"
        }
        if d.object(forKey: "language") != nil {
            language = AppLanguage(rawValue: d.integer(forKey: "language")) ?? .zh
        }
        Loc.lang = language // sync the global mirror for non-view code
        loaded = true // settings restored; future changes persist normally
        AppState.shared = self // all stored props initialized from here on
        Task { await self.reloadDictionaries() }

        // HUD ⌘↩ 展开 → 主窗口查询并前置.
        NotificationCenter.default.addObserver(
            forName: .onedictOpenWord, object: nil, queue: .main
        ) { [weak self] note in
            guard let word = note.object as? String else { return }
            let scrollDict = note.userInfo?["dict"] as? Int64 // HUD ⌘↩ → open at that dict
            Task { @MainActor in
                self?.pendingScrollDict = scrollDict
                self?.screen = .lookup
                self?.commit(word)
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first?.makeKeyAndOrderFront(nil)
            }
        }
    }

    /// Suppresses `persist()` while init loads saved settings — otherwise the
    /// first-loaded setting's didSet writes the still-default value of the
    /// not-yet-loaded ones back to disk, clobbering them (the "Wikipedia toggle
    /// forgets its state" bug).
    private var loaded = false

    private func persist() {
        guard loaded else { return }
        let d = UserDefaults.standard
        d.set(swipeLookupEnabled, forKey: "swipeLookup")
        d.set(menubarIcon, forKey: "menubarIcon")
        d.set(restoreWindow, forKey: "restoreWindow")
        d.set(wikiZh, forKey: "wikiZh")
        d.set(wikiEn, forKey: "wikiEn")
        d.set(leftCollapsed, forKey: "leftCollapsed")
        d.set(appearanceMode.rawValue, forKey: "appearance")
        d.set(fontSize.rawValue, forKey: "fontSize")
        d.set(headwordAlignment.rawValue, forKey: "headwordAlignment")
        d.set(bodyWidth, forKey: "bodyWidth")
        d.set(customCapsuleTint, forKey: "customCapsuleTint")
        d.set(capsuleTintHex, forKey: "capsuleTintHex")
        d.set(smartInvert, forKey: "smartInvert")
        d.set(hotKeyCode, forKey: "hotKeyCode")
        d.set(hotKeyMods, forKey: "hotKeyMods")
        d.set(hotKeyLabel, forKey: "hotKeyLabel")
        d.set(language.rawValue, forKey: "language")
    }

    var hasDictionaries: Bool { !dictionaries.isEmpty }
    var canGoBack: Bool { navIndex > 0 }
    var canGoForward: Bool { navIndex >= 0 && navIndex < navStack.count - 1 }
    var dictCount: Int { dictionaries.count }

    func reloadDictionaries() async {
        guard let engine else { return }
        if let dicts = try? await offMain({ try engine.dictionaries() }) {
            dictionaries = dicts
            if dicts.isEmpty, !welcomeDismissed {
                screen = .welcome
            } else if screen == .welcome, !dicts.isEmpty {
                screen = .lookup
            }
        }
        await loadRecentHistory()
    }

    /// Refresh the idle-column recent list from the F8 history store. Hide `@…`
    /// word-list index pages for the same reason the browse queries do — they're
    /// not real words the user means to revisit.
    func loadRecentHistory() async {
        guard let engine else { return }
        let items = (try? await offMain { try engine.history(limit: 40) }) ?? []
        recentHistory = items.map(\.headword).filter { !$0.hasPrefix("@") }
    }

    /// Remove one word from the idle recent list (R18, hover-× in the sidebar).
    func deleteHistoryItem(_ word: String) {
        guard let engine else { return }
        recentHistory.removeAll { $0 == word } // optimistic
        Task {
            _ = try? await offMain { try engine.deleteHistory(word) }
            await loadRecentHistory()
        }
    }

    // MARK: - Navigation between screens

    func go(_ s: Screen) { screen = s }
    func goLookup() { screen = .lookup }
    func dismissWelcome() { welcomeDismissed = true; screen = .lookup }

    // MARK: - Search (F2)

    func onQueryChanged() {
        if query == lastProgrammaticQuery { lastProgrammaticQuery = nil; return }
        lastProgrammaticQuery = nil // any real edit invalidates the programmatic value
        searchTask?.cancel()
        let q = query
        guard let engine else { return }
        if q.isEmpty { suggestions = []; return }
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000) // 防抖 30ms
            if Task.isCancelled { return }
            let words = (try? await offMain { try engine.suggest(q, limit: 50) }) ?? []
            // Flag word-form-reduced candidates (F2: 标注「词形还原」).
            let base = q.lowercased()
            let items = words.map { w -> Suggestion in
                Suggestion(word: w, note: w.lowercased().hasPrefix(base) ? "" : tr("词形还原", "lemma"))
            }
            guard let self, !Task.isCancelled else { return }
            self.suggestions = items
            self.selected = 0
        }
    }

    func moveSelection(_ delta: Int) {
        guard !suggestions.isEmpty else { return }
        selected = max(0, min(suggestions.count - 1, selected + delta))
    }

    func commit(_ word: String? = nil) {
        let target: String?
        if let word { target = word }
        else if suggestions.indices.contains(selected) { target = suggestions[selected].word }
        else if !query.isEmpty { target = query }
        else { target = nil }
        guard let target else { return }
        screen = .lookup
        navigate(to: target, pushHistory: true)
    }

    private func navigate(to target: String, pushHistory: Bool) {
        guard let engine else { return }
        searchTask?.cancel() // kill any in-flight debounced suggest from typing
        if findVisible { closeFind() } // a new entry closes the in-page find bar
        lastProgrammaticQuery = target // suppress the onChange candidate refresh
        query = target
        suggestions = []
        navGeneration += 1
        let gen = navGeneration
        Task {
            let dark = isDark
            let px = fontSize.px
            let inv = smartInvert
            do {
                let entries = try await offMain { try engine.lookup(target) }
                let localHtml = try await offMain { try engine.renderPage(target, dark: dark, fontPx: px, smartInvert: inv) }

                if entries.isEmpty, localHtml == nil {
                    // No local hit — the word may still exist only on Wikipedia.
                    if wikiZh || wikiEn {
                        let zh = wikiZh, en = wikiEn
                        _ = try? await offMain { try engine.prefetchWiki(target, wikiZh: zh, wikiEn: en) }
                        if let wikiHtml = try? await offMain({
                            try engine.renderPage(target, dark: dark, fontPx: px, wikiZh: zh, wikiEn: en, smartInvert: inv)
                        }) ?? nil {
                            showEntry(target, html: wikiHtml, entries: [], dark: dark, pushHistory: pushHistory)
                            addWikiCapsules(from: wikiHtml, zh: zh, en: en, dark: dark)
                            _ = try? await offMain { try engine.recordHistory(target) }
                            await loadRecentHistory()
                            return
                        }
                    }
                    pageHTML = nil; currentHeadword = nil; sections = []; neighbors = []
                    notFoundWord = target
                    didYouMean = (try? await offMain { try engine.didYouMean(target, limit: 8) }) ?? []
                    return
                }

                showEntry(target, html: localHtml, entries: entries, dark: dark, pushHistory: pushHistory)
                neighbors = (try? await offMain { try engine.neighbors(target, count: 14) }) ?? []
                _ = try? await offMain { try engine.recordHistory(target) }
                await loadRecentHistory()

                // F4: upgrade with Wikipedia in the background. Prefetch runs the
                // network OFF the Library lock (so other queries stay snappy),
                // then a cache-only re-render appends the section. Byte-identical
                // when no wiki → no WebView reload.
                if wikiZh || wikiEn {
                    let zh = wikiZh, en = wikiEn
                    Task {
                        _ = try? await offMain { try engine.prefetchWiki(target, wikiZh: zh, wikiEn: en) }
                        let ext = try? await offMain {
                            try engine.renderPage(target, dark: dark, fontPx: px, wikiZh: zh, wikiEn: en, smartInvert: inv)
                        }
                        // Apply only if this is still the current navigation.
                        if let ext = ext ?? nil, gen == self.navGeneration, ext != self.pageHTML {
                            self.pageHTML = ext
                            self.addWikiCapsules(from: ext, zh: zh, en: en, dark: dark)
                        }
                    }
                }
            } catch {
                showToast(tr("查询失败", "Lookup failed"))
            }
        }
    }

    /// Give the appended Wikipedia section(s) a capsule so users can jump to them
    /// (wiki renders under dict_id -1 = 中文, -2 = English).
    private func addWikiCapsules(from html: String, zh: Bool, en: Bool, dark: Bool) {
        var add: [DictSection] = []
        if zh, html.contains("data-dictid=\"-1\"") {
            add.append(DictSection(id: -1, name: tr("维基百科", "Wikipedia · ZH"), color: Theme.brandColor("维基", dark: dark)))
        }
        if en, html.contains("data-dictid=\"-2\"") {
            add.append(DictSection(id: -2, name: tr("Wikipedia", "Wikipedia · EN"), color: Theme.brandColor("维基", dark: dark)))
        }
        let have = Set(sections.map(\.id))
        sections.append(contentsOf: add.filter { !have.contains($0.id) })
    }

    private func showEntry(_ target: String, html: String?, entries: [FfiEntry],
                           dark: Bool, pushHistory: Bool) {
        pageHTML = html
        currentHeadword = target
        notFoundWord = nil; didYouMean = []
        neighbors = [] // reset; the local-hit path repopulates, wiki-only stays empty
        var seen = Set<Int64>()
        sections = entries.compactMap { e in
            guard !seen.contains(e.dictId) else { return nil }
            seen.insert(e.dictId)
            return DictSection(id: e.dictId, name: e.dictName,
                               color: Theme.brandColor(e.dictName, dark: dark))
        }
        // Normally scroll-spy resets to the first section; if the HUD ⌘↩ asked to
        // open at a specific dictionary and it's present, jump there instead.
        if let d = pendingScrollDict, sections.contains(where: { $0.id == d }) {
            activeSection = d
            scrollToDict = d
        } else {
            activeSection = sections.first?.id
            scrollToDict = nil
        }
        pendingScrollDict = nil
        favoriteDictId = entries.first?.dictId
        if let id = favoriteDictId {
            Task { isFavorite = (try? await offMain { try Engine.shared?.isFavorited(target, id) ?? false }) ?? false }
        } else {
            isFavorite = false
        }
        if pushHistory { pushNav(target) }
    }

    private func pushNav(_ word: String) {
        if navIndex < navStack.count - 1 { navStack.removeSubrange((navIndex + 1)...) }
        navStack.append(word)
        navIndex = navStack.count - 1
    }

    func goBack() {
        guard canGoBack else { return }
        navIndex -= 1
        screen = .lookup
        navigate(to: navStack[navIndex], pushHistory: false)
    }

    func goForward() {
        guard canGoForward else { return }
        navIndex += 1
        screen = .lookup
        navigate(to: navStack[navIndex], pushHistory: false)
    }

    func clearSearch() {
        query = ""; suggestions = []
        pageHTML = nil; currentHeadword = nil; notFoundWord = nil
        sections = []; neighbors = []
    }

    // MARK: - Anchors (胶囊 / ⌘1–9)

    func jumpToSection(_ index1: Int) {
        guard sections.indices.contains(index1 - 1) else { return }
        jump(to: sections[index1 - 1].id)
    }
    func jump(to id: Int64) { scrollToDict = id; activeSection = id }

    // MARK: - 词条内查找 (R9)

    func openFind() { guard pageHTML != nil else { return }; findForward = true; findVisible = true }
    func closeFind() { findVisible = false; findText = ""; findStatus = .idle; findNonce &+= 1 }
    func findNext() { guard !findText.isEmpty else { return }; findForward = true; findNonce &+= 1 }
    func findPrev() { guard !findText.isEmpty else { return }; findForward = false; findNonce &+= 1 }

    /// ⌘D: look up the text currently selected inside the entry (R4).
    func lookupSelection() {
        let w = webSelection.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !w.isEmpty, w.count <= 64 else { return } // a word/phrase, not a paragraph
        commit(w)
    }
    func onFindResult(_ found: Bool) { findStatus = findText.isEmpty ? .idle : (found ? .found : .notFound) }

    // MARK: - Appearance / font

    func rerenderCurrent() { if let w = currentHeadword { navigate(to: w, pushHistory: false) } }
    func setFontSize(_ f: FontSize) { fontSize = f; rerenderCurrent() }

    // MARK: Reading layout / capsule tint

    /// Tint used for the SELECTED capsule only; inactive capsules keep their
    /// dictionary brand color (see `CapsuleTint`).
    var capsuleTintColor: Color { CapsuleTint.color(hex: capsuleTintHex) }
    var capsuleTintPrefersDarkText: Bool { CapsuleTint.prefersDarkText(hex: capsuleTintHex) }

    /// Store a picked SwiftUI color back as 0xRRGGBB (UserDefaults-friendly).
    func setCapsuleTint(_ color: Color) {
        if let hex = CapsuleTint.hex(from: color) { capsuleTintHex = hex }
    }
    func cycleFontSize() { setFontSize(fontSize.next()) }

    /// Called when the system appearance changes; only re-renders when we're
    /// actually following the system.
    func systemAppearanceChanged(_ dark: Bool) {
        guard dark != systemIsDark else { return }
        systemIsDark = dark
        if appearanceMode == .system { rerenderCurrent() }
    }

    /// Honor the system "reduce motion" accessibility setting (§4.4).
    var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func toggleLeftColumn() {
        if reduceMotion {
            leftCollapsed.toggle()
        } else {
            withAnimation(.timingCurve(0.32, 0.8, 0.35, 1, duration: 0.22)) { leftCollapsed.toggle() }
        }
    }

    // MARK: - F6 发音

    func pronounce() {
        if let w = currentHeadword { Pronunciation.shared.speak(w) }
    }

    // MARK: - F7 favorites

    func toggleFavorite() {
        guard let engine, let word = currentHeadword, let id = favoriteDictId else { return }
        Task {
            let now = (try? await offMain { try engine.toggleFavorite(word, id, "主窗口") }) ?? isFavorite
            isFavorite = now
            showToast(now ? tr("已收藏「\(word)」", "Favorited \(word)") : tr("已取消收藏", "Unfavorited"))
        }
    }

    // MARK: - F1 dictionary management

    /// Open a file/folder picker and import the chosen .mdx (F1). Shared by the
    /// menu bar, the dictionary manager, and the welcome screen.
    func importViaPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        DictionaryFileType.constrain(panel)
        guard panel.runModal() == .OK else { return }
        let paths = panel.urls.flatMap { url -> [String] in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            if !isDir.boolValue {
                return url.pathExtension.lowercased() == "mdx" ? [url.path] : []
            }
            let contents = (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: nil)) ?? []
            return contents.filter { $0.pathExtension.lowercased() == "mdx" }.map(\.path)
        }
        if paths.isEmpty {
            showToast(tr("未找到 .mdx 文件", "No .mdx files found"))
        } else {
            importDictionaries(paths)
        }
    }

    /// Import dropped/picked `.mdx` files.
    ///
    /// Importing itself only records paths + a word index, so the dictionary
    /// keeps depending on the original files. Before indexing we therefore ask
    /// whether to copy them into the app's own library — and *nothing is copied*
    /// unless the user picks that button.
    func importDictionaries(_ paths: [String]) {
        guard let engine else { return }
        let mdxPaths = paths.filter { $0.lowercased().hasSuffix(".mdx") }
        guard !mdxPaths.isEmpty else { return }

        var plansBySource: [String: DictionaryLibrary.Plan] = [:]
        for plan in mdxPaths.compactMap({ DictionaryLibrary.makePlan(for: URL(fileURLWithPath: $0)) }) {
            plansBySource[pathKey(plan.sourceMDX.path)] = plan
        }

        var copyIntoLibrary = false
        if !plansBySource.isEmpty {
            switch askAboutCopying(Array(plansBySource.values)) {
            case .cancel: return
            case .copy: copyIntoLibrary = true
            case .link: copyIntoLibrary = false
            }
        }

        // Snapshot which paths are already registered: when a copy-import moves a
        // dictionary into the library, the old row (pointing at the original
        // file) is replaced instead of leaving a duplicate behind.
        var existingIDs: [String: Int64] = [:]
        for row in (try? engine.dictionaries()) ?? [] {
            existingIDs[pathKey(row.path)] = row.id
        }

        Task {
            var ok = 0
            var copied = 0
            let total = mdxPaths.count
            for (i, path) in mdxPaths.enumerated() {
                // Progress feedback: importing a large .mdx indexes 100k+ entries
                // (a few seconds) and holds the engine lock — tell the user rather
                // than freeze silently (industry standard: 欧路/GoldenDict).
                let name = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                var target = path

                if copyIntoLibrary,
                   let plan = plansBySource[pathKey(path)] {
                    importProgress = ImportProgress(name: name, current: i + 1, total: total, phase: .copying)
                    do {
                        target = try await offMain { try DictionaryLibrary.copy(plan) }.path
                        copied += 1
                    } catch {
                        showToast(tr("复制「\(name)」失败", "Couldn't copy \(name)"))
                        continue
                    }
                }

                importProgress = ImportProgress(name: name, current: i + 1, total: total)
                if let newID = try? await offMain({ try engine.importDictionary(target) }) {
                    ok += 1
                    if copyIntoLibrary,
                       let oldID = existingIDs[pathKey(path)], oldID != newID {
                        // Same dictionary, now imported from the library copy.
                        try? await offMain { try engine.remove(oldID) }
                    }
                }
            }
            importProgress = nil
            await reloadDictionaries()
            rerenderCurrent()
            if ok > 0 {
                showToast(copied > 0
                          ? tr("已导入 \(ok) 本，\(copied) 本已复制到词典库",
                               "Imported \(ok); \(copied) copied into the library")
                          : tr("已导入 \(ok) 本词典", "Imported \(ok) dictionaries"))
            }
        }
    }

    /// Canonical form used to compare the UI's path with the database's.
    private func pathKey(_ path: String) -> String {
        URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path
    }

    private enum CopyChoice { case copy, link, cancel }

    /// Ask once per import batch whether to copy the files into the app library.
    private func askAboutCopying(_ plans: [DictionaryLibrary.Plan]) -> CopyChoice {
        let total = plans.reduce(Int64(0)) { $0 + $1.totalBytes }
        let size = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        let separator = language == .en ? ", " : "、"
        let names = plans.prefix(3)
            .map { $0.sourceMDX.deletingPathExtension().lastPathComponent }
            .joined(separator: separator)
        let extra = plans.count > 3 ? tr(" 等 \(plans.count) 本", " and \(plans.count - 3) more") : ""

        let alert = NSAlert()
        alert.messageText = tr("要把词典复制到一典的词典库吗？",
                               "Copy the dictionary into Onedict's library?")
        alert.informativeText = tr(
            "复制后即使删除原文件也能继续使用，代价是多占一份磁盘空间。\n\n将复制：\(names)\(extra)\n约 \(size)，存放在 ~/Library/Application Support/Onedict/Dictionaries。\n\n若同一本词典之前已导入过，旧记录会被替换（不会动原文件）。",
            "Copied dictionaries keep working even if you delete the originals; they use their own disk space.\n\nWill copy: \(names)\(extra)\nAbout \(size) in ~/Library/Application Support/Onedict/Dictionaries.\n\nIf the same dictionary was imported before, its old entry is replaced (your files are never touched).")
        alert.addButton(withTitle: tr("复制并导入", "Copy & Import"))
        alert.addButton(withTitle: tr("仅导入（不复制）", "Import Without Copying"))
        alert.addButton(withTitle: tr("取消", "Cancel"))

        switch alert.runModal() {
        case .alertFirstButtonReturn: return .copy
        case .alertSecondButtonReturn: return .link
        default: return .cancel
        }
    }

    func setEnabled(_ id: Int64, _ enabled: Bool) {
        guard let engine else { return }
        Task {
            try? await offMain { try engine.setEnabled(id, enabled) }
            await reloadDictionaries()
            rerenderCurrent()
        }
    }

    func remove(_ id: Int64) {
        guard let engine else { return }
        Task {
            try? await offMain { try engine.remove(id) }
            await reloadDictionaries()
            rerenderCurrent() // drop the removed dict's section from the open entry
        }
    }

    /// Rename a dictionary for display only (设置 → 词典管理). The files stay
    /// where they are; only the database name changes.
    func rename(_ dict: FfiDictInfo) {
        guard let engine else { return }
        let alert = NSAlert()
        alert.messageText = tr("重命名词典", "Rename dictionary")
        alert.informativeText = tr("只改显示名称,不会修改词典文件。",
                                   "Changes the display name only — the dictionary files are untouched.")
        let field = NSTextField(string: dict.name)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        field.font = .systemFont(ofSize: 13)
        alert.accessoryView = field
        alert.addButton(withTitle: tr("保存", "Save"))
        alert.addButton(withTitle: tr("取消", "Cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != dict.name else { return }
        Task {
            try? await offMain { try engine.renameDictionary(dict.id, name) }
            await reloadDictionaries()
            rerenderCurrent() // section heading + capsule label follow the new name
            showToast(tr("已重命名为「\(name)」", "Renamed to \(name)"))
        }
    }

    func move(_ id: Int64, up: Bool) {
        var ids = dictionaries.map(\.id)
        guard let i = ids.firstIndex(of: id) else { return }
        let j = up ? i - 1 : i + 1
        guard ids.indices.contains(j) else { return }
        ids.swapAt(i, j)
        applyOrder(ids)
    }

    func move(from source: IndexSet, to destination: Int) {
        var ids = dictionaries.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        applyOrder(ids)
    }

    private func applyOrder(_ ids: [Int64]) {
        guard let engine else { return }
        Task {
            try? await offMain { try engine.reorder(ids) }
            await reloadDictionaries()
            rerenderCurrent()
        }
    }

    // MARK: - Toast

    func showToast(_ msg: String) {
        toast = msg
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if toast == msg { toast = nil }
        }
    }
}

/// A left-column suggestion, optionally flagged as word-form-reduced.
struct Suggestion: Identifiable, Equatable {
    let id = UUID()
    let word: String
    let note: String
}

/// Appearance override (设置 外观).
enum AppearanceMode: Int {
    case system, light, dark
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// Effective dark-mode for this override, synchronously (the fix for the
    /// 深→浅 toggle bug: no dependency on an async colorScheme round-trip).
    func resolvedIsDark(systemIsDark: Bool) -> Bool {
        switch self {
        case .light: return false
        case .dark: return true
        case .system: return systemIsDark
        }
    }
}
