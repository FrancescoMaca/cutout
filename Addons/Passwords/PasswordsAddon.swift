//
//  PasswordsAddon.swift
//  Cutout
//
//  The password manager add-on: the Passwords page of the island, which opens out into a fuller layout,
//  its settings, and its lines in the menu bar menu. Without it Cutout has none of this.
//

import AppKit
import SwiftUI
import Combine

/// The add-on's settings, kept under the keys they always had so that an upgrade keeps the choices made.
@MainActor
final class PasswordsSettings: ObservableObject {
    @Published private(set) var vaultAutoLockMinutes = 5
    @Published private(set) var vaultLockOnKeyRemoval = true
    @Published private(set) var vaultClipboardSeconds = 30

    private var observer: AnyCancellable?

    init() {
        reload()
        observer = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload() }
    }

    private func reload() {
        let defaults = UserDefaults.standard
        let minutes = defaults.object(forKey: "vaultAutoLockMinutes") as? Int ?? 5
        if minutes != vaultAutoLockMinutes { vaultAutoLockMinutes = minutes }
        let removal = defaults.object(forKey: "vaultLockOnKeyRemoval") as? Bool ?? true
        if removal != vaultLockOnKeyRemoval { vaultLockOnKeyRemoval = removal }
        let seconds = defaults.object(forKey: "vaultClipboardSeconds") as? Int ?? 30
        if seconds != vaultClipboardSeconds { vaultClipboardSeconds = seconds }
    }
}

/// The page's size, which it widens into sidebar, list and details and folds back again.
@MainActor
final class VaultPageState: ObservableObject {
    static let poppedOutSize = CGSize(width: 720, height: 346)

    let host: CutoutAddonHost
    @Published private(set) var poppedOut = false

    init(host: CutoutAddonHost) { self.host = host }

    func setPoppedOut(_ value: Bool) {
        guard value != poppedOut else { return }
        poppedOut = value
        if value {
            // It would be a poor moment for the island to close while the page is in the middle of something.
            host.holdIslandOpen()
            host.setIslandPageSize(width: Self.poppedOutSize.width, height: Self.poppedOutSize.height)
        } else {
            host.resetIslandPageSize()
        }
    }

    /// The island closed or went to another page, which already took the size back.
    func islandResetSize() { poppedOut = false }
}

@objc(CutoutPasswordsAddon)
final class PasswordsAddon: NSObject, CutoutAddon {
    private var host: CutoutAddonHost?
    private var settings: PasswordsSettings?
    private var manager: VaultManager?
    private var page: VaultPageState?
    private var lastError = ""

    func start(host: CutoutAddonHost) {
        self.host = host
        let settings = PasswordsSettings()
        self.settings = settings
        manager = VaultManager(settings: settings)
        page = VaultPageState(host: host)
    }

    func stop() {
        // Locking also takes a copied password off the clipboard.
        manager?.lock()
        manager = nil
    }

    func islandPageDidReset() { page?.islandResetSize() }

    func removalPrompt() -> String? {
        guard manager?.vaultExists == true else { return nil }
        return "There are saved credentials that you won't be able to access without this add-on. Would you like to delete the vault file as well? Deleting moves it to the Trash and removes its key from the Keychain."
    }

    func eraseData() {
        try? manager?.eraseVault()
    }

    func perform(action: String) {
        guard let manager else { return }
        lastError = ""
        switch action {
        case "open", "menu.open":
            manager.refresh()
            manager.noteActivity()
            host?.openIslandPage()
            host?.holdIslandOpen()
            page?.setPoppedOut(manager.phase == .noVault)
        case "menu.lock", "lock": manager.lock()
        case "export":
            guard let url = VaultPanels.chooseBackupDestination() else { return }
            do { try manager.exportBackup(to: url) } catch { lastError = error.localizedDescription }
        case "erase":
            do { try manager.eraseVault() } catch { lastError = error.localizedDescription }
        default: break
        }
    }

    func settingsState() -> [String: Any] {
        guard let manager else { return [:] }
        manager.refresh()
        let phase: String
        let status: String
        let detail: String
        switch manager.phase {
        case .noVault:
            phase = "noVault"; status = "Not Set Up"; detail = "Unlocks with Touch ID, a YubiKey or both."
        case .locked:
            phase = "locked"; status = "Locked"; detail = manager.fileProblem ?? "Encrypted on this Mac."
        case .unlocked:
            phase = "unlocked"; status = "Unlocked"
            detail = "\(manager.items.count) \(manager.items.count == 1 ? "item" : "items")"
        }
        return [
            "vault.phase": phase, "vault.status": status, "vault.statusDetail": detail,
            "vault.symbol": manager.phase == .unlocked ? "lock.open.fill" : "lock.fill",
            "vault.error": lastError,
            "menu.lock.hidden": manager.phase != .unlocked
        ]
    }

