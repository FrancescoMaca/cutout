import SwiftUI
import AppKit

/// The color the vault uses where Apple's apps use blue.
enum VaultStyle {
    static let accent = Color(red: 0.96, green: 0.58, blue: 0.24)
    static let accentSoft = Color(red: 0.96, green: 0.58, blue: 0.24).opacity(0.2)
    static let card = Color.white.opacity(0.07)
    static let line = Color.white.opacity(0.09)
}

/// The vault in the island. Locked, it asks to be opened. Unlocked, it lists logins beside their
/// details, and pops out into sidebar, list and details with room to edit.
struct PasswordsTabView: View {
    @ObservedObject var manager: VaultManager
    @ObservedObject var model: IslandModel

    init(manager: VaultManager, model: IslandModel) {
        self.manager = manager
        self.model = model
    }

    var body: some View {
        Group {
            switch manager.phase {
            case .noVault:
                ScrollView(showsIndicators: false) {
                    VaultSetupView(manager: manager)
                }
            case .locked:
                VaultLockedGate(manager: manager)
            case .unlocked:
                VaultBrowserPane(manager: manager, model: model)
            }
        }
        .environment(\.colorScheme, .dark)
        .tint(VaultStyle.accent)
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .onChange(of: manager.phase, initial: true) { _, phase in
            switch phase {
            case .noVault: model.setVaultPoppedOut(true)
            case .locked: model.setVaultPoppedOut(false)
            case .unlocked: break
            }
        }
        .simultaneousGesture(TapGesture().onEnded { manager.noteActivity() })
        .onAppear { manager.refresh() }
    }
}

/// Shown while the vault is locked: one button for each way in.
private struct VaultLockedGate: View {
    @ObservedObject var manager: VaultManager
    @State private var errorText: String?
    @State private var armsRestore = false

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: "lock.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.4))
            Text("Passwords are locked")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
            Text(detail)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
                .multilineTextAlignment(.center)

            if let problem = manager.fileProblem { VaultMessage(text: problem) }
            if let errorText { VaultMessage(text: errorText) }
            if manager.fileProblem != nil || errorText != nil, manager.hasPreviousCopy {
                Button(armsRestore ? "Tap again to restore" : "Restore Previous Copy") {
                    if armsRestore {
                        armsRestore = false
                        run { try manager.restorePreviousCopy() }
                    } else {
                        armsRestore = true
                    }
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
            }

            VaultKeyPrompt(manager: manager)
                .frame(maxWidth: 320)

            if !manager.isBusy {
                HStack(spacing: 8) {
                    if manager.hasDeviceUnlock {
                        unlockButton("Unlock with Touch ID", symbol: "touchid", prominent: true) {
                            unlock(.device)
                        }
                    }
                    if manager.hasKeyUnlock {
                        unlockButton("Unlock with YubiKey", symbol: "key.horizontal.fill",
                                     prominent: !manager.hasDeviceUnlock) {
                            unlock(.securityKey)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var detail: String {
        switch (manager.hasDeviceUnlock, manager.hasKeyUnlock) {
        case (true, true): return "Use Touch ID, or touch your YubiKey."
        case (false, true): return "Plug in your YubiKey, then touch it."
        default: return "Confirm it's you to open your passwords."
        }
    }

    private func unlockButton(_ title: String, symbol: String, prominent: Bool,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(prominent ? VaultStyle.accent : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(IslandControlButtonStyle(hoverScale: 1.04, hoverBackgroundOpacity: 0.04))
    }

    private func run(_ action: () throws -> Void) {
        errorText = nil
        do {
            try action()
        } catch {
            errorText = vaultErrorMessage(error)
        }
    }

    private func unlock(_ method: VaultManager.UnlockMethod) {
        guard !manager.isBusy else { return }
        errorText = nil
        Task {
            do {
                try await manager.unlock(with: method)
            } catch {
                errorText = vaultErrorMessage(error)
            }
        }
    }
}

