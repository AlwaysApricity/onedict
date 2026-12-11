import SwiftUI

/// Segmented control (设置 外观 / 字号) — panel background, selected item gets a
/// raised bg + soft shadow (§4.3).
struct SegmentedControl<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { opt in
                let on = opt.0 == selection
                Button {
                    selection = opt.0
                } label: {
                    Text(opt.1)
                        .font(.system(size: 13, weight: on ? .medium : .regular))
                        .foregroundStyle(Theme.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(on ? Theme.bgPrimary : Color.clear)
                                .shadow(color: on ? .black.opacity(0.10) : .clear, radius: 2, y: 1)
                        )
                        // Whole cell tappable — a clear background otherwise leaves
                        // only the text glyphs hit-testable (unselected 小/大 dead zones).
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Theme.bgPanel)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// The 36×21 cinnabar toggle with a 17px knob (§4.3).
struct OnedictToggle: View {
    @Binding var isOn: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Button {
            if reduceMotion { isOn.toggle() }
            else { withAnimation(.easeInOut(duration: 0.18)) { isOn.toggle() } }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? Theme.accent : Theme.textSecondary.opacity(0.35))
                    .frame(width: 36, height: 21)
                Circle()
                    .fill(.white)
                    .frame(width: 17, height: 17)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 1)
                    .padding(2)
            }
        }
        .buttonStyle(.plain)
    }
}

/// Keyboard-cap display, e.g. ⌥ D (设置 划词快捷键).
struct Kbd: View {
    let keys: String
    var body: some View {
        Text(keys)
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(Theme.textSecondary)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(Theme.separator, lineWidth: 1))
    }
}

/// In-window screen header: ‹返回/‹上级 + title + optional trailing (§3 整页替换).
struct ScreenHeader: View {
    let back: String
    let title: String
    var subtitle: String? = nil
    var trailing: AnyView? = nil
    let onBack: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            BackButton(title: backTitle, action: onBack)
            Text(title).font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.textPrimary)
            if let subtitle {
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            Spacer(minLength: 8)
            if let trailing { trailing }
        }
    }

    /// Tolerates the old "‹ 返回" strings while showing just the label.
    private var backTitle: String {
        var t = back
        if t.hasPrefix("‹") {
            t.removeFirst()
            t = t.trimmingCharacters(in: .whitespaces)
        }
        return t
    }
}

/// Soft pill back control: chevron + label, hover fill, reads as a button
/// instead of the old bare "‹ 返回" text.
struct BackButton: View {
    let title: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 10, weight: .semibold))
                Text(title).font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(hover ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hover ? Theme.bgPanel : Theme.bgPanel.opacity(0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Theme.separator.opacity(hover ? 1 : 0.7), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(Text(title))
        .help(title)
    }
}

/// Small 28×28 title-bar icon button with panel hover (§4.3).
struct TitleIconButton: View {
    let symbol: String
    let help: String
    var active = false
    var enabled = true
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14))
                .foregroundStyle(Theme.textSecondary.opacity(enabled ? 1 : 0.28))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill((active || hover) && enabled ? Theme.bgPanel : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(help)
        .accessibilityLabel(Text(help))
        .onHover { hover = enabled && $0 }
    }
}

/// Cinnabar section label (11px, .08em tracking) used across screens.
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11)).kerning(0.08 * 11)
            .foregroundStyle(Theme.textSecondary)
    }
}
