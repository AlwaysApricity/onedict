import AppKit

extension Notification.Name {
    /// Posted (with the headword as `object`) when the HUD expands into the main window.
    static let onedictOpenWord = Notification.Name("OnedictOpenWord")
    /// Posted (with a `Bool`) when the 「菜单栏常驻图标」 setting flips.
    static let onedictMenubarToggled = Notification.Name("OnedictMenubarToggled")
    /// Posted when the 划词快捷键 is rebound — the hotkey is re-registered.
    static let onedictHotKeyChanged = Notification.Name("OnedictHotKeyChanged")
}

/// Owns the always-on 划词 pieces (F5): the global hotkey service and the HUD.
/// Lives for the app's lifetime via `@NSApplicationDelegateAdaptor`.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let selection = SelectionService()
    let hud = HUDController()
    let menuBar = MenuBarController()
    let serviceProvider = ServiceProvider()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 诊断：`.mdx` 到底归谁管。若这里打印出 io.typora.markdown，说明
        // LaunchServices 仍按别的 App 的声明解析扩展名，Quick Look 有可能再次
        // 用 Markdown 预览器渲染二进制词典（见 DictionaryFileType 的说明）。
        Diag.file.log("launch: mdx=\(DictionaryFileType.systemTypeIdentifier) "
                      + "ours=\(DictionaryFileType.systemResolvesToUs)")
        selection.onSelection = { [weak self] word, sourceApp, point in
            self?.handleSelection(word: word, sourceApp: sourceApp, at: point)
        }
        registerConfiguredHotKey()
        NotificationCenter.default.addObserver(
            forName: .onedictHotKeyChanged, object: nil, queue: .main
        ) { [weak self] _ in self?.registerConfiguredHotKey() }
        hud.onExpand = { word, dictId in
            // Carry the dictionary the user was viewing so the main window opens at
            // that section (not the top).
            NotificationCenter.default.post(name: .onedictOpenWord, object: word,
                                            userInfo: dictId.map { ["dict": $0] })
        }

        // R2 · 系统服务「用一典查询」 — any app's text selection can reach us.
        NSApp.servicesProvider = serviceProvider
        NSUpdateDynamicServices()

        // R2 · 菜单栏迷你搜索 — create/destroy with the setting (default on).
        let showMenubar = (UserDefaults.standard.object(forKey: "menubarIcon") as? Bool) ?? true
        menuBar.setVisible(showMenubar)
        NotificationCenter.default.addObserver(
            forName: .onedictMenubarToggled, object: nil, queue: .main
        ) { [weak self] note in
            self?.menuBar.setVisible((note.object as? Bool) ?? true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        selection.unregister()
    }

    /// Finder「打开方式…」/ 拖到 Dock 图标上的 `.mdx`：走正常导入流程
    /// （含「是否复制进词典库」的询问）。这条路径依赖 Info.plist 里的
    /// `CFBundleDocumentTypes` + `UTExportedTypeDeclarations` 声明，也正是把
    /// `.mdx` 从 Markdown 类型手里抢回来的那套声明。
    func application(_ application: NSApplication, open urls: [URL]) {
        let mdxPaths = urls
            .filter { $0.pathExtension.lowercased() == "mdx" }
            .map(\.path)
        guard !mdxPaths.isEmpty else { return }
        Diag.file.log("open-with: \(mdxPaths.count) mdx")
        AppState.shared?.importDictionaries(mdxPaths)
    }

    /// Register the 划词 hotkey from the saved setting (default ⌥D when unset).
    private func registerConfiguredHotKey() {
        let d = UserDefaults.standard
        if d.object(forKey: "hotKeyCode") != nil {
            selection.registerHotKey(keyCode: UInt32(d.integer(forKey: "hotKeyCode")),
                                     modifiers: UInt32(d.integer(forKey: "hotKeyMods")))
        } else {
            selection.registerHotKey()
        }
    }

    /// Directly show a HUD for a word at the screen center — a hotkey-independent
    /// way to verify HUD rendering (debug menu: ⌃⌥⌘H).
    func testHUD() {
        let screen = NSScreen.main?.frame ?? .zero
        let center = NSPoint(x: screen.midX, y: screen.midY)
        handleSelection(word: "serendipity", sourceApp: "Test", at: center)
    }

    private func handleSelection(word: String, sourceApp: String, at point: NSPoint) {
        guard let engine = Engine.shared else { return }
        Task { @MainActor in
            let entries = (try? await offMain { try engine.lookup(word) }) ?? []
            Diag.swipe.log("handleSelection hits=\(entries.count)") // no query content on disk
            let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            var hudEntries: [HUDEntry] = []
            for e in entries where !hudEntries.contains(where: { $0.id == e.dictId }) {
                hudEntries.append(HUDEntry(
                    id: e.dictId,
                    name: e.dictName,
                    color: Theme.brandColor(e.dictName, dark: dark),
                    brief: HUDController.plainBrief(from: e.html)
                ))
            }
            hud.show(HUDResult(word: word, sourceApp: sourceApp, entries: hudEntries), at: point)
        }
    }
}
