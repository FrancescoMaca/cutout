import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Picks the right screen for the vault's state. Each screen is thrown away when the state
/// changes, so locking also discards anything half-typed or on show.
struct VaultRootView: View {
    @ObservedObject var manager: VaultManager
    let settings: SettingsManager

    var body: some View {
        Group {
            switch manager.phase {
            case .noVault: VaultSetupView(manager: manager)
            case .locked: VaultUnlockView(manager: manager)
            case .unlocked: VaultBrowserView(manager: manager)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// An error worth showing. Cancelling isn't one.
func vaultErrorMessage(_ error: Error) -> String? {
    if error as? SecurityKeyError == .cancelled || error as? VaultError == .cancelled { return nil }
    return error.localizedDescription
}

/// Shown while Touch ID or the security key is working.
struct VaultKeyPrompt: View {
    @ObservedObject var manager: VaultManager

    var body: some View {
        if let activity = manager.activity {
            HStack(spacing: 10) {
                if activity.needsTouch {
                    Image(systemName: "hand.point.up.left.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(.tint)
                } else {
                    ProgressView()
                        .controlSize(.small)
                }
                Text(activity.message)
                    .font(.system(size: 13, weight: activity.needsTouch ? .semibold : .regular))
                Spacer()
                if activity != .encrypting {
                    Button("Cancel") { manager.cancelKeyRequest() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(12)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }
}

/// The rounded colored tile the Settings window uses for its icons, at hero size.
struct VaultHeroIcon: View {
    let symbol: String
    var color: Color = .teal

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 34, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 76, height: 76)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: color.opacity(0.35), radius: 10, y: 4)
            .accessibilityHidden(true)
    }
}

struct VaultMessage: View {
    let text: String
    var isError = true

    var body: some View {
        Label(text, systemImage: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.system(size: 12))
            .foregroundStyle(isError ? Color.red : Color.green)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The layout of the setup and lock screens: an icon, a title, one line, then the content.
private struct VaultGate<Content: View>: View {
    let symbol: String
    let title: String
    let detail: String
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                VaultHeroIcon(symbol: symbol)
                    .padding(.bottom, 4)
                Text(title)
                    .font(.system(size: 22, weight: .semibold))
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                content
                    .padding(.top, 8)
            }
            .frame(width: 360)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Setup

/// One screen: pick how the vault opens, then create it.
struct VaultSetupView: View {
    @ObservedObject var manager: VaultManager
    @State private var usesTouchID = true
    @State private var usesYubiKey = false
    @State private var pin = ""
    @State private var errorText: String?
    @State private var backupProblem: String?

    private var keyReady: (needsPIN: Bool, retries: Int?)? {
        if case .ready(_, let needsPIN, let retries) = manager.keyStatus { return (needsPIN, retries) }
        return nil
    }

    private var needsPIN: Bool { usesYubiKey && (keyReady?.needsPIN ?? false) }

    private var canCreate: Bool {
        guard !manager.isBusy, usesTouchID || usesYubiKey else { return false }
        guard usesYubiKey else { return true }
        guard let ready = keyReady, ready.retries != 0 else { return false }
        // FIDO2 PINs are at least 4 characters. Sending a shorter one would only waste a try.
        return !ready.needsPIN || pin.unicodeScalars.count >= 4
    }

    var body: some View {
        VaultGate(symbol: "key.fill", title: "Passwords",
                  detail: "Keep logins and notes encrypted on this Mac. Unlock with a touch, nothing to type.") {
            VStack(spacing: 10) {
                methodRow(symbol: "touchid", title: "Touch ID & Mac Password",
                          detail: "Opens on this Mac only.", isOn: $usesTouchID)
                methodRow(symbol: "key.horizontal.fill", title: "YubiKey",
                          detail: keyDetail, isOn: $usesYubiKey)
            }
            .disabled(manager.isBusy)

            if needsPIN {
                VStack(alignment: .leading, spacing: 6) {
                    SecureField("YubiKey PIN", text: $pin)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.large)
                    Text(pinCaption)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .disabled(manager.isBusy)
                .onSubmit(create)
            }

            if let errorText { VaultMessage(text: errorText) }

            VaultKeyPrompt(manager: manager)

            if !manager.isBusy {
                Button("Create Vault", action: create)
                    .controlSize(.large)
                    .mainSettingsButton()
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canCreate)

                Text("There's no recovery. Lose every way in and the vault is gone.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)

                Button("Restore from Backup…", action: restore)
                    .buttonStyle(.link)
                    .font(.system(size: 12))
                if let backupProblem { VaultMessage(text: backupProblem) }
            }
        }
        // The key is looked at while it matters, and never asked for a PIN or a touch.
        .task(id: usesYubiKey) {
            guard usesYubiKey else { return }
            manager.forgetKeyStatus()
            while !Task.isCancelled {
                await manager.checkKey()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: manager.keyStatus) { _, _ in pin = "" }
        .onDisappear { pin = "" }
    }

    private var keyDetail: String {
        guard usesYubiKey else { return "Touch your key. Also works on other Macs." }
        switch manager.keyStatus {
        case .checking: return "Looking for your key…"
        case .waiting: return "Plug in your YubiKey."
        case .severalKeys: return "Leave only one key plugged in."
        case .unsupported(let reason): return reason
        case .unavailable(let reason): return reason
        case .ready(let name, _, _): return "\(name) is ready."
        }
    }

    private var pinCaption: String {
        if let retries = keyReady?.retries { return "Only needed now, to add the key. " + PINAttempts.message(retries) }
        return "Only needed now, to add the key."
    }

    private func methodRow(symbol: String, title: String, detail: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 18))
                    .frame(width: 30)
                    .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(isOn.wrappedValue ? Color.accentColor : Color.secondary.opacity(0.5))
            }
            .padding(12)
            .background(Color.primary.opacity(isOn.wrappedValue ? 0.07 : 0.04),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isOn.wrappedValue ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn.wrappedValue ? .isSelected : [])
    }

    private func create() {
        guard canCreate else { return }
        errorText = nil
        let touch = usesTouchID
        let key = usesYubiKey
        let typedPIN: String? = needsPIN ? pin : nil
        Task {
            do {
                try await manager.setUp(touchID: touch, yubiKey: key, pin: typedPIN)
                pin = ""
            } catch {
                errorText = vaultErrorMessage(error)
                if case .wrongPIN? = error as? SecurityKeyError { pin = "" }
                await manager.checkKey(again: true)
            }
        }
    }

    private func restore() {
        backupProblem = nil
        guard let url = VaultPanels.chooseBackup() else { return }
        Task {
            do {
                let backup = try manager.readBackup(from: url)
                try await manager.restore(backup)
            } catch {
                backupProblem = vaultErrorMessage(error)
            }
        }
    }
}

// MARK: - Unlock

struct VaultUnlockView: View {
    @ObservedObject var manager: VaultManager
    @State private var errorText: String?
    @State private var confirmsErase = false
    @State private var confirmsRestore = false
    @State private var didAutoPrompt = false

    init(manager: VaultManager) {
        self.manager = manager
    }

    var body: some View {
        VaultGate(symbol: "lock.fill", title: "Passwords Are Locked", detail: detail) {
            if let problem = manager.fileProblem { VaultMessage(text: problem) }
            if let errorText { VaultMessage(text: errorText) }
            if manager.fileProblem != nil || errorText != nil, manager.hasPreviousCopy {
                Button("Restore Previous Copy…") { confirmsRestore = true }
            }

            VaultKeyPrompt(manager: manager)

            if !manager.isBusy {
                VStack(spacing: 10) {
                    if manager.hasDeviceUnlock {
                        Button { unlock(.device) } label: {
                            Label("Unlock with Touch ID", systemImage: "touchid")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.large)
                        .mainSettingsButton()
                        .keyboardShortcut(.defaultAction)
                    }
                    if manager.hasKeyUnlock {
                        Button { unlock(.securityKey) } label: {
                            Label("Unlock with YubiKey", systemImage: "key.horizontal.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .controlSize(.large)
                    }
                }
                Button("Erase Vault…") { confirmsErase = true }
                    .buttonStyle(.link)
                    .font(.system(size: 12))
                    .padding(.top, 8)
            }
        }
        .onAppear {
            // Opening the window is already asking for the passwords, so ask Touch ID straight away.
            guard !didAutoPrompt, manager.hasDeviceUnlock, manager.fileProblem == nil else { return }
            didAutoPrompt = true
            unlock(.device)
        }
        .confirmationDialog("Erase this vault?", isPresented: $confirmsErase) {
            Button("Move Vault to Trash", role: .destructive) { run { try manager.eraseVault() } }
        } message: {
            Text("The encrypted vault files move to the Trash. Empty the Trash to remove them completely.")
        }
        .confirmationDialog("Restore the previous copy?", isPresented: $confirmsRestore) {
            Button("Restore Previous Copy") { run { try manager.restorePreviousCopy() } }
        } message: {
            Text("It may be missing your latest change. The current file is set aside, not deleted.")
        }
    }

    private var detail: String {
        switch (manager.hasDeviceUnlock, manager.hasKeyUnlock) {
        case (true, true): return "Use Touch ID, or touch your YubiKey."
        case (false, true): return "Plug in your YubiKey, then touch it."
        default: return "Confirm it's you to open your vault."
        }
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

/// The system's file panels for backups.
enum VaultPanels {
    private static var backupType: UTType {
        UTType(filenameExtension: "cutoutvault") ?? .data
    }

    static func chooseBackup() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [backupType]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a password vault backup."
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func chooseBackupDestination() -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [backupType]
        panel.nameFieldStringValue = "Cutout Vault Backup"
        panel.message = "The backup stays encrypted. It opens only with this Mac's Touch ID or your YubiKey."
        return panel.runModal() == .OK ? panel.url : nil
    }
}
