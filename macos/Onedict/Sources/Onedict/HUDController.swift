import AppKit
import SwiftUI

/// One hit dictionary's compact brief for the HUD.
struct HUDEntry: Identifiable {
    let id: Int64
    let name: String
    let color: Color
    let brief: String
}

/// A 划词 lookup result rendered in the HUD.
struct HUDResult {
    let word: String
    let sourceApp: String
    let entries: [HUDEntry]
}

/// Hosts the 划词 HUD in a nonactivating `.hudWindow` NSPanel (§4.5):毛玻璃,
/// 12pt radius, positioned by the selection/mouse, dismissed on Esc / outside
/// click / ⌘↩ (expand to main window). Never steals focus.
@MainActor
final class HUDController {
    /// Called with the headword + the dictionary being viewed when the user expands
    /// (⌘↩) into the main window (so it opens at that dictionary's section).
    var onExpand: ((String, Int64?) -> Void)?

    private var panel: NSPanel?
    private var hosting: NSHostingView<HUDView>?
    private var keyMonitor: Any?
    private var clickMonitor: Any?
    private var appSwitchObserverActive = false
    private var sourceBundleId: String?
    private var currentWord: String?
    private var currentDictId: Int64? // the dictionary the HUD is currently showing

    func show(_ result: HUDResult, at point: NSPoint) {
        hide()
        currentWord = result.word
        // Remember the app the HUD was shown over, so we can hide/restore the panel
        // as the user switches away from and back to it (see installMonitors).
        sourceBundleId = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        // R3 render inputs: honor the user's appearance / font-size / invert prefs.
        let d = UserDefaults.standard
        // Resolve dark from the app's OWN appearance override (which can differ from
        // the system, e.g. user forces 一典 dark while macOS is light) — otherwise the
        // HUD follows the system and ignores the in-app 深色/反色 choice.
        let sysDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let dark = (AppearanceMode(rawValue: d.integer(forKey: "appearance")) ?? .system)
            .resolvedIsDark(systemIsDark: sysDark)
        let fs: FontSize = d.object(forKey: "fontSize") != nil
            ? (FontSize(rawValue: d.integer(forKey: "fontSize")) ?? .medium) : .medium
        let smartInvert = (d.object(forKey: "smartInvert") as? Bool) ?? true
        // Cap the body to the on-screen space (minus chrome + margins) so the popup
        // is always fully visible no matter where the selection sits; scroll past that.
        let screen0 = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        let maxBody = max(180, min(460, (screen0?.visibleFrame.height ?? 800) - 170))
        let view = HUDView(
            result: result,
            onSpeak: { Pronunciation.shared.speak($0) },
            onExpand: { [weak self] in self?.expand() },
            onClose: { [weak self] in self?.hide() },
            dark: dark,
            fontPx: fs.px,
            smartInvert: smartInvert,
            maxBody: maxBody,
            onResize: { [weak self] in DispatchQueue.main.async { self?.resizeToFit() } },
            onDictChange: { [weak self] id in self?.currentDictId = id }
        )
        let hosting = NSHostingView(rootView: view)
        self.hosting = hosting
        hosting.frame = NSRect(x: 0, y: 0, width: 360, height: 0)
        hosting.layoutSubtreeIfNeeded()
        let height = max(hosting.fittingSize.height, 96)
        hosting.setFrameSize(NSSize(width: 360, height: height))

        let effect = NSVisualEffectView(frame: hosting.frame)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 12
        effect.layer?.masksToBounds = true
        // §4.5: 1px 描边 separator.
        effect.layer?.borderWidth = 1
        effect.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.6).cgColor
        effect.autoresizingMask = [.width, .height]
        hosting.autoresizingMask = [.width, .height]
        effect.addSubview(hosting)

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: hosting.frame.size),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovable = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = effect
        // Cohesive appearance: the HUD follows its CONTENT mode (inverted-dark vs
        // native-light), not the raw system appearance — otherwise a light content
        // card clashes with dark system chrome + frosted material (the reported
        // dark-frame / white-body mismatch), or vice-versa.
        let hudAppearance = NSAppearance(named: (dark && smartInvert) ? .darkAqua : .aqua)
        panel.appearance = hudAppearance
        effect.appearance = hudAppearance
        let origin = hudOrigin(near: point, size: hosting.frame.size)
        panel.setFrameTopLeftPoint(origin)
        Diag.hud.log("show entries=\(result.entries.count) size=\(Int(hosting.frame.width))x\(Int(hosting.frame.height)) topLeft=\(Int(origin.x)),\(Int(origin.y))")
        // §4.5 HUD 出现动效 (180ms 淡入) — skipped under Reduce Motion (§4.4).
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        } else {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                panel.animator().alphaValue = 1
            }
        }
        self.panel = panel
        installMonitors()
    }

    func hide() {
        removeMonitors()
        panel?.orderOut(nil)
        panel = nil
        hosting = nil
        currentWord = nil
    }

    /// R3: after the HUD web view reports its content height, re-fit the panel to
    /// the SwiftUI content — anchored at its top-left so it grows/shrinks downward
    /// (also runs when the user switches dictionaries and the entry height changes).
    private func resizeToFit() {
        guard let panel, let hosting else { return }
        hosting.layoutSubtreeIfNeeded()
        let h = max(hosting.fittingSize.height, 96)
        guard abs(h - panel.frame.height) > 1 else { return }
        // Keep the top-left anchor, but re-clamp within the screen so a taller entry
        // (or a taller dictionary after switching) never grows off the bottom edge.
        let anchor = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        let screen = NSScreen.screens.first { $0.frame.contains(anchor) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? panel.frame
        let topY = max(visible.minY + h + 8, min(anchor.y, visible.maxY - 8))
        panel.setContentSize(NSSize(width: 360, height: h))
        panel.setFrameTopLeftPoint(NSPoint(x: panel.frame.minX, y: topY))
    }

    private func expand() {
        let word = currentWord
        let dict = currentDictId // capture before hide() clears state
        hide()
        if let word { onExpand?(word, dict) }
    }

    /// Position the panel just below/right of the cursor, clamped to the screen.
    private func hudOrigin(near point: NSPoint, size: NSSize) -> NSPoint {
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? .zero
        var x = point.x - 30
        var topY = point.y - 18 // top-left below the cursor
        x = max(visible.minX + 8, min(x, visible.maxX - size.width - 8))
        topY = max(visible.minY + size.height + 8, min(topY, visible.maxY - 8))
        return NSPoint(x: x, y: topY)
    }

    // Global monitors: the HUD never becomes key, so we observe Esc / ⌘↩ and
    // outside clicks at the system level (requires Accessibility, already needed).
    private func installMonitors() {
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self else { return }
            if e.keyCode == 53 { self.hide() }                          // Esc
            else if e.keyCode == 36, e.modifierFlags.contains(.command) { // ⌘↩
                self.expand()
            }
        }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            self?.hide()
        }
        // Cmd+Tab / app switch: don't leave the HUD floating over another app. Hide it
        // when the user leaves the lookup app, restore it when they switch back. Use a
        // synchronous selector observer so the hide is immediate — an async/queued
        // handler leaves the popup flickering over the new app for a frame. A click
        // outside still dismisses it for good via clickMonitor.
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appDidActivate(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        appSwitchObserverActive = true
    }

    /// Hide the HUD when the user leaves the app it was shown over, restore it when
    /// they return (state kept until an explicit dismiss).
    @objc private func appDidActivate(_ note: Notification) {
        guard let panel else { return }
        let bid = (note.userInfo?[NSWorkspace.applicationUserInfoKey]
            as? NSRunningApplication)?.bundleIdentifier
        if bid == sourceBundleId { panel.orderFrontRegardless() } else { panel.orderOut(nil) }
    }

    private func removeMonitors() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
        if appSwitchObserverActive {
            NSWorkspace.shared.notificationCenter.removeObserver(
                self, name: NSWorkspace.didActivateApplicationNotification, object: nil)
            appSwitchObserverActive = false
        }
        keyMonitor = nil; clickMonitor = nil
    }

    /// Strip a dictionary entry's HTML to a short plain-text brief for the HUD.
    nonisolated static func plainBrief(from html: String, limit: Int = 240) -> String {
        // Drop <style>/<script> blocks whole — tag AND content — before stripping
        // tags. Otherwise the dictionary's CSS/JS (including the same-basename
        // stylesheet we inject) leaks into the preview as literal text.
        var s = html.replacingOccurrences(
            of: "<(style|script)\\b[^>]*>[\\s\\S]*?</\\1>", with: " ",
            options: [.regularExpression, .caseInsensitive])
        s = s.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        let entities = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&#39;": "'", "&quot;": "\""]
        for (k, v) in entities { s = s.replacingOccurrences(of: k, with: v) }
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s.count > limit ? String(s.prefix(limit)) + "…" : s
    }
}
