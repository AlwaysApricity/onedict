import Foundation
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 收藏 (F7)

struct FavoritesScreen: View {
    @EnvironmentObject var app: AppState
    @State private var items: [FfiFavorite] = []

    var body: some View {
        CenteredColumn(width: 560) {
            ScreenHeader(back: app.tr("返回", "Back"), title: app.tr("收藏", "Favorites"),
                         subtitle: app.tr("\(items.count) 个词", "\(items.count) words")) {
                app.goLookup()
            }
            if items.isEmpty {
                EmptyHint(app.tr("在词条里点 ☆(或按 ⌘S)收藏一个词", "Tap ☆ in an entry (or press ⌘S) to favorite a word"))
            } else {
                ForEach(groups, id: \.label) { grp in
                    SectionLabel(text: bucketLabel(grp.label)).padding(.top, 20).padding(.bottom, 4)
                    ForEach(grp.items, id: \.id) { f in
                        FavoriteRow(fav: f, dictName: dictName(f.dictId)) {
                            app.commit(f.headword)
                        } onRemove: {
                            remove(f)
                        }
                    }
                }
            }
        }
        .task { await load() }
    }

    private struct Group { let label: String; let items: [FfiFavorite] }
    private var groups: [Group] {
        let order = ["今天", "昨天", "更早"]
        return order.compactMap { key in
            let g = items.filter { bucket($0.createdAt) == key }
            return g.isEmpty ? nil : Group(label: key, items: g)
        }
    }

    /// The bucket keys stay Chinese internally (stable grouping); localize at display.
    private func bucketLabel(_ key: String) -> String {
        switch key {
        case "今天": return app.tr("今天", "Today")
        case "昨天": return app.tr("昨天", "Yesterday")
        default: return app.tr("更早", "Earlier")
        }
    }

    private func bucket(_ createdAt: String) -> String {
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"; fmt.timeZone = .current
        guard let d = fmt.date(from: String(createdAt.prefix(10))) else { return "更早" }
        if Calendar.current.isDateInToday(d) { return "今天" }
        if Calendar.current.isDateInYesterday(d) { return "昨天" }
        return "更早"
    }

    private func dictName(_ id: Int64) -> String {
        app.dictionaries.first { $0.id == id }?.name ?? app.tr("词典", "Dictionary")
    }

    private func load() async {
        guard let e = app.engine else { return }
        items = (try? await offMain { try e.favorites(nil) }) ?? []
    }

    private func remove(_ f: FfiFavorite) {
        guard let e = app.engine else { return }
        Task {
            _ = try? await offMain { try e.toggleFavorite(f.headword, f.dictId, "主窗口") }
            await load()
        }
    }
}

private struct FavoriteRow: View {
    @EnvironmentObject var app: AppState
    let fav: FfiFavorite
    let dictName: String
    let onOpen: () -> Void
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(fav.headword)
                        .font(.system(size: 16.5, weight: .semibold, design: .serif))
                        .foregroundStyle(Theme.textPrimary)
                    Text(metaLine).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Button(action: onRemove) {
                Image(systemName: "star.fill").font(.system(size: 14)).foregroundStyle(Theme.accent)
            }
            .buttonStyle(.plain).help(app.tr("取消收藏", "Unfavorite"))
        }
        .padding(.vertical, 11)
        .overlay(Divider().overlay(Theme.separator), alignment: .bottom)
    }

    private var metaLine: String {
        let time = String(fav.createdAt.suffix(8).prefix(5))
        return "\(dictName) · \(localizedSource) · \(time)"
    }

    /// Origin is stored as a stable Chinese sentinel ("主窗口" / "划词" / "划词 · App");
    /// localize only for display so the DB stays consistent across language switches.
    private var localizedSource: String {
        let raw = fav.sourceApp
        if raw.isEmpty { return app.tr("主窗口", "Main window") }
        guard app.language == .en else { return raw }
        return raw.replacingOccurrences(of: "主窗口", with: "Main window")
                  .replacingOccurrences(of: "划词", with: "Selection")
    }
}

// MARK: - 历史 (F8)

struct HistoryScreen: View {
    @EnvironmentObject var app: AppState
    @State private var items: [FfiHistoryItem] = []

