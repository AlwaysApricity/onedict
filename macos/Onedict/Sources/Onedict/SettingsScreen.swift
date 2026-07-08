import SwiftUI

/// 设置 (§3). 外观 / 字号 分段 · 词典管理入口 · 划词与快捷键 · 关于.
struct SettingsScreen: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        CenteredColumn(width: 520) {
            ScreenHeader(back: app.tr("‹ 返回", "‹ Back"), title: app.tr("设置", "Settings")) { app.goLookup() }
                .padding(.bottom, 22)

            SectionLabel(text: app.tr("语言", "Language")).padding(.bottom, 10)
            SegmentedControl(
                options: [(0, "简体中文"), (1, "English")],
                selection: Binding(
                    get: { app.language == .en ? 1 : 0 },
                    set: { app.language = ($0 == 1) ? .en : .zh }
                )
            )
            .padding(.bottom, 20)

            SectionLabel(text: app.tr("外观", "Appearance")).padding(.bottom, 10)
            SegmentedControl(
                options: [(0, app.tr("浅色", "Light")), (1, app.tr("深色", "Dark"))],
                selection: Binding(
                    get: { app.isDark ? 1 : 0 },
                    set: { app.appearanceMode = ($0 == 1) ? .dark : .light }
                )
            )
            .padding(.bottom, 6)
            settingRow(app.tr("深色下反色词典", "Invert dictionaries in dark mode"),
                       app.tr("把浅色词典在深色模式下智能反色,图片保持正常",
                              "Smart-invert light dictionaries in dark mode; images stay normal"),
                       trailing: AnyView(OnedictToggle(isOn: $app.smartInvert)))
                .padding(.bottom, 14)

            SectionLabel(text: app.tr("词条字号", "Font size")).padding(.bottom, 10)
            SegmentedControl(
                options: FontSize.allCases.map { ($0, app.tr($0.label, $0.labelEn)) },
                selection: Binding(get: { app.fontSize }, set: { app.setFontSize($0) })
            )
            .padding(.bottom, 24)

            Button { app.go(.dictionaries) } label: {
                HStack {
                    Text(app.tr("词典管理", "Manage Dictionaries")).font(.system(size: 14)).foregroundStyle(Theme.textPrimary)
                    Spacer()
                    Text(app.tr("\(app.dictCount) 本 ›", "\(app.dictCount) ›")).font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(Theme.bgPanel)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain).padding(.bottom, 24)

            SectionLabel(text: app.tr("划词与快捷键", "Selection & Hotkey")).padding(.bottom, 6)
            settingRow(app.tr("划词快捷键", "Lookup hotkey"),
                       app.tr("在任意应用选中文本后唤起查询,可点击重设以避开冲突",
                              "Look up selected text in any app; click to rebind and avoid conflicts"),
                       trailing: AnyView(HotKeyRecorder()))
            settingRow(app.tr("右键「服务」查词", "Right-click Services lookup"),
                       app.tr("选中文字 → 右键 → 服务 →「用一典查询」。首次需在 系统设置 → 键盘 → 键盘快捷键 → 服务 中启用;\(app.hotKeyLabel) 划词仍是更快的主力方式。",
                              "Select text → right-click → Services → look up in Onedict. Enable it once in System Settings → Keyboard → Keyboard Shortcuts → Services; the \(app.hotKeyLabel) hotkey stays the faster primary way."),
                       trailing: AnyView(
                           Button(app.tr("打开服务设置", "Open Settings")) { openServicesSettings() }
                               .buttonStyle(.plain)
                               .font(.system(size: 12))
                               .foregroundStyle(Theme.accent)
                       ))
            settingRow(app.tr("启用划词查询", "Enable selection lookup"),
                       app.tr("关闭后仅保留主窗口查询", "When off, only the main window looks up"),
                       trailing: AnyView(OnedictToggle(isOn: $app.swipeLookupEnabled)))
            settingRow(app.tr("菜单栏常驻图标", "Menu bar icon"),
                       app.tr("点击即弹出迷你搜索框", "Click for a mini search box"),
                       trailing: AnyView(OnedictToggle(isOn: $app.menubarIcon)))
            settingRow(app.tr("恢复上次窗口", "Restore last window"),
                       app.tr("记忆尺寸 / 位置 / 左栏状态", "Remember size / position / sidebar state"),
                       trailing: AnyView(OnedictToggle(isOn: $app.restoreWindow)))

            SectionLabel(text: app.tr("在线词典", "Online dictionaries")).padding(.top, 18).padding(.bottom, 6)
            settingRow(app.tr("维基百科 · 中文", "Wikipedia · Chinese"),
                       app.tr("作为在线词典追加在词条末尾,摘要缓存 7 天",
                              "Appended after entries as an online source; summaries cached 7 days"),
                       trailing: AnyView(OnedictToggle(isOn: $app.wikiZh)))
            settingRow(app.tr("维基百科 · 英文", "Wikipedia · English"),
                       app.tr("英文维基摘要(默认关闭)", "English Wikipedia summaries (off by default)"),
                       trailing: AnyView(OnedictToggle(isOn: $app.wikiEn)))

            VStack(alignment: .leading, spacing: 2) {
                Text(app.tr("一典 Onedict 1.0", "Onedict 1.0"))
                Text(app.tr("所有数据仅保存在本机,永不上传。", "All data stays on this Mac. Never uploaded."))
            }
            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            .padding(.top, 28)
        }
    }

    private func settingRow(_ label: String, _ desc: String, trailing: AnyView) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 14)).foregroundStyle(Theme.textPrimary)
                Text(desc).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            trailing
        }
        .padding(.vertical, 11)
        .overlay(Divider().overlay(Theme.separator), alignment: .bottom)
    }

    /// Open System Settings so the user can enable the 「用一典查询」 Service. macOS
    /// forbids an app from enabling its own Service (security), so we can only guide
    /// there. The Services list lives under Keyboard → Keyboard Shortcuts → Services;
    /// the exact deep-link anchor isn't stable across macOS versions, so fall back to
    /// the Keyboard pane (the row text spells out the full path).
    private func openServicesSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.keyboard?Services",
            "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
        ]
        for s in candidates {
            if let url = URL(string: s), NSWorkspace.shared.open(url) { return }
        }
    }
}

