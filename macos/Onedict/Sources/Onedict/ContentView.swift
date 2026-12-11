import ApplicationServices
import SwiftUI
import UniformTypeIdentifiers

/// The main window: 52px title bar (fused search), non-blocking AX banner, and
/// the content area that swaps between the six screens (§3). Drop overlay + toast
/// float on top.
struct ContentView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                TitleBar()
                Divider().overlay(Theme.separator)
                // Only nag about Accessibility when it isn't actually granted.
                if app.banner && app.screen == .lookup && !AXIsProcessTrusted() {
                    AXBanner()
                    Divider().overlay(Theme.separator)
                }
                content
            }
            .background(Theme.bgPrimary)

            if app.screen == .welcome {
                WelcomeScreen().transition(.opacity)
            }
            if app.dropActive {
                DropOverlay()
            }
            if let toast = app.toast {
                ToastView(message: toast)
            }
            if let p = app.importProgress {
                ImportProgressView(progress: p)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: app.importProgress)
        .frame(minWidth: 900, minHeight: 560)
        .background(WindowAccessor { window in
            // §3 记忆尺寸/位置 — honor the 恢复上次窗口 setting.
            window.setFrameAutosaveName(app.restoreWindow ? "OnedictMainWindow" : "")
        })
        .preferredColorScheme(app.appearanceMode.colorScheme)
        .onDrop(of: [.fileURL], isTargeted: dropBinding) { handleDrop($0) }
        .onAppear { app.systemAppearanceChanged(colorScheme == .dark) }
        .onChange(of: colorScheme) { app.systemAppearanceChanged($0 == .dark) }
    }

    @ViewBuilder private var content: some View {
        switch app.screen {
        case .lookup, .welcome:
            LookupScreen()
        case .favorites:
            FavoritesScreen()
        case .history:
            HistoryScreen()
        case .dictionaries:
            DictionariesScreen()
        case .settings:
            SettingsScreen()
        case .about:
            AboutScreen()
        }
    }

    private var dropBinding: Binding<Bool> {
        Binding(get: { app.dropActive }, set: { app.dropActive = $0 })
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var paths: [String] = []
        let group = DispatchGroup()
        for p in providers {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.pathExtension.lowercased() == "mdx" { paths.append(url.path) }
                group.leave()
            }
        }
        group.notify(queue: .main) { if !paths.isEmpty { app.importDictionaries(paths) } }
        return true
    }
}

// MARK: - Title bar (§4.3)

private struct TitleBar: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        HStack(spacing: 8) {
            Spacer().frame(width: 62) // traffic-light inset
            // The left-column collapse only applies to the 查词 two-column view;
            // hide it on the full-page screens (a fixed spacer keeps layout stable).
            if app.screen == .lookup {
                TitleIconButton(symbol: "sidebar.left", help: app.tr("折叠左栏 ⌘⇧L", "Collapse sidebar ⌘⇧L")) { app.toggleLeftColumn() }
                // Back/forward — the standard escape hatch after following an
                // in-entry link (cross-ref, or a scanned dict's 上一页/下一页).
                TitleIconButton(symbol: "chevron.backward", help: app.tr("后退 ⌘[", "Back ⌘["),
                                enabled: app.canGoBack) { app.goBack() }
                TitleIconButton(symbol: "chevron.forward", help: app.tr("前进 ⌘]", "Forward ⌘]"),
                                enabled: app.canGoForward) { app.goForward() }
            } else {
                Color.clear.frame(width: 28, height: 28)
            }
            SearchField().frame(maxWidth: 440).frame(maxWidth: .infinity)
            TitleIconButton(symbol: "star", help: app.tr("收藏 ⌘⇧F", "Favorites ⌘⇧F"),
                            active: app.screen == .favorites) { app.go(.favorites) }
            TitleIconButton(symbol: "clock", help: app.tr("历史 ⌘Y", "History ⌘Y"),
                            active: app.screen == .history) { app.go(.history) }
            TitleIconButton(symbol: "textformat.size", help: app.tr("字号 \(app.fontSize.label)", "Font size \(app.fontSize.labelEn)")) { app.cycleFontSize() }
            TitleIconButton(symbol: "slider.horizontal.3", help: app.tr("设置 ⌘,", "Settings ⌘,"),
                            active: app.screen == .settings) { app.go(.settings) }
        }
        .padding(.horizontal, 16)
        .frame(height: Theme.titleBarHeight)
        .background(Theme.bgPrimary)
    }
}

