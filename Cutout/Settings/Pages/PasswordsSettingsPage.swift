import SwiftUI

struct PasswordsSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var vault: VaultManager
    let openVault: () -> Void
    @State private var errorText: String?
    @State private var armsErase = false

    init(settings: SettingsManager, vault: VaultManager, openVault: @escaping () -> Void) {
        self.settings = settings
        self.vault = vault
        self.openVault = openVault
    }

    var body: some View {
        SettingsPage(SettingsCategory.passwords.title) {
            SettingsSection("Vault") {
                SettingsRow(status, detail: statusDetail, symbol: statusSymbol) {
                    HStack(spacing: 8) {
                        if vault.phase == .unlocked {
                            Button("Lock Now") { vault.lock() }
                        }
                        Button(vault.phase == .noVault ? "Set Up…" : "Open in Island", action: openVault)
                    }
                }
                if vault.phase != .noVault {
                    SettingsRow("Encrypted Backup", detail: "Opens with Touch ID on this Mac or your YubiKey.") {
                        Button("Export…", action: export)
                    }
                }
                if vault.phase != .noVault {
                    SettingsRow("Erase Vault", detail: armsErase
                                ? "The encrypted files move to the Trash. Click again to confirm."
                                : "Moves the vault to the Trash. There's no recovery without a backup.") {
                        Button(armsErase ? "Erase Now" : "Erase…", role: .destructive, action: erase)
                    }
                }
                if let errorText {
                    SettingsNoticeRow(message: errorText, isError: true)
                }
            } footer: {
                SettingsAboutLink("About Password Security", points: Self.securityPoints)
            }

            SettingsSection("Locking") {
                SettingsPicker(.vaultAutoLock, selection: $settings.vaultAutoLockMinutes) {
                    Text("After 1 Minute").tag(1)
                    Text("After 5 Minutes").tag(5)
                    Text("After 15 Minutes").tag(15)
                }
                SettingsToggle(.vaultKeyRemoval, isOn: $settings.vaultLockOnKeyRemoval)
            } footer: {
                SettingsFooter("The vault also locks when the Mac sleeps, the screen locks or the screen saver starts.")
            }

            SettingsSection("Using Passwords") {
                SettingsPicker(.vaultClipboard, selection: $settings.vaultClipboardSeconds) {
                    Text("15 Seconds").tag(15)
                    Text("30 Seconds").tag(30)
                    Text("60 Seconds").tag(60)
                }
                SettingsToggle(.passwordsInIsland, symbol: IslandTab.passwords.symbolName,
                               isOn: $settings.enablePasswords)
            } footer: {
                SettingsFooter("Change how it unlocks from Ways to Unlock, in the popped-out Passwords page.")
            }
        }
        .onAppear { vault.refresh() }
    }

    private var status: String {
        switch vault.phase {
        case .noVault: return "Not Set Up"
        case .locked: return "Locked"
        case .unlocked: return "Unlocked"
        }
    }

    private var statusDetail: String {
        switch vault.phase {
        case .noVault: return "Unlocks with Touch ID, a YubiKey or both."
        case .locked: return vault.fileProblem ?? "Encrypted on this Mac."
        case .unlocked: return "\(vault.items.count) \(vault.items.count == 1 ? "item" : "items")"
        }
    }

    private var statusSymbol: String {
        vault.phase == .unlocked ? "lock.open.fill" : "lock.fill"
    }

    private func erase() {
        errorText = nil
        guard armsErase else {
            armsErase = true
            Task {
                try? await Task.sleep(for: .seconds(4))
                armsErase = false
            }
            return
        }
        armsErase = false
        do {
            try vault.eraseVault()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func export() {
        errorText = nil
        guard let url = VaultPanels.chooseBackupDestination() else { return }
        do {
            try vault.exportBackup(to: url)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private static let securityPoints = [
        "The vault is encrypted with AES-256, including names, usernames and website addresses. Opening it needs Touch ID or your Mac password on this Mac, or a touch on your YubiKey.",
        "Touch ID releases a random key kept in this Mac's Keychain. It never leaves this Mac and is not synced. A YubiKey works on any Mac, and is the only way to open a backup somewhere else.",
        "Losing every way in loses the vault. There's no recovery.",
        "While it's unlocked, the contents are in this app's memory. Malware running on your Mac, or an app allowed to record the screen or use Accessibility, may be able to read them.",
        "Copied passwords are kept out of Cutout's clipboard history, but any app can read the clipboard until it clears.",
        "Cutout's vault hasn't been independently audited. For your most critical accounts, an audited password manager is the safer choice."
    ]
}
