import AppKit
import ApplicationServices
import Carbon.HIToolbox

/// Global 划词 (F5, the product moat). Registers the ⌥D system hotkey, reads the
/// frontmost app's selected text (Accessibility first, simulated ⌘C fallback with
/// clipboard save/restore), and reports the source app for favorites.
@MainActor
final class SelectionService {
    var onSelection: ((_ text: String, _ sourceApp: String, _ at: NSPoint) -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    // MARK: Accessibility permission

    /// True if this process is trusted for Accessibility. Pass `prompt: true` to
    /// surface the system grant dialog.
    @discardableResult
    func hasAccessibility(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    // MARK: Global hotkey (⌥D)

    /// (Re)register the 划词 hotkey. keyCode/modifiers are Carbon virtual key +
    /// modifier masks (default ⌥D). Callable repeatedly — the event handler is
    /// installed once, the hotkey re-registered on change so users can rebind it
    /// away from a conflicting app (e.g. a screenshot tool).
    func registerHotKey(keyCode: UInt32 = UInt32(kVK_ANSI_D), modifiers: UInt32 = UInt32(optionKey)) {
        if handlerRef == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                     eventKind: OSType(kEventHotKeyPressed))
            let this = Unmanaged.passUnretained(self).toOpaque()
            InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
                guard let userData else { return noErr }
                let service = Unmanaged<SelectionService>.fromOpaque(userData).takeUnretainedValue()
                Diag.swipe.log("hotkey fired")
                // The Carbon handler runs on the main run loop; hop onto the main
                // actor explicitly (assumeIsolated needs macOS 14, we target 13).
                Task { @MainActor in service.trigger() }
                return noErr
            }, 1, &spec, this, &handlerRef)
        }
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef); self.hotKeyRef = nil }
        let id = EventHotKeyID(signature: fourCharCode("ONED"), id: 1)
        let regStatus = RegisterEventHotKey(keyCode, modifiers, id,
                                            GetApplicationEventTarget(), 0, &hotKeyRef)
        Diag.swipe.log("registerHotKey code=\(keyCode) mods=\(modifiers) register=\(regStatus) ref=\(self.hotKeyRef != nil)")
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
        hotKeyRef = nil; handlerRef = nil
    }

    private func trigger() {
        // Reading selection / posting ⌘C / global monitors all need Accessibility;
        // prompt on first use, then bail until granted.
        let trusted = hasAccessibility(prompt: true)
        Diag.swipe.log("trigger accessibility=\(trusted)")
        guard trusted else { return }
        let sourceApp = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""
        let point = NSEvent.mouseLocation
        readSelection { [weak self] text in
            // Never persist the user's selected text or query words to disk
            // (privacy). Log only a redacted length.
            Diag.swipe.log("selection len=\(text?.count ?? -1)")
            guard let text, !text.isEmpty else { return }
            // First word/line only for the HUD headword.
            let word = text.split(whereSeparator: { $0.isNewline })
                .first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? text
            self?.onSelection?(word, sourceApp, point)
        }
    }

    // MARK: Read selection

    private func readSelection(_ completion: @escaping (String?) -> Void) {
        if let ax = axSelectedText(),
           !ax.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            completion(ax.trimmingCharacters(in: .whitespacesAndNewlines))
            return
        }
        copyViaClipboard(completion)
    }

    /// AXUIElementCopyAttributeValue(kAXSelectedTextAttribute) on the focused
    /// element — zero side effects, works in most native apps and browsers.
    private func axSelectedText() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: AnyObject?
        guard AXUIElementCopyAttributeValue(
            system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
            let element = focused else { return nil }
        var value: AnyObject?
        // swiftlint:disable:next force_cast
        let elem = element as! AXUIElement
        guard AXUIElementCopyAttributeValue(
            elem, kAXSelectedTextAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    /// Simulate ⌘C, read the pasteboard, then restore the FULL previous contents
    /// so the user's clipboard is untouched — including images, files and RTF,
    /// not just plain text (changeCount-guarded).
    private func copyViaClipboard(_ completion: @escaping (String?) -> Void) {
        let pb = NSPasteboard.general
        let saved = Self.snapshot(pb)
        let oldChange = pb.changeCount
        sendCommandC()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            let text = (pb.changeCount != oldChange) ? pb.string(forType: .string) : nil
            pb.clearContents()
            if !saved.isEmpty { pb.writeObjects(saved) }
            completion(text?.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// Deep-copy every pasteboard item and all its representations.
    private static func snapshot(_ pb: NSPasteboard) -> [NSPasteboardItem] {
        (pb.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
    }

    private func sendCommandC() {
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: true)
        down?.flags = .maskCommand
        let up = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_C), keyDown: false)
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}

private func fourCharCode(_ s: String) -> FourCharCode {
    var result: FourCharCode = 0
    for ch in s.utf16.prefix(4) { result = (result << 8) + FourCharCode(ch) }
    return result
}