/// Non-blocking accessibility guidance (§2 F5 / prototype): 朱砂 dot + copy +
/// 前往授权 / 稍后.
private struct AXBanner: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Theme.accent).frame(width: 6, height: 6)
            Text(app.tr("开启划词查询", "Enable selection lookup")).font(.system(size: 12.5)).foregroundStyle(Theme.textPrimary)
            Text(app.tr("在任意应用中选中文本,按 ⌥D 即查——需要「辅助功能」权限",
                        "Select text in any app and press ⌥D to look it up — needs Accessibility permission"))
                .font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
            Spacer()
            Button(app.tr("前往授权", "Grant access")) { openAccessibilitySettings() }
                .buttonStyle(.plain).foregroundStyle(Theme.accent).font(.system(size: 12.5, weight: .medium))
            Button(app.tr("稍后", "Later")) { app.banner = false }
                .buttonStyle(.plain).foregroundStyle(Theme.textSecondary).font(.system(size: 12.5))
        }
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background(Theme.bgPanel)
    }

    private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        app.banner = false
    }
}

// MARK: - Overlays

private struct DropOverlay: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [7]))
                .foregroundStyle(Theme.accent)
                .background(Theme.textSecondary.opacity(0.08))
            Text(app.tr("松开,导入 .mdx 词典文件", "Release to import a .mdx dictionary"))
                .font(.system(size: 14)).foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 24).padding(.vertical, 14)
                .background(Theme.bgPrimary)
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.separator, lineWidth: 1))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
        }
        .padding(8)
        .allowsHitTesting(false)
    }
}

/// Grabs the hosting NSWindow so we can set its frame-autosave name (§3 窗口记忆).
private struct WindowAccessor: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { if let w = view.window { onWindow(w) } }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private struct ToastView: View {
    let message: String
    var body: some View {
        VStack {
            Spacer()
            Text(message)
                .font(.system(size: 12.5)).foregroundStyle(Theme.textPrimary)
                .padding(.horizontal, 18).padding(.vertical, 9)
                .background(Theme.bgPanel)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Theme.separator, lineWidth: 1))
                .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
                .padding(.bottom, 56)
        }
        .allowsHitTesting(false)
    }
}

/// R15 · quiet centered import-progress card + light scrim (the engine is busy
/// indexing 100k+ entries; show it rather than appear frozen).
private struct ImportProgressView: View {
    @EnvironmentObject var app: AppState
    let progress: ImportProgress
    var body: some View {
        ZStack {
            Color.black.opacity(0.06).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView().controlSize(.small)
                Text(progress.phase == .copying
                     ? app.tr("正在复制「\(progress.name)」", "Copying \(progress.name)")
                     : app.tr("正在导入「\(progress.name)」", "Importing \(progress.name)"))
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary).lineLimit(1).truncationMode(.middle)
                Text(progress.phase == .copying
                     ? app.tr("复制到词典库…", "Copying into the library…")
                     : (progress.total > 1 ? app.tr("\(progress.current) / \(progress.total) 本", "\(progress.current) / \(progress.total)") : app.tr("正在建立索引…", "Building index…")))
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 30).padding(.vertical, 24)
            .frame(maxWidth: 340)
            .background(RoundedRectangle(cornerRadius: 14).fill(Theme.bgPanel))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.separator, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
        }
    }
}
