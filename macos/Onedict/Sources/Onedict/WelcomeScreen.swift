import SwiftUI
import UniformTypeIdentifiers

/// 欢迎页 (§3 首启): 一屏,书本图标 + 衬线「一典」+ 一句话 + 朱砂主按钮 +
/// 「什么是 MDX?」。目标:安装→首次查词 ≤60s 零文档.
struct WelcomeScreen: View {
    @EnvironmentObject var app: AppState
    @State private var whatMdx = false

    var body: some View {
        ZStack {
            Theme.bgPrimary.ignoresSafeArea()
            VStack(spacing: 0) {
                Image(systemName: "book")
                    .font(.system(size: 46, weight: .light))
                    .foregroundStyle(Theme.textSecondary)
                Text(app.tr("一典", "Onedict"))
                    .font(.system(size: 30, weight: .semibold, design: .serif))
                    .foregroundStyle(Theme.textPrimary)
                    .padding(.top, 22)
                Text(app.tr("一本安静、漂亮、飞快的词典。", "A quiet, beautiful, blazing-fast dictionary."))
                    .font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                    .padding(.top, 8)

                Button { addFolder() } label: {
                    Text(app.tr("添加词典文件夹", "Add a dictionary folder"))
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                        .padding(.horizontal, 26).padding(.vertical, 11)
                        .background(Theme.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain).padding(.top, 34)

                Button { whatMdx.toggle() } label: {
                    Text(app.tr("什么是 MDX?", "What is MDX?"))
                        .font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                        .underline(true, pattern: .dot)
                }
                .buttonStyle(.plain).padding(.top, 16)

                if whatMdx {
                    Text(app.tr("MDX/MDD 是词典爱好者社区通行的词典文件格式,牛津、朗文、韦氏等主流词典均有此格式流通。一典只读取你本地的文件,不分发任何词典内容。",
                                "MDX/MDD are the dictionary formats common in the dictionary-hobbyist community; major dictionaries like Oxford, Longman, and Merriam-Webster circulate in them. Onedict only reads your local files and distributes no dictionary content."))
                        .font(.system(size: 12.5)).foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center).lineSpacing(3)
                        .frame(maxWidth: 380).padding(.top, 14)
                }

                Button(app.tr("跳过", "Skip")) { app.dismissWelcome() }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    .padding(.top, 24)
            }
        }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        if let mdx = UTType(filenameExtension: "mdx") { panel.allowedContentTypes = [mdx] }
        if panel.runModal() == .OK {
            let paths = panel.urls.flatMap { mdxPaths(in: $0) }
            if !paths.isEmpty {
                app.importDictionaries(paths)
                app.dismissWelcome()
            }
        }
    }

    /// Expand a folder selection into the `.mdx` files it contains.
    private func mdxPaths(in url: URL) -> [String] {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if !isDir.boolValue {
            return url.pathExtension.lowercased() == "mdx" ? [url.path] : []
        }
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: url, includingPropertiesForKeys: nil)) ?? []
        return contents.filter { $0.pathExtension.lowercased() == "mdx" }.map(\.path)
    }
}
