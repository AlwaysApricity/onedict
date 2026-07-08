import AppKit
import SwiftUI

/// 帮助 / 关于 一典 — a proper product introduction (what / why / how), organized
/// from the README & PRD. Reached from the 帮助 menu.
struct AboutScreen: View {
    @EnvironmentObject var app: AppState

    private var appIcon: NSImage {
        NSImage(named: "AppIcon") ?? NSApplication.shared.applicationIconImage
    }

    var body: some View {
        CenteredColumn(width: 640) {
            ScreenHeader(back: app.tr("‹ 返回", "‹ Back"), title: app.tr("帮助", "Help")) { app.goLookup() }
                .padding(.bottom, 24)

            // Hero
            VStack(spacing: 12) {
                Image(nsImage: appIcon).resizable().interpolation(.high)
                    .frame(width: 96, height: 96)
                Text(app.tr("一典 Onedict", "Onedict"))
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .foregroundStyle(Theme.textPrimary)
                Text(app.tr("一本安静、漂亮、飞快的词典。", "A quiet, beautiful, blazing-fast dictionary."))
                    .font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 8)

            heading(app.tr("一典是什么", "What is Onedict"))
            paragraph(app.tr("""
            一典是一款 macOS 原生词典应用。它加载你本地的 MDX/MDD 词典文件,提供极速、极美的\
            查词体验;内置维基百科作为在线词源,支持全局划词、收藏回看与系统发音。

            它不是背单词软件、翻译软件、AI 学习助手,也不是词典商店——这几个"不是"写进了产品宪法。
            """, """
            Onedict is a native macOS dictionary. It loads your local MDX/MDD dictionary files and \
            gives you a blazing-fast, beautiful lookup experience; Wikipedia is built in as an online \
            source, with global selection lookup, saved favorites, and system pronunciation.

            It is not a flashcard app, a translator, an AI study assistant, or a dictionary store — \
            these "nots" are written into the product's constitution.
            """))

            heading(app.tr("为什么做一典", "Why Onedict"))
            paragraph(app.tr("""
            市面上的词典软件,要么臃肿迟缓,要么审美停在上个时代,要么把"查个词"做成了发烧友的配置游戏。

            一典只信一件事:简单就是美。每加一个功能,先问能不能不加。排印即界面——词典的内容本身\
            就是最美的素材,设计的全部工作是为文字提供一个安静、精确、有呼吸感的舞台,然后消失。
            """, """
            Most dictionary software is either bloated and sluggish, stuck in a past decade's aesthetic, \
            or turns "looking up a word" into a hobbyist's configuration game.

            Onedict believes one thing: simple is beautiful. Before adding any feature, we first ask \
            whether it can be left out. Typography is the interface — the dictionary content is itself \
            the most beautiful material, and design's whole job is to give the text a quiet, precise, \
            breathing stage, and then disappear.
            """))

            heading(app.tr("快速上手", "Getting started"))
            step(1, app.tr("导入词典", "Import a dictionary"),
                 app.tr("菜单 文件 → 导入词典(⌘O),或把 .mdx 文件直接拖进窗口。同名 .mdd(真人发音、图片)放在同一目录会自动关联。",
                        "File → Import Dictionary (⌘O), or drag a .mdx file into the window. A .mdd of the same name (audio, images) in the same folder is linked automatically."))
            step(2, app.tr("查词", "Look up"),
                 app.tr("直接打字,↑↓ 选候选、回车查看。左栏显示邻近词,像翻纸质词典一样连续。",
                        "Just type; use ↑↓ to pick a suggestion and Return to open it. The left column shows nearby words, continuous like flipping through a paper dictionary."))
            step(3, app.tr("划词", "Selection lookup"),
                 app.tr("在任意 App(浏览器、PDF、电子书)选中文字,按 ⌥D,光标旁即浮出释义。",
                        "Select text in any app (browser, PDF, e-book) and press ⌥D — the definition pops up next to your cursor."))

            heading(app.tr("核心功能", "Core features"))
            feature(app.tr("聚合查询", "Aggregated lookup"),
                    app.tr("多本词典按你的顺序同页展示,顶部胶囊栏一键跳转;支持 * ? 通配、词形还原、近似词。",
                           "Multiple dictionaries on one page in your order, with a capsule bar up top for one-tap jumps; supports * ? wildcards, lemmatization, and fuzzy matches."))
            feature(app.tr("双栏阅读", "Two-column reading"),
                    app.tr("左栏候选 / 邻近词,右栏词条;⌘⇧L 折叠成纯净阅读模式。",
                           "Suggestions / nearby words on the left, the entry on the right; ⌘⇧L collapses into a clean reading mode."))
            feature(app.tr("维基百科", "Wikipedia"),
                    app.tr("中 / 英维基作为在线词典追加在词条末尾,摘要缓存 7 天,离线或超时自动隐藏。",
                           "Chinese / English Wikipedia appended after entries as an online source, summaries cached 7 days, hidden automatically when offline or timed out."))
            feature(app.tr("全局划词", "Global selection lookup"),
                    app.tr("Accessibility 读取选区优先、模拟 ⌘C 兜底,读完自动还原剪贴板,你无感。",
                           "Reads the selection via Accessibility first, falls back to a simulated ⌘C, and restores your clipboard afterward — you won't notice."))
            feature(app.tr("发音", "Pronunciation"),
                    app.tr("MDD 内嵌真人音频优先,无则系统 TTS,按词头自动选中 / 英文语音(⌘P)。",
                           "Prefers real audio embedded in the MDD, falls back to system TTS, auto-selecting a Chinese / English voice by the headword (⌘P)."))
            feature(app.tr("收藏与历史", "Favorites & history"),
                    app.tr("一键收藏,按今天 / 昨天 / 更早回看;历史自动去重记录,只存本机。",
                           "Save with one tap and revisit by Today / Yesterday / Earlier; history is de-duplicated and stored only on this Mac."))

            heading(app.tr("快捷键", "Shortcuts"))
            VStack(spacing: 0) {
                shortcut("⌥D", app.tr("全局划词查询", "Global selection lookup"), "⌘S", app.tr("收藏 / 取消收藏", "Favorite / Unfavorite"))
                shortcut(app.tr("⌘F / 打字", "⌘F / type"), app.tr("聚焦搜索框", "Focus search box"), "⌘Y", app.tr("历史", "History"))
                shortcut("↑ ↓ ↩", app.tr("选择候选", "Select suggestion"), "⌘⇧F", app.tr("收藏列表", "Favorites list"))
                shortcut("⌘P", app.tr("发音", "Pronounce"), "⌘⇧L", app.tr("折叠左栏", "Collapse sidebar"))
                shortcut("⌘1…9", app.tr("跳转第 n 本词典", "Jump to dictionary n"), "⌘, ", app.tr("设置", "Settings"))
                shortcut("⌘[ / ⌘]", app.tr("查询后退 / 前进", "Back / Forward"), "⌘O", app.tr("导入词典", "Import dictionary"))
            }
            .padding(.top, 4)

            heading(app.tr("什么是 MDX / MDD?", "What are MDX / MDD?"))
            paragraph(app.tr("""
            MDX / MDD 是词典爱好者社区通行的词典文件格式,牛津、朗文、韦氏等主流词典均有此格式流通。\
            MDX 存放词条正文,MDD 存放图片 / 音频等资源。一典只读取你本地的文件,不分发任何词典内容。
            """, """
            MDX / MDD are the dictionary file formats common in the dictionary-hobbyist community; major \
            dictionaries such as Oxford, Longman, and Merriam-Webster circulate in this format. MDX holds \
            the entry text, MDD holds resources like images and audio. Onedict only reads your local files \
            and distributes no dictionary content.
            """))

            heading(app.tr("隐私", "Privacy"))
            paragraph(app.tr("""
            所有数据——词典索引、收藏、历史——只保存在本机 ~/Library/Application Support/Onedict/,\
            永不上传,无账号,无遥测。仅当你开启维基时才会向 Wikipedia 请求摘要(可在设置关闭)。
            """, """
            All data — the dictionary index, favorites, and history — is stored only on this Mac at \
            ~/Library/Application Support/Onedict/, never uploaded, with no account and no telemetry. \
            Only when you enable Wikipedia does it request summaries from Wikipedia (which you can turn \
            off in Settings).
            """))

            heading(app.tr("关于", "About"))
            paragraph(app.tr("""
            一典 Onedict 1.0 · 简单就是美。

            一典是一款为 macOS 打造的本地词典应用。它只专注一件事——把查词做到安静、漂亮、飞快;\
            每一处设计,都是为了让文字本身更好地呈现。

            © 2026 爆裂队长NEXT · 一典 Onedict
            """, """
            Onedict 1.0 · Simple is beautiful.

            Onedict is a native macOS dictionary. It focuses on one thing — making word lookup quiet, \
            beautiful, and fast; every detail exists to present the words themselves at their best.

            © 2026 BLCaptain · Onedict
            """))

            heading(app.tr("联系作者", "Contact"))
            VStack(spacing: 0) {
                ContactRow(icon: .asset("github"), label: "github.com/dososo") {
                    open("https://github.com/dososo")
                }
                ContactRow(icon: .asset("xlogo"), label: "@thinkszyg") {
                    open("https://x.com/thinkszyg")
                }
                ContactRow(icon: .symbol("envelope.fill"), label: "blteam2026@outlook.com") {
                    open("mailto:blteam2026@outlook.com")
                }
            }
            .padding(.top, 2).padding(.bottom, 40)
        }
    }

