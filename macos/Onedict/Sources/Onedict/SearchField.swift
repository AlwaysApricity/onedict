import SwiftUI

/// Title-bar fused search field (§4.3): panel background, magnifier, clear
/// button, 30pt tall, 8pt corner radius. Handles ↑↓ selection, ↩ commit and Esc.
struct SearchField: View {
    @EnvironmentObject var app: AppState
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)

            TextField(app.tr("输入一个词试试(支持 * ? 通配)", "Type a word (supports * ? wildcards)"), text: $app.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(Theme.textPrimary)
                .focused($focused)
                .onChange(of: app.query) { _ in app.onQueryChanged() }
                .onSubmit { app.commit() }

            if !app.query.isEmpty {
                Button {
                    app.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Theme.bgPanel)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .background { keyHandlers }
        .onAppear { focused = true }
    }

    /// Zero-sized buttons that register keyboard shortcuts for the search field.
    private var keyHandlers: some View {
        ZStack {
            Button("") { app.moveSelection(-1) }
                .keyboardShortcut(.upArrow, modifiers: [])
            Button("") { app.moveSelection(1) }
                .keyboardShortcut(.downArrow, modifiers: [])
            Button("") { app.clearSearch() }
                .keyboardShortcut(.cancelAction) // Esc
            Button("") { focused = true }
                .keyboardShortcut("l", modifiers: .command) // ⌘L focus查词框(浏览器地址栏习惯)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
    }
}