/// Records a new 划词 global hotkey (click → press a combo with ⌘/⌥/⌃). Stores
/// the Carbon key + modifiers so the app can rebind away from a conflicting tool.
private struct HotKeyRecorder: View {
    @EnvironmentObject var app: AppState
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        Button { recording ? stop() : start() } label: {
            Text(recording ? app.tr("按下新快捷键…", "Press new shortcut…") : app.hotKeyLabel)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(recording ? Theme.accent : Theme.textPrimary)
                .frame(minWidth: 58)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Theme.bgPanel))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .stroke(recording ? Theme.accent : Theme.separator, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(app.tr("点击后按下新的划词快捷键(需含 ⌘ / ⌥ / ⌃);Esc 取消",
                     "Click, then press a new hotkey (must include ⌘ / ⌥ / ⌃); Esc to cancel"))
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handle(event); return nil // swallow the keystroke while recording
        }
    }

    private func stop() {
        recording = false
        if let m = monitor { NSEvent.removeMonitor(m); monitor = nil }
    }

    private func handle(_ event: NSEvent) {
        if event.keyCode == 53 { stop(); return } // Esc cancels
        let f = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // Require a non-shift modifier so the combo can't clash with plain typing.
        guard f.contains(.command) || f.contains(.option) || f.contains(.control) else {
            NSSound.beep(); return
        }
        var carbon = 0
        if f.contains(.command) { carbon |= 256 }   // cmdKey
        if f.contains(.option)  { carbon |= 2048 }  // optionKey
        if f.contains(.control) { carbon |= 4096 }  // controlKey
        if f.contains(.shift)   { carbon |= 512 }   // shiftKey
        var label = ""
        if f.contains(.control) { label += "⌃" }
        if f.contains(.option)  { label += "⌥" }
        if f.contains(.shift)   { label += "⇧" }
        if f.contains(.command) { label += "⌘" }
        label += event.keyCode == 49 ? "Space" : (event.charactersIgnoringModifiers ?? "?").uppercased()
        app.setHotKey(code: Int(event.keyCode), mods: carbon, label: label)
        stop()
    }
}
