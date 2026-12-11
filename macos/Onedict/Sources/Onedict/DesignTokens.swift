import SwiftUI

/// Design tokens from README §4.1 (color) and §4.2 (typography). The palette is
/// near-achromatic; the only accent is 朱砂 (cinnabar). Colors resolve per
/// light/dark automatically via `Color(nsColor:)` dynamic providers.
enum Theme {
    // bg/primary — window底
    static let bgPrimary = dynamic(light: 0xFAFAF8, dark: 0x1C1C1E)
    // bg/panel — 左栏、搜索域、分段控件底
    static let bgPanel = dynamic(light: 0xF2F2EF, dark: 0x252528)
    // text/primary
    static let textPrimary = dynamic(light: 0x1A1A1A, dark: 0xE8E8E6)
    // text/secondary
    static let textSecondary = dynamic(light: 0x8A8A85, dark: 0x98989D)
    // accent 朱砂 — 选中圆点、★激活、链接 hover、开关、主按钮
    static let accent = dynamic(light: 0xC7442E, dark: 0xE05A43)
    // separator — 0.5pt 极细分隔线
    static let separator = dynamic(light: 0xE5E5E1, dark: 0x38383A)

    /// Left column fixed width (README §3: 280pt).
    static let leftColumnWidth: CGFloat = 280
    /// Title bar height (§4.3: 52px).
    static let titleBarHeight: CGFloat = 52

    /// Dictionary brand color for section labels (§4.1), matched by name.
    /// Mirrors `onedict_core::server::brand_color`.
    static func brandColor(_ name: String, dark: Bool) -> Color {
        let n = name.lowercased()
        func has(_ kws: [String]) -> Bool { kws.contains { n.contains($0) } }
        let hex: Int
        if has(["牛津", "oxford"]) { hex = dark ? 0x5A8AC0 : 0x3E6B9E }
        else if has(["朗文", "longman"]) { hex = dark ? 0xD67E56 : 0xB85C38 }
        else if has(["韦氏", "merriam", "webster"]) { hex = dark ? 0x6E9A7A : 0x4E7A5A }
        else if has(["维基", "wiki"]) { hex = dark ? 0xAAAAA6 : 0x8A8A85 }
        else { hex = dark ? 0x98989D : 0x8A8A85 }
        return Color(nsColor: NSColor(hex: hex))
    }

    private static func dynamic(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

/// Where the big serif headword sits in the entry header (设置 → 词头位置).
/// Only the word itself moves; the speak/favorite row keeps its layout.
enum HeadwordAlignment: Int, CaseIterable, Identifiable {
    case left, center, right

    var id: Int { rawValue }

    var alignment: Alignment {
        switch self {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    var textAlignment: TextAlignment {
        switch self {
        case .left: return .leading
        case .center: return .center
        case .right: return .trailing
        }
    }

    var label: String {
        switch self {
        case .left: return "左"
        case .center: return "中"
        case .right: return "右"
        }
    }

    var labelEn: String {
        switch self {
        case .left: return "Left"
        case .center: return "Center"
        case .right: return "Right"
        }
    }
}

/// Selected-capsule tint helpers (设置 → 词典高亮色). Kept free of AppState so
/// the color math is unit-testable.
enum CapsuleTint {
    static func color(hex: Int) -> Color { Color(nsColor: NSColor(hex: hex)) }

    /// White text disappears on pale tints; switch to near-black past this
    /// relative-luminance threshold.
    static func prefersDarkText(hex: Int) -> Bool {
        guard let c = NSColor(hex: hex).usingColorSpace(.sRGB) else { return false }
        let luminance = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        return luminance > 0.6
    }

    /// SwiftUI Color → 0xRRGGBB (UserDefaults-friendly). nil for non-RGB colors.
    static func hex(from color: Color) -> Int? {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        let r = Int((c.redComponent * 255).rounded())
        let g = Int((c.greenComponent * 255).rounded())
        let b = Int((c.blueComponent * 255).rounded())
        return (r << 16) | (g << 8) | b
    }

    // MARK: Channels (for the custom color editor)

    static func red(_ hex: Int) -> Int { (hex >> 16) & 0xFF }
    static func green(_ hex: Int) -> Int { (hex >> 8) & 0xFF }
    static func blue(_ hex: Int) -> Int { hex & 0xFF }

    static func hex(red: Int, green: Int, blue: Int) -> Int {
        (clamp(red) << 16) | (clamp(green) << 8) | clamp(blue)
    }

    /// "#RRGGBB" — always uppercase, six digits.
    static func hexString(_ hex: Int) -> String {
        String(format: "#%06X", hex & 0xFFFFFF)
    }

    /// Accepts "#C7442E", "C7442E", "#c74" (shorthand) and surrounding spaces.
    static func parse(_ text: String) -> Int? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        guard s.count == 6, let value = Int(s, radix: 16) else { return nil }
        return value
    }

    private static func clamp(_ v: Int) -> Int { min(255, max(0, v)) }
}

/// Entry column width (设置 → 正文宽度). The renderer's shell page centers
/// `#od-root` at 680px; a later rule overrides its max-width, so changing the
/// slider never has to re-render the dictionaries.
enum ReadingLayout {
    static func styling(_ html: String, contentWidth: Double) -> String {
        guard let headEnd = html.range(of: "</head>") else { return html }
        let style = "<style>#od-root{max-width:\(Int(contentWidth))px;}</style>"
        var styled = html
        styled.insert(contentsOf: style, at: headEnd.lowerBound)
        return styled
    }
}

/// Entry font size, three steps (§4.2: 14 / 15.5 / 17 px).
enum FontSize: Int, CaseIterable, Identifiable {
    case small, medium, large
    var id: Int { rawValue }
    var px: Float {
        switch self {
        case .small: return 14
        case .medium: return 15.5
        case .large: return 17
        }
    }
    var label: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .large: return "大"
        }
    }
    /// English label for the font-size segments (R31 i18n).
    var labelEn: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }
    func next() -> FontSize { FontSize(rawValue: (rawValue + 1) % 3)! }
}

extension NSColor {
    convenience init(hex: Int) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
}

extension Font {
    /// Headword display face — New York serif, Semibold 34pt (§4.2, product identity).
    static func headword(_ size: CGFloat = 34) -> Font {
        .system(size: size, weight: .semibold, design: .serif)
    }
}
