import SwiftUI

/// 查词双栏 (§3/§4). Left = 280pt suggestions / neighbors / recent (collapsible);
/// right = sticky 胶囊栏 + serif headword header + WKWebView entry bodies.
struct LookupScreen: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        HStack(spacing: 0) {
            if !app.leftCollapsed {
                LeftColumn()
                    .frame(width: Theme.leftColumnWidth)
                    .background(Theme.bgPanel)
                    .transition(.move(edge: .leading).combined(with: .opacity))
                Divider().overlay(Theme.separator)
            }
            RightColumn()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.bgPrimary)
        }
    }
}

// MARK: - Left column

private struct LeftColumn: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !app.suggestions.isEmpty {
                    label(app.tr("候选", "Suggestions"))
                    ForEach(Array(app.suggestions.enumerated()), id: \.element.id) { idx, s in
                        WordRow(word: s.word, note: s.note, selected: idx == app.selected) {
                            app.commit(s.word)
                        }
                    }
                } else if app.currentHeadword != nil, !app.neighbors.isEmpty {
                    label(app.tr("邻近词", "Nearby"))
                    ForEach(app.neighbors, id: \.self) { w in
                        WordRow(word: w, note: "", selected: w == app.currentHeadword) {
                            app.commit(w)
                        }
                    }
                } else {
                    idle
                }
            }
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder private var idle: some View {
        if app.hasDictionaries, !app.recentHistory.isEmpty {
            // Sidebar is useful before typing: recent lookups (§3, best practice).
            label(app.tr("最近查询", "Recent"))
            ForEach(app.recentHistory, id: \.self) { w in
                WordRow(word: w, note: "", selected: false, action: { app.commit(w) },
                        onDelete: { app.deleteHistoryItem(w) })
            }
        } else if app.hasDictionaries {
            label(app.tr("提示", "Tip"))
            Text(app.tr("输入一个词,或在任意应用中\n选中文本后按 \(app.hotKeyLabel)",
                        "Type a word — or select text in any app\nand press \(app.hotKeyLabel)"))
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18).padding(.top, 4)
        } else {
            label(app.tr("提示", "Tip"))
            Text(app.tr("把 .mdx 文件拖进来", "Drag a .mdx file here"))
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 18).padding(.top, 4)
        }
    }

    private func label(_ t: String) -> some View {
        SectionLabel(text: t).padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 6)
    }
}

private struct WordRow: View {
    @EnvironmentObject var app: AppState
    let word: String
    let note: String
    let selected: Bool
    let action: () -> Void
    var onDelete: (() -> Void)? = nil // R18: hover-× for recent-history rows
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Circle().fill(Theme.accent).frame(width: 5, height: 5).opacity(selected ? 1 : 0)
                Text(word).font(.system(size: 14)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                Spacer(minLength: 0)
                if !note.isEmpty {
                    Text(note).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                }
            }
            .padding(.vertical, 6.5).padding(.horizontal, 18)
            .background(selected ? Theme.textSecondary.opacity(0.08)
                        : (hover ? Theme.textSecondary.opacity(0.05) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if let onDelete, hover {
                Button(action: onDelete) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12)).foregroundStyle(Theme.textSecondary.opacity(0.55))
                        .padding(.trailing, 13).padding(.leading, 10).padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(app.tr("从最近查询移除", "Remove from recent"))
            }
        }
        .onHover { hover = $0 }
    }
}

// MARK: - Right column

private struct RightColumn: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        if let html = app.pageHTML {
            VStack(spacing: 0) {
                // 胶囊栏/词头必须按内容高度占位：全屏切换等瞬时异常尺寸下，
                // VStack 会把「可伸缩」的 ScrollView 和「可压缩」的 Text 压成 0，
                // 且不再恢复 —— 表现为词头和胶囊栏消失，只剩固定尺寸的按钮行。
                CapsuleBar()
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                EntryHeader()
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                if app.findVisible { FindBar() }
                EntryWebView(html: ReadingLayout.styling(html, contentWidth: app.bodyWidth), engine: app.engine, scrollTarget: app.scrollToDict,
                             onActiveSection: { [weak app] id in app?.activeSection = id },
                             findText: app.findText, findNonce: app.findNonce,
                             findForward: app.findForward, findVisible: app.findVisible,
                             onFindResult: { [weak app] found in app?.onFindResult(found) },
                             onSelection: { [weak app] s in app?.webSelection = s })
            }
        } else if let word = app.notFoundWord {
            NotFoundView(word: word, suggestions: app.didYouMean) { app.commit($0) }
        } else {
            EmptyStateView()
        }
    }
}

