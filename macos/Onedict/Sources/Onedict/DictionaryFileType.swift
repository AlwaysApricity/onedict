import AppKit
import UniformTypeIdentifiers

/// `.mdx` / `.mdd` 的文件类型。
///
/// 这两个扩展名必须由 App 自己声明（见 `Info.plist` 的
/// `UTExportedTypeDeclarations` + `CFBundleDocumentTypes`，`LSHandlerRank = Owner`），
/// 否则 macOS 会把 `.mdx` 解析成别的 App 抢注的类型 —— 本机实测是 Typora 的
/// `io.typora.markdown`（Typora 把 `.mdx` 也当成 Markdown 扩展名）。
///
/// 一旦继承成 Markdown，导入面板里的 Quick Look 就会挑 Markdown 预览器去渲染
/// 几 MB 的二进制词典：WPS 的预览器是网页实现，会在嵌套 flex 的
/// `computeIntrinsicLogicalWidths` 上死循环（实测 97% CPU 连续 92 秒），
/// 模态面板随即卡死，整个 App 看起来就是「闪退」。
///
/// 声明成自有类型后，Quick Look 找不到对应预览器，会直接走通用图标预览，
/// 这条卡死路径从根上断开。
enum DictionaryFileType {
    static let mdx = UTType(exportedAs: "com.onedict.mdx-dictionary")
    static let mdd = UTType(exportedAs: "com.onedict.mdd-database")

    /// 系统当前给 `.mdx` 解析出的类型标识（诊断用，例如 `io.typora.markdown`）。
    static var systemTypeIdentifier: String {
        UTType(filenameExtension: "mdx")?.identifier ?? "nil"
    }

    /// 系统当前是否已经把 `.mdx` 解析成我们声明的类型。
    ///
    /// 少数机器上（扩展名被别的 App 以更高优先级抢注、或 LaunchServices 尚未
    /// 重新扫描）仍可能解析成别人的类型。这种情况下若按类型过滤，
    /// 面板里的 `.mdx` 会全部变灰、根本选不中 —— 所以调用方要退化成
    /// 「不过滤，事后按扩展名筛」（`importDictionaries` 本来就会筛）。
    static var systemResolvesToUs: Bool {
        guard let resolved = UTType(filenameExtension: "mdx") else { return false }
        return resolved == mdx || resolved.conforms(to: mdx)
    }

    /// 给导入用的 `NSOpenPanel` 加类型过滤，只在不会误伤文件时才加。
    ///
    /// 带上 `.folder`：导入面板允许选整个文件夹（`canChooseDirectories`，
    /// 由 `importDictionaries` 展开其中的 `.mdx`），只写 `.mdx` 会把文件夹也
    /// 一并变灰、点不动。
    static func constrain(_ panel: NSOpenPanel) {
        let ours = systemResolvesToUs
        Diag.file.log("panel: mdx=\(systemTypeIdentifier) ours=\(ours)")
        if ours { panel.allowedContentTypes = [mdx, .folder] }
    }
}
