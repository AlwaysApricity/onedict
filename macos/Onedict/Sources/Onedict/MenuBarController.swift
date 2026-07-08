import AppKit
import SwiftUI

/// R2 · 菜单栏迷你搜索. An always-available `NSStatusItem`; clicking it drops a
/// small search popover, and Enter opens the main window on that word (reusing
/// the same `.onedictOpenWord` path as the HUD and the system Service). Gated by
/// the 「菜单栏常驻图标」 setting.
@MainActor
final class MenuBarController {
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()

    init() {
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = NSHostingController(
            rootView: MiniSearchView { [weak self] word in
                self?.popover.performClose(nil)
                NSApp.activate(ignoringOtherApps: true)
                NotificationCenter.default.post(name: .onedictOpenWord, object: word)
            })
    }

    /// Create or tear down the status item to match the user's setting.
    func setVisible(_ visible: Bool) {
        if visible {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = Self.brandIcon()
            item.button?.action = #selector(toggle)
            item.button?.target = self
            item.button?.toolTip = Loc.tr("一典 · 迷你查词", "Onedict · Mini lookup")
            statusItem = item
        } else {
            if let item = statusItem { NSStatusBar.system.removeStatusItem(item) }
            statusItem = nil
        }
    }

    @objc private func toggle() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    /// 「典」 rendered as a template image so the menu bar tints it for light/dark.
    private static func brandIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size)
        img.lockFocus()
        let s = "典" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 15, weight: .medium),
            .foregroundColor: NSColor.black,
        ]
        let sz = s.size(withAttributes: attrs)
        s.draw(at: NSPoint(x: (size.width - sz.width) / 2, y: (size.height - sz.height) / 2),
               withAttributes: attrs)
        img.unlockFocus()
        img.isTemplate = true
        return img
    }
}

/// The popover body: one search field that auto-focuses and submits on Enter.
private struct MiniSearchView: View {
    let onSubmit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13)).foregroundStyle(.secondary)
            TextField(Loc.tr("查一个词…", "Search a word…"), text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .focused($focused)
                .onSubmit(submit)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(width: 260)
        .onAppear { focused = true }
    }

    private func submit() {
        let w = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        if !w.isEmpty { onSubmit(w) }
    }
}