/// R9 · 词条内查找条 (⌘F). WebKit-native find over the current entry (spans the
/// per-dict Shadow DOM); ⏎ 下一个, ⇧⏎/↑ 上一个, Esc 关闭. ⌘L 才聚焦顶部查词框.
private struct FindBar: View {
    @EnvironmentObject var app: AppState
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            TextField(app.tr("在词条内查找", "Find in entry"), text: $app.findText)
                .textFieldStyle(.plain).font(.system(size: 13))
                .focused($focused)
                .onSubmit { app.findNext() }
                .frame(maxWidth: 240)
            if app.findStatus == .notFound, !app.findText.isEmpty {
                Text(app.tr("无结果", "No results")).font(.system(size: 11.5)).foregroundStyle(Theme.accent)
            }
            Spacer(minLength: 8)
            // Make the prev/next affordance explicit (the reported gap).
            Text(app.tr("⏎ 下一处 · ⇧⏎ 上一处", "⏎ Next · ⇧⏎ Prev"))
                .font(.system(size: 11)).foregroundStyle(Theme.textSecondary.opacity(0.6))
            findButton("chevron.up", app.tr("上一处 ⇧⏎", "Previous ⇧⏎"), dimWhenEmpty: true) { app.findPrev() }
            findButton("chevron.down", app.tr("下一处 ⏎", "Next ⏎"), dimWhenEmpty: true) { app.findNext() }
            findButton("xmark", app.tr("关闭 Esc", "Close Esc"), dimWhenEmpty: false) { app.closeFind() }
            // ⇧⏎ → 上一处 (plain ⏎ is handled by the field's onSubmit).
            Button("") { app.findPrev() }
                .keyboardShortcut(.return, modifiers: .shift)
                .frame(width: 0, height: 0).opacity(0)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Theme.bgPanel)
        .overlay(Divider().overlay(Theme.separator), alignment: .bottom)
        .onAppear { focused = true }
        .onExitCommand { app.closeFind() } // Esc
    }

    private func findButton(_ symbol: String, _ help: String, dimWhenEmpty: Bool,
                            _ action: @escaping () -> Void) -> some View {
        let disabled = dimWhenEmpty && app.findText.isEmpty
        return Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary.opacity(disabled ? 0.3 : 1))
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help).disabled(disabled)
    }
}

/// Sticky 胶囊栏 (§4.3): hit-dictionary capsules, brand-colored, ⌘n tooltips.
private struct CapsuleBar: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(app.sections.enumerated()), id: \.element.id) { i, s in
                        let isActive = s.id == app.activeSection
                        // Only the selected capsule follows the custom tint; the
                        // others keep their dictionary brand color.
                        let activeFill = app.customCapsuleTint ? app.capsuleTintColor : s.color
                        let activeText: Color = (app.customCapsuleTint && app.capsuleTintPrefersDarkText)
                            ? Color.black.opacity(0.82) : .white
                        Button { app.jump(to: s.id) } label: {
                            Text(s.name)
                                .font(.system(size: 12, weight: isActive ? .medium : .regular))
                                .foregroundStyle(isActive ? activeText : s.color)
                                .padding(.horizontal, 12).padding(.vertical, 3.5)
                                .background(Capsule().fill(isActive ? activeFill : Color.clear))
                                .overlay(Capsule().stroke(s.color.opacity(isActive ? 0 : 0.5), lineWidth: 1))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("⌘\(i + 1)")
                        .id(s.id)
                    }
                }
                .padding(.horizontal, 44).padding(.vertical, 10)
            }
            // Keep the highlighted capsule in view as scroll-spy advances it.
            .onChange(of: app.activeSection) { id in
                guard let id else { return }
                if app.reduceMotion { proxy.scrollTo(id, anchor: .center) }
                else { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .background(Theme.bgPrimary.opacity(0.82))
        .overlay(Divider().overlay(Theme.separator), alignment: .bottom)
    }
}