    /// Open an external link (http/https → browser, mailto: → the mail client), the
    /// platform-standard behavior for About/contact links.
    private func open(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }

    // MARK: - building blocks

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Theme.textPrimary)
            .padding(.top, 26).padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func paragraph(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(Theme.textPrimary.opacity(0.85))
            .lineSpacing(5)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func step(_ n: Int, _ title: String, _ desc: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(n)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.accent))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.textPrimary)
                Text(desc).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func feature(_ title: String, _ desc: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(Theme.accent).frame(width: 5, height: 5).padding(.top, 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .medium)).foregroundStyle(Theme.textPrimary)
                Text(desc).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                    .lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shortcut(_ k1: String, _ d1: String, _ k2: String, _ d2: String) -> some View {
        HStack(spacing: 0) {
            kbdCell(k1, d1)
            kbdCell(k2, d2)
        }
        .padding(.vertical, 7)
        .overlay(Divider().overlay(Theme.separator), alignment: .bottom)
    }

    private func kbdCell(_ key: String, _ desc: String) -> some View {
        HStack(spacing: 10) {
            Text(key)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
                .frame(minWidth: 62, alignment: .leading)
            Text(desc).font(.system(size: 13)).foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A single clickable contact link (icon + value). Brand icons (GitHub/X) come from
/// template SVG assets so they tint to the muted text color; the mail row uses an SF
/// Symbol. Hover reveals an external-link arrow and tints to the accent.
private struct ContactRow: View {
    enum Icon { case asset(String), symbol(String) }
    let icon: Icon
    let label: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 13) {
                iconView.frame(width: 18, height: 18)
                Text(label).font(.system(size: 14))
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .opacity(hover ? 0.65 : 0)
            }
            .foregroundStyle(hover ? Theme.accent : Theme.textSecondary)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }

    @ViewBuilder private var iconView: some View {
        switch icon {
        case .asset(let name):
            Image(name).renderingMode(.template).resizable().aspectRatio(contentMode: .fit)
        case .symbol(let name):
            Image(systemName: name).font(.system(size: 15))
        }
    }
}
