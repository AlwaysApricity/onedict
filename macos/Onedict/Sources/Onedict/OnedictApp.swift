import SwiftUI

/// 一典 Onedict — macOS app entry point (M2).
///
/// Window: hidden title bar with the fused search field (§3), default 1120×680.
/// The global 划词 service, HUD panel and pronunciation arrive in M3.
@main
struct OnedictApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(app)
                .environment(\.locale, app.uiLocale) // locale-localized SF Symbols follow the toggle
                .frame(minWidth: 900, minHeight: 560)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1120, height: 680)
        .commands { commands }
    }

    @CommandsBuilder
    private var commands: some Commands {
        // 一典 (app menu) — keep the standard 「关于一典」 About panel (icon + version +
        // copyright); just add 设置 right after it. Contact info lives in 一典帮助.
        CommandGroup(after: .appInfo) {
            Button(app.tr("设置…", "Settings…")) { app.go(.settings) }
                .keyboardShortcut(",", modifiers: .command)
        }
        // 文件 — the app has no documents, so File is just 导入词典.
        CommandGroup(replacing: .newItem) {
            Button(app.tr("导入词典…", "Import Dictionary…")) { app.importViaPanel() }
                .keyboardShortcut("o", modifiers: .command)
        }
        // 查询
        CommandMenu(app.tr("查询", "Lookup")) {
            Button(app.tr("在词条内查找", "Find in Entry")) { app.openFind() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(app.pageHTML == nil)
            Button(app.tr("查选中词条内文字", "Look Up Selected Text")) { app.lookupSelection() }
                .keyboardShortcut("d", modifiers: .command)
                .disabled(app.webSelection.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Divider()
            Button(app.tr("发音", "Pronounce")) { app.pronounce() }
                .keyboardShortcut("p", modifiers: .command)
                .disabled(app.currentHeadword == nil)
            Button(app.isFavorite ? app.tr("取消收藏", "Unfavorite") : app.tr("收藏", "Favorite")) { app.toggleFavorite() }
                .keyboardShortcut("s", modifiers: .command)
                .disabled(app.currentHeadword == nil)
            Divider()
            Button(app.tr("收藏列表", "Favorites")) { app.go(.favorites) }
                .keyboardShortcut("f", modifiers: [.command, .shift])
            Button(app.tr("历史", "History")) { app.go(.history) }
                .keyboardShortcut("y", modifiers: .command)
            Divider()
            Button(app.tr("后退", "Back")) { app.goBack() }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!app.canGoBack)
            Button(app.tr("前进", "Forward")) { app.goForward() }
                .keyboardShortcut("]", modifiers: .command)
                .disabled(!app.canGoForward)
        }
        // 显示 — merge into the system View menu (no duplicate 查看 menu).
        CommandGroup(after: .sidebar) {
            Button(app.tr("折叠 / 展开左栏", "Collapse / Expand Sidebar")) { app.toggleLeftColumn() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(app.screen != .lookup)
            Picker(app.tr("词条字号", "Font Size"), selection: Binding(get: { app.fontSize }, set: { app.setFontSize($0) })) {
                ForEach(FontSize.allCases) { Text(app.tr($0.label, $0.labelEn)).tag($0) }
            }
            Divider()
            Button(app.tr("词典管理…", "Manage Dictionaries…")) { app.go(.dictionaries) }
            Menu(app.tr("跳到词典", "Jump to Dictionary")) {
                ForEach(1...9, id: \.self) { n in
                    Button(app.tr("第 \(n) 本词典", "Dictionary \(n)")) { app.jumpToSection(n) }
                        .keyboardShortcut(KeyEquivalent("\(n)".first!), modifiers: .command)
                        .disabled(app.sections.count < n)
                }
            }
            .disabled(app.sections.isEmpty)
        }
        // 帮助
        CommandGroup(replacing: .help) {
            Button(app.tr("一典帮助", "Onedict Help")) { app.go(.about) }
                .keyboardShortcut("?", modifiers: .command)
            Button(app.tr("什么是 MDX?", "What is MDX?")) { app.go(.welcome) }
        }
    }
}