    var body: some View {
        CenteredColumn(width: 560) {
            ScreenHeader(
                back: app.tr("返回", "Back"), title: app.tr("历史", "History"),
                trailing: AnyView(
                    Button(app.tr("清空", "Clear")) { clear() }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                )
            ) { app.goLookup() }
            if items.isEmpty {
                EmptyHint(app.tr("还没有查询记录", "No lookups yet"))
            } else {
                ForEach(Array(items.enumerated()), id: \.offset) { _, h in
                    HStack {
                        Button { app.commit(h.headword) } label: {
                            Text(h.headword).font(.system(size: 14.5)).foregroundStyle(Theme.textPrimary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        Text(h.queriedAt).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, 10)
                    .overlay(Divider().overlay(Theme.separator), alignment: .bottom)
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let e = app.engine else { return }
        items = (try? await offMain { try e.history(limit: 300) }) ?? []
    }
    private func clear() {
        guard let e = app.engine else { return }
        Task { try? await offMain { try e.clearHistory() }; items = [] }
    }
}

// MARK: - 词典管理 (F1)

struct DictionariesScreen: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ScreenHeader(back: app.tr("设置", "Settings"),
                             title: app.dictionaries.isEmpty ? app.tr("词典", "Dictionaries")
                                    : app.tr("词典 · 共 \(app.dictionaries.count) 本", "Dictionaries · \(app.dictionaries.count)")) { app.go(.settings) }
            }
            .frame(maxWidth: 600).frame(maxWidth: .infinity)
            .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 10)

            if app.dictionaries.isEmpty {
                Spacer(); EmptyHint(app.tr("还没有词典 — 点下方按钮或拖入 .mdx", "No dictionaries yet — use the button below or drop in a .mdx")); Spacer()
            } else {
                List {
                    ForEach(app.dictionaries, id: \.id) { d in
                        DictRow(dict: d)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                    .onMove { app.move(from: $0, to: $1) } // 拖动排序 (F1)
                    .onDelete { idx in idx.map { app.dictionaries[$0].id }.forEach { app.remove($0) } }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .frame(maxWidth: 600).frame(maxWidth: .infinity)
            }

            Button { addDictionaries() } label: {
                Text(app.tr("＋ 添加词典文件或文件夹…", "＋ Add dictionary files or a folder…"))
                    .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity).padding(12)
                    .overlay(RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4]))
                        .foregroundStyle(Theme.separator))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 600).frame(maxWidth: .infinity)
            .padding(.horizontal, 24).padding(.vertical, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bgPrimary)
    }

    private func addDictionaries() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        if let mdx = UTType(filenameExtension: "mdx") { panel.allowedContentTypes = [mdx] }
        if panel.runModal() == .OK { app.importDictionaries(panel.urls.map(\.path)) }
    }
}

private struct DictRow: View {
    @EnvironmentObject var app: AppState
    let dict: FfiDictInfo

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11)).foregroundStyle(Theme.textSecondary.opacity(0.5))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    storageIcon
                    Text(dict.name).font(.system(size: 14.5)).foregroundStyle(Theme.textPrimary).lineLimit(1)
                }
                Text(meta).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            .help(dict.path)
            Spacer(minLength: 8)
            iconButton("chevron.up", app.tr("上移", "Move up")) { app.move(dict.id, up: true) }
            iconButton("chevron.down", app.tr("下移", "Move down")) { app.move(dict.id, up: false) }
            OnedictToggle(isOn: Binding(get: { dict.enabled },
                                        set: { app.setEnabled(dict.id, $0) }))
            iconButton("pencil", app.tr("重命名词典", "Rename dictionary")) { app.rename(dict) }
            iconButton("trash", app.tr("删除词典", "Delete dictionary")) { app.remove(dict.id) }
        }
        .padding(.vertical, 10)
        .overlay(Divider().overlay(Theme.separator), alignment: .bottom)
        .contentShape(Rectangle()) // whole row draggable for reorder
        .contextMenu {
            Button(app.tr("重命名…", "Rename…")) { app.rename(dict) }
            Button(app.tr("删除词典", "Delete dictionary"), role: .destructive) { app.remove(dict.id) }
        }
    }

    /// Library / external / missing, as a small icon before the name.
    private var storageIcon: some View {
        let missing = !FileManager.default.fileExists(atPath: dict.path)
        let managed = DictionaryLibrary.isManaged(dict.path)
        let symbol = missing ? "exclamationmark.triangle.fill"
            : (managed ? "archivebox.fill" : "link")
        let help = missing
            ? app.tr("原文件已不在,词典无法使用;请重新导入",
                     "Original file is missing — re-import it")
            : (managed
               ? app.tr("库内词典:已复制到一典词典库,原文件可以删除",
                        "In library: copied into Onedict — the originals can be deleted")
               : app.tr("外部词典:引用原文件,移动或删除原文件会失效",
                        "External: linked to the originals — moving or deleting them breaks it"))
        return Image(systemName: symbol)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle((missing ? Theme.accent : Theme.textSecondary).opacity(0.85))
            .frame(width: 13)
            .help(help)
            .accessibilityLabel(Text(help))
    }

    private func iconButton(_ symbol: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
                .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }

    private var meta: String {
        let n = NumberFormatter.localizedString(from: NSNumber(value: dict.entryCount), number: .decimal)
        return dict.mddCount > 0
            ? app.tr("\(n) 词条 · \(dict.mddCount) 资源卷", "\(n) entries · \(dict.mddCount) resource volumes")
            : app.tr("\(n) 词条", "\(n) entries")
    }
}

// MARK: - shared layout

/// A max-width, centered, scrollable content column (§3: 560/600px 居中列).
struct CenteredColumn<Content: View>: View {
    let width: CGFloat
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: width)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 80)
        }
        .background(Theme.bgPrimary)
    }
}

struct EmptyHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
            .frame(maxWidth: .infinity).padding(.vertical, 60)
    }
}
