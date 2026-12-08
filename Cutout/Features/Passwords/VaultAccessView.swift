import SwiftUI

/// Which ways open the vault. It can have Touch ID, a YubiKey or both, but never neither.
struct VaultAccessView: View {
    @ObservedObject var manager: VaultManager
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var errorText: String?

    private var keyReady: (needsPIN: Bool, retries: Int?)? {
        if case .ready(_, let needsPIN, let retries) = manager.keyStatus { return (needsPIN, retries) }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Ways to Unlock")
                .font(.system(size: 20, weight: .semibold))

            VStack(spacing: 0) {
                row(symbol: "touchid", title: "Touch ID & Mac Password",
                    detail: "This Mac only.", isOn: manager.hasDeviceUnlock,
                    canRemove: manager.hasKeyUnlock,
                    add: { runAsync { try await manager.addDeviceUnlock() } },
                    remove: { runNow { try manager.removeDeviceUnlock() } })
                Divider().padding(.leading, 56)
                row(symbol: "key.horizontal.fill", title: "YubiKey",
                    detail: "Any Mac, with a touch.", isOn: manager.hasKeyUnlock,
                    canRemove: manager.hasDeviceUnlock,
                    add: { runAsync { try await manager.addSecurityKey(pin: keyReady?.needsPIN == true ? pin : nil) } },
                    remove: { runNow { try manager.removeSecurityKey() } })
            }
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            if !manager.hasKeyUnlock {
                if let ready = keyReady, ready.needsPIN {
                    SecureField("YubiKey PIN, needed once to add it", text: $pin)
                        .textFieldStyle(.roundedBorder)
                        .disabled(manager.isBusy)
                    if let retries = ready.retries {
                        Text(PINAttempts.message(retries))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                } else if keyReady == nil {
                    Text("Plug in a YubiKey to add it.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }

            if let errorText { VaultMessage(text: errorText) }
            VaultKeyPrompt(manager: manager)

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(manager.isBusy)
            }
        }
        .padding(22)
        .frame(width: 420)
        .task {
            while !Task.isCancelled {
                if !manager.hasKeyUnlock { await manager.checkKey() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onDisappear { pin = "" }
    }

    private func row(symbol: String, title: String, detail: String, isOn: Bool, canRemove: Bool,
                     add: @escaping () -> Void, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .frame(width: 32)
                .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(isOn ? "On. " + detail : detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isOn {
                Button("Remove", action: remove)
                    .disabled(!canRemove || manager.isBusy)
                    .help(canRemove ? "Stop using this way to unlock" : "Keep at least one way to unlock")
            } else {
                Button("Add", action: add)
                    .disabled(manager.isBusy)
            }
        }
        .padding(12)
    }

    private func runAsync(_ action: @escaping () async throws -> Void) {
        errorText = nil
        Task {
            do {
                try await action()
                pin = ""
            } catch {
                errorText = vaultErrorMessage(error)
                if case .wrongPIN? = error as? SecurityKeyError { pin = "" }
            }
        }
    }

    private func runNow(_ action: () throws -> Void) {
        errorText = nil
        do {
            try action()
        } catch {
            errorText = vaultErrorMessage(error)
        }
    }
}
