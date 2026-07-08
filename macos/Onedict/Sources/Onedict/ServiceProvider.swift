import AppKit

/// R2 · 系统服务「用一典查询」. Any app's selected text → right-click → Services →
/// 用一典查询 hands the string here, and we open the main window on it. Registered
/// via `NSApp.servicesProvider`; the menu entry is declared in Info.plist
/// (`NSServices`, `NSMessage = lookupSelection`).
final class ServiceProvider: NSObject {
    @objc func lookupSelection(_ pboard: NSPasteboard,
                               userData: String?,
                               error: AutoreleasingUnsafeMutablePointer<NSString?>?) {
        guard let raw = pboard.string(forType: .string) else { return }
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { return }
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            NotificationCenter.default.post(name: .onedictOpenWord, object: word)
        }
    }
}