/// Native serif headword header (§4.2 product identity) + speak / star / ⌘D hint.
private struct EntryHeader: View {
    @EnvironmentObject var app: AppState
    @State private var starScale: CGFloat = 1

    /// §4.4 #3: one elastic scale (1→1.45→.92→1, ~350ms), no particles.
    private func bounceStar() {
        guard !app.reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.12)) { starScale = 1.45 }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            withAnimation(.easeInOut(duration: 0.10)) { starScale = 0.92 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.10) {
                withAnimation(.easeOut(duration: 0.13)) { starScale = 1 }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(app.currentHeadword ?? "")
                .font(.headword(34))
                .foregroundStyle(Theme.textPrimary)
                .kerning(0.2)
                .multilineTextAlignment(app.headwordAlignment.textAlignment)
                .frame(maxWidth: .infinity, alignment: app.headwordAlignment.alignment)
            HStack(spacing: 12) {
                Button { app.pronounce() } label: {
                    Image(systemName: "speaker.wave.2").font(.system(size: 14))
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain).help(app.tr("发音 ⌘P", "Pronounce ⌘P"))
                .accessibilityLabel(app.tr("发音", "Pronounce"))
                Button { app.toggleFavorite(); bounceStar() } label: {
                    Image(systemName: app.isFavorite ? "star.fill" : "star").font(.system(size: 15))
                        .foregroundStyle(app.isFavorite ? Theme.accent : Theme.textSecondary)
                        .scaleEffect(starScale)
                }
                .buttonStyle(.plain).help(app.tr("收藏 ⌘S", "Favorite ⌘S"))
                .accessibilityLabel(app.isFavorite ? app.tr("取消收藏", "Unfavorite") : app.tr("收藏", "Favorite"))
                Spacer()
                Text(app.tr("选中词条内文字按 ⌘D 跳查", "Select text in an entry, press ⌘D to look up"))
                    .font(.system(size: 11)).foregroundStyle(Theme.textSecondary.opacity(0.7))
            }
        }
        .padding(.horizontal, 44).padding(.top, 22).padding(.bottom, 14)
    }
}

/// Empty state (§3): a single focal app icon + tagline + hint, tightly grouped
/// and centered — no watermark (the icon already carries the 「典」identity).
struct EmptyStateView: View {
    @EnvironmentObject var app: AppState
    private var appIcon: NSImage {
        NSImage(named: "AppIcon") ?? NSApplication.shared.applicationIconImage
    }

    var body: some View {
        VStack(spacing: 20) {
            Image(nsImage: appIcon)
                .resizable().interpolation(.high)
                .frame(width: 100, height: 100)
            VStack(spacing: 10) {
                Text(app.tr("一本安静、漂亮、飞快的词典", "A quiet, beautiful, blazing-fast dictionary"))
                    .font(.system(size: 15, weight: .medium, design: .serif))
                    .foregroundStyle(Theme.textSecondary)
                Text(app.tr("输入一个词,或在任意应用中选中文本后按 \(app.hotKeyLabel)",
                            "Type a word — or select text in any app and press \(app.hotKeyLabel)"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary.opacity(0.8))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .offset(y: -34) // sit at the optical center (slightly above geometric)
    }
}

/// 查无此词 (§3): 34px 衬线灰字词头 + "你可能想找" + 近似词胶囊.
struct NotFoundView: View {
    @EnvironmentObject var app: AppState
    let word: String
    let suggestions: [String]
    let onPick: (String) -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text(word)
                .font(.system(size: 34, weight: .regular, design: .serif))
                .foregroundStyle(Theme.textSecondary.opacity(0.6))
            Text(app.tr("没有找到这个词。你可能想找:", "No entry for this word. Did you mean:"))
                .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
            HStack(spacing: 8) {
                ForEach(suggestions.prefix(6), id: \.self) { s in
                    NearWordChip(word: s) { onPick(s) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding(40)
    }
}

private struct NearWordChip: View {
    let word: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Text(word).font(.system(size: 13))
                .foregroundStyle(hover ? Theme.accent : Theme.textPrimary)
                .padding(.horizontal, 14).padding(.vertical, 5)
                .overlay(Capsule().stroke(hover ? Theme.accent : Theme.separator, lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}