    func settingsPage() -> [[String: Any]] {
        let hasVault: [[String: Any]] = [["key": "vault.phase", "notEquals": "noVault"]]

        return [
            [
                "title": "Vault",
                "items": [
                    ["type": "info", "title": "{vault.status}", "detail": "{vault.statusDetail}", "symbol": "lock.fill",
                     "buttons": [
                        ["label": "Lock Now", "action": "lock", "visibleWhen": [["key": "vault.phase", "equals": "unlocked"]]],
                        ["label": "Set Up…", "action": "open", "visibleWhen": [["key": "vault.phase", "equals": "noVault"]]],
                        ["label": "Open in Island", "action": "open", "visibleWhen": hasVault]
                     ]],
                    ["type": "button", "title": "Encrypted Backup",
                     "detail": "Opens with Touch ID on this Mac or your YubiKey.",
                     "label": "Export…", "action": "export", "visibleWhen": hasVault],
                    ["type": "button", "title": "Erase Vault",
                     "detail": "Moves the vault to the Trash. There's no recovery without a backup.",
                     "label": "Erase…", "confirmLabel": "Erase Now", "destructive": true, "action": "erase",
                     "visibleWhen": hasVault],
                    ["type": "notice", "text": "{vault.error}", "isError": true,
                     "visibleWhen": [["key": "vault.error", "notEquals": ""]]]
                ],
                "footer": [["about": "About Password Security", "points": Self.securityPoints]]
            ],
            [
                "title": "Locking",
                "items": [
                    ["type": "choice", "style": "menu", "valueType": "int", "key": "vaultAutoLockMinutes",
                     "title": "Lock When Unused", "default": "5",
                     "options": [["value": "1", "title": "After 1 Minute"], ["value": "5", "title": "After 5 Minutes"],
                                 ["value": "15", "title": "After 15 Minutes"]]],
                    ["type": "toggle", "key": "vaultLockOnKeyRemoval", "title": "Lock When YubiKey Is Removed",
                     "default": true]
                ],
                "footer": ["The vault also locks when the Mac sleeps, the screen locks or the screen saver starts."]
            ],
            [
                "title": "Using Passwords",
                "items": [
                    ["type": "choice", "style": "menu", "valueType": "int", "key": "vaultClipboardSeconds",
                     "title": "Clear Copied Passwords After", "default": "30",
                     "options": [["value": "15", "title": "15 Seconds"], ["value": "30", "title": "30 Seconds"],
                                 ["value": "60", "title": "60 Seconds"]]]
                ],
                "footer": ["Change how it unlocks from Ways to Unlock, in the popped-out Passwords page."]
            ]
        ]
    }

    private static let securityPoints = [
        "The vault is encrypted with AES-256, including names, usernames and website addresses. Opening it needs Touch ID or your Mac password on this Mac, or a touch on your YubiKey.",
        "Touch ID releases a random key kept in this Mac's Keychain. It never leaves this Mac and is not synced. A YubiKey works on any Mac, and is the only way to open a backup somewhere else.",
        "Losing every way in loses the vault. There's no recovery.",
        "While it's unlocked, the contents are in this app's memory. Malware running on your Mac, or an app allowed to record the screen or use Accessibility, may be able to read them.",
        "Copied passwords are kept out of Cutout's clipboard history, but any app can read the clipboard until it clears.",
        "Cutout's vault hasn't been independently audited. For your most critical accounts, an audited password manager is the safer choice."
    ]

    func contributions() -> [[String: Any]] {
        [
            // The page keeps the name it always had, so menus saved before this was an add-on still list it.
            ["slot": AddonContribution.tab, "id": "tab", "tabID": "passwords", "title": "Passwords",
             "symbol": "key.fill", "width": 560.0, "height": 316.0],
            ["slot": AddonContribution.menuItem, "id": "open", "title": "Passwords…"],
            ["slot": AddonContribution.menuItem, "id": "lock", "title": "Lock Password Vault"]
        ]
    }

    func view(for id: String) -> Any? {
        guard id == "tab", let manager, let page else { return nil }
        return AnyView(PasswordsTabView(manager: manager, page: page))
    }
}
