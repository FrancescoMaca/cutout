import SwiftUI
import AppKit

/// The vault in the island: find a login and copy it. Passwords and notes are never shown here,
/// and unlocking happens in the vault window.
struct PasswordsTabView: View {
    @ObservedObject var manager: VaultManager
    let model: IslandModel
    @State private var query = ""
    @State private var confirmation: String?
    @FocusState private var searchFocused: Bool

    init(manager: VaultManager, model: IslandModel) {
        self.manager = manager
        self.model = model
    }

    private static let margin: CGFloat = 18

    private var results: [VaultItem] {
        manager.items.filter { $0.matches(query) }
    }

    var body: some View {
        Group {
            switch manager.phase {
            case .noVault:
                gate(symbol: "key.fill", title: "No password vault yet",
                     detail: "Unlock with Touch ID or a YubiKey.",
                     action: "Set Up…")
            case .locked:
                gate(symbol: "lock.fill", title: "Passwords are locked",
                     detail: "Confirm it's you to open them.",
                     action: "Unlock…")
            case .unlocked:
                unlocked
            }
        }
        .padding(.horizontal, Self.margin)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .onChange(of: searchFocused) { _, isFocused in
            model.holdOpen = isFocused
            if isFocused { manager.noteActivity() }
        }
        .onChange(of: query) { _, _ in manager.noteActivity() }
        .onAppear { manager.refresh() }
    }

    private func gate(symbol: String, title: String, detail: String, action: String) -> some View {
        VStack(spacing: 8) {
            PanelEmptyState(symbolName: symbol, title: title, detail: detail)
                .fixedSize(horizontal: false, vertical: true)
            PanelChip(title: action, isSelected: true, action: openWindow)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var unlocked: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.white.opacity(0.45))
                    TextField("Search passwords", text: $query)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                        .focused($searchFocused)
                }
                .font(.system(size: 12.5, weight: .medium))
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(.white.opacity(0.08), in: Capsule())

                toolbarButton("macwindow", "Open the Passwords window", action: openWindow)
                toolbarButton("lock.fill", "Lock the vault") { manager.lock() }
            }

            if results.isEmpty {
                PanelEmptyState(symbolName: manager.items.isEmpty ? "key" : "magnifyingglass",
                                title: manager.items.isEmpty ? "Your vault is empty" : "No matches")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(results) { item in
                            row(item)
                        }
                    }
                }
                .panelScrollClip()
            }

            if let confirmation {
                Text(confirmation)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.green)
                    .lineLimit(1)
            }
        }
    }

    private func row(_ item: VaultItem) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind == .login ? "key.fill" : "note.text")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Text(item.kind == .login ? item.username : "Secure note")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)

            if !item.username.isEmpty, item.kind == .login {
                PanelIconButton(symbolName: "person.fill", label: "Copy username") {
                    manager.copyUsername(item.id)
                    confirm("Username copied")
                }
            }
            if !item.password.isEmpty, item.kind == .login {
                PanelIconButton(symbolName: "doc.on.doc.fill", label: "Copy password") {
                    manager.copyPassword(item.id)
                    confirm("Password copied. The clipboard clears shortly.")
                }
            }
            if item.kind == .login, let url = item.websiteURL {
                PanelIconButton(symbolName: "arrow.up.right", label: "Open website") {
                    manager.noteActivity()
                    NSWorkspace.shared.open(url)
                    model.close()
                }
            }
            if item.kind == .note {
                PanelIconButton(symbolName: "macwindow", label: "Open in the Passwords window",
                                action: openWindow)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .panelCard()
    }

    private func toolbarButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(SubtleHoverButtonStyle(pressedScale: 0.92, hoverScale: 1.05, cornerRadius: 16))
        .help(label)
        .accessibilityLabel(label)
    }

    private func openWindow() {
        model.close()
        model.environment.openVault()
    }

    private func confirm(_ message: String) {
        confirmation = message
        Task {
            try? await Task.sleep(for: .seconds(2))
            if confirmation == message { confirmation = nil }
        }
    }
}
