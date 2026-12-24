import LocalAuthentication
import AppKit
import Combine

/// The one place that holds the unlocked vault. While it's locked there are no items,
/// no keys and no passwords in here.
@MainActor
final class VaultManager: ObservableObject {
    nonisolated enum Phase: Equatable {
        case noVault, locked, unlocked
    }

    nonisolated enum Activity: Equatable {
        case confirmingUser
        case contactingKey
        case waitingForTouch(step: Int, of: Int)
        case encrypting

        var message: String {
            switch self {
            case .confirmingUser: return "Confirm with Touch ID or your password"
            case .contactingKey: return "Talking to your security key…"
            case .waitingForTouch(let step, let total):
                return total > 1 ? "Touch your YubiKey (\(step) of \(total))" : "Touch your YubiKey"
            case .encrypting: return "Working…"
            }
        }

        var needsTouch: Bool {
            if case .waitingForTouch = self { return true }
            return false
        }
    }

    /// The ways the vault can be opened.
    nonisolated enum UnlockMethod: Equatable {
        case device, securityKey
    }

    /// What's plugged in, as far as setting up or restoring a vault is concerned.
    nonisolated enum KeyStatus: Equatable, Sendable {
        case checking
        case waiting
        case severalKeys
        case unsupported(String)
        /// It couldn't be opened or asked. Checked again after a moment.
        case unavailable(String)
        /// Passed the compatibility checks.
        case ready(name: String, needsPIN: Bool, retries: Int?)
    }

    @Published private(set) var phase: Phase = .noVault
    @Published private(set) var items: [VaultItem] = []
    @Published private(set) var activity: Activity?
    @Published private(set) var keyStatus: KeyStatus = .checking
    /// Fires on every lock request, so anything holding typed credentials can drop them.
    let lockRequests = PassthroughSubject<Void, Never>()
    /// Which ways in the saved vault has.
    @Published private(set) var hasDeviceUnlock = false
    @Published private(set) var hasKeyUnlock = false
    /// Set when the vault file can't be read.
    @Published private(set) var fileProblem: String?

    private let settings: SettingsManager
    private let store: VaultStore
    private var vault: OpenVault?
    private var cancel: SecurityKeyCancel?
    private var probedKeys: [String] = []
    private var lastProbe = Date.distantPast
    private var isProbing = false
    /// Goes up on every lock, so work that started before it can't finish after it.
    private var generation = 0
    private var lastActivity = Date()
    /// True when the open vault was unlocked with the security key, so pulling the key out locks it.
    private var openedWithKey = false
    private var watchTimer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var cancellables = Set<AnyCancellable>()

    init(settings: SettingsManager, store: VaultStore = .standard) {
        self.settings = settings
        self.store = store
        refresh()

        settings.$vaultClipboardSeconds
            .sink { SecureClipboard.shared.lifetime = TimeInterval(min(max($0, 5), 300)) }
            .store(in: &cancellables)

        settings.$enablePasswords
            .dropFirst()
            .filter { !$0 }
            .sink { [weak self] _ in self?.lock() }
            .store(in: &cancellables)

        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            lockWhen(name, from: workspace)
        }
        for name in ["com.apple.screenIsLocked", "com.apple.screensaver.didstart"] {
            lockWhen(Notification.Name(name), from: DistributedNotificationCenter.default())
        }
    }

    private func lockWhen(_ name: Notification.Name, from center: NotificationCenter) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lock() }
        }
        observers.append((center, token))
    }

    var isBusy: Bool { activity != nil }
    var hasPreviousCopy: Bool { store.hasPrevious }

    /// Re-reads what's on disk. Never changes an unlocked vault.
    func refresh() {
        guard vault == nil else { return }
        fileProblem = nil
        hasDeviceUnlock = false
        hasKeyUnlock = false
        if !store.exists {
            phase = .noVault
            // A missing main file with a previous copy still around can be recovered.
            if store.hasPrevious {
                phase = .locked
                fileProblem = "The vault file is missing, but a previous copy exists."
            }
            return
        }
        phase = .locked
        do {
            let envelope = try store.load()
            hasDeviceUnlock = envelope.device != nil
            hasKeyUnlock = envelope.securityKey != nil
        } catch VaultError.legacyFormat {
            // The old master password vaults are gone for good. They go to the Trash.
            try? FileManager.default.trashItem(at: store.directory, resultingItemURL: nil)
            phase = .noVault
        } catch {
            fileProblem = error.localizedDescription
        }
    }

    func noteActivity() {
        lastActivity = Date()
    }

    // MARK: Security key

    /// Looks for a security key. It's only opened and asked about itself when what's plugged in
    /// changes, after a failed attempt, or when `again` asks for fresh numbers.
    /// Nothing here needs a PIN or a touch, or uses up a PIN attempt.
    func checkKey(again: Bool = false) async {
        guard !isBusy, !isProbing else { return }
        let names = USBSecurityKey.connectedNames()
        guard names.count == 1, let name = names.first else {
            probedKeys = names
            setKeyStatus(names.isEmpty ? .waiting : .severalKeys)
            return
        }
        var retryDue = false
        if case .unavailable = keyStatus { retryDue = Date().timeIntervalSince(lastProbe) > 3 }
        guard again || retryDue || names != probedKeys || keyStatus == .checking else { return }

        if names != probedKeys { setKeyStatus(.checking) }
        probedKeys = names
        isProbing = true
        defer {
            isProbing = false
            lastProbe = Date()
        }
        let displayName = Self.displayName(forKey: name)
        do {
            let status = try await SecurityKeySession.run(cancel: SecurityKeyCancel()) { client -> KeyStatus in
                let info = try client.info()
                guard info.supportsHMACSecret else {
                    return .unsupported("It doesn't support the FIDO2 hmac-secret feature.")
                }
                guard info.supportsPINProtocolOne else {
                    return .unsupported("It doesn't support the PIN protocol Passwords uses.")
                }
                var retries: Int?
                if info.hasPIN { retries = try? client.pinRetries() }
                return .ready(name: displayName, needsPIN: info.hasPIN, retries: retries)
            }
            setKeyStatus(status)
        } catch SecurityKeyError.noKey {
            probedKeys = []
            setKeyStatus(.waiting)
        } catch SecurityKeyError.severalKeys {
            setKeyStatus(.severalKeys)
        } catch SecurityKeyError.unsupported(let reason) {
            setKeyStatus(.unsupported(reason))
        } catch {
            setKeyStatus(.unavailable(error.localizedDescription))
        }
    }

    /// Forgets what was last seen, so the next check starts over.
    func forgetKeyStatus() {
        probedKeys = []
        setKeyStatus(.checking)
    }

    private func setKeyStatus(_ status: KeyStatus) {
        if keyStatus != status { keyStatus = status }
    }

    private static func displayName(forKey product: String) -> String {
        if product.localizedCaseInsensitiveContains("yubikey") { return "YubiKey" }
        return product.isEmpty ? "Security Key" : product
    }

    /// Stops waiting for a touch.
    func cancelKeyRequest() {
        cancel?.cancel()
    }

    private func touchHandler(step: Int, of total: Int, generation: Int) -> @Sendable () -> Void {
        { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.generation == generation, self.activity != nil else { return }
                self.activity = .waitingForTouch(step: step, of: total)
            }
        }
    }

    /// Gets the vault's secret from the key. One touch, and never the key's PIN.
    private func keySecret(for record: VaultSecurityKey, generation: Int,
                           cancel: SecurityKeyCancel) async throws -> Data {
        activity = .contactingKey
        return try await SecurityKeySession.run(cancel: cancel,
                                                onTouchNeeded: touchHandler(step: 1, of: 1, generation: generation)) { client -> Data in
            let info = try client.info()
            return try client.hmacSecret(credentialID: record.credentialID, salt: record.salt,
                                         usePIN: false, pin: nil, info: info)
        }
    }

    /// Makes a new credential on the key and reads its secret. Two touches. The key's PIN is
    /// only needed here, if it has one, because the key insists on it for making credentials.
    private func enrollKey(pin: String?, generation: Int, cancel: SecurityKeyCancel) async throws -> VaultKeyEnrollment {
        let credentialID = try await SecurityKeySession.run(
            cancel: cancel, onTouchNeeded: touchHandler(step: 1, of: 2, generation: generation)
        ) { client -> Data in
            let info = try client.info()
            return try client.makeCredential(pin: pin, info: info)
        }
        try checkStillWanted(generation, cancel)

        let salt = CTAPClient.randomBytes(32)
        activity = .contactingKey
        let secret = try await SecurityKeySession.run(
            cancel: cancel, onTouchNeeded: touchHandler(step: 2, of: 2, generation: generation)
        ) { client -> Data in
            let info = try client.info()
            return try client.hmacSecret(credentialID: credentialID, salt: salt, usePIN: false, pin: nil, info: info)
        }
        try checkStillWanted(generation, cancel)
        return VaultKeyEnrollment(credentialID: credentialID, salt: salt, secret: secret)
    }

    /// Runs one operation at a time, and always clears the progress state afterwards.
    private func perform(_ body: (_ generation: Int, _ cancel: SecurityKeyCancel) async throws -> Void) async throws {
        // A refused request must not look like a successful one to the caller.
        guard !isBusy else { throw SecurityKeyError.cancelled }
        let token = SecurityKeyCancel()
        cancel = token
        activity = .contactingKey
        defer {
            activity = nil
            cancel = nil
            noteActivity()
        }
        try await body(generation, token)
    }

    private func checkStillWanted(_ started: Int, _ token: SecurityKeyCancel) throws {
        guard started == generation, !token.isCancelled else { throw SecurityKeyError.cancelled }
    }

    // MARK: Setup, unlock, lock

    /// Creates the vault with Touch ID, a YubiKey, or both. It's checked by opening it again
    /// with each before it counts as made, and then it's open.
    func setUp(touchID: Bool, yubiKey: Bool, pin: String?) async throws {
        guard phase == .noVault, !store.exists else { throw VaultError.message("A vault already exists.") }
        guard touchID || yubiKey else { throw VaultError.message("Choose at least one way to unlock.") }
        try await perform { started, token in
            var deviceSecret: Data?
            var enrollment: VaultKeyEnrollment?
            var savedFile = false
            do {
                if touchID {
                    activity = .confirmingUser
                    try await DeviceSecretStore.confirmUser(reason: "set up Passwords on this Mac")
                    try checkStillWanted(started, token)
                    deviceSecret = try DeviceSecretStore.create()
                }
                if yubiKey {
                    enrollment = try await enrollKey(pin: pin, generation: started, cancel: token)
                }

                activity = .encrypting
                let created = try VaultCrypto.create(items: [], device: deviceSecret, securityKey: enrollment)
                try checkStillWanted(started, token)

                try store.save(created.envelope)
                savedFile = true
                let saved = try store.loadConfirming(created.envelope)
                if touchID {
                    // What the Keychain holds now has to be what opens the vault.
                    _ = try VaultCrypto.open(saved, using: .device(secret: try DeviceSecretStore.read()))
                }
                if let enrollment {
                    _ = try VaultCrypto.open(saved, using: .securityKey(secret: enrollment.secret))
                }

                vault = created
                items = []
                openedWithKey = enrollment != nil && !touchID
                fileProblem = nil
                hasDeviceUnlock = touchID
                hasKeyUnlock = enrollment != nil
                phase = .unlocked
                startWatching()
            } catch {
                // Setup finishes either way: a vault that has been checked, or no vault at all.
                if savedFile { store.discardUnverifiedVault() }
                if touchID { DeviceSecretStore.delete() }
                vault = nil
                refresh()
                throw error
            }
        }
    }

    // MARK: Restore

    func readBackup(from url: URL) throws -> VaultBackup {
        try store.readBackup(from: url)
    }

    /// Restores a backup once its security key has been shown to open it. One touch. Backups
    /// open only with that key, since the Touch ID secret never leaves the Mac it was made on.
    func restore(_ backup: VaultBackup) async throws {
        guard phase == .noVault, !store.exists else { throw VaultError.message("A vault already exists.") }
        guard let record = backup.envelope.securityKey else {
            throw VaultError.message("This backup has no YubiKey in it, so it can only be opened on the Mac that made it.")
        }
        try await perform { started, token in
            let secret = try await keySecret(for: record, generation: started, cancel: token)
            try checkStillWanted(started, token)

            activity = .encrypting
            let opened = try VaultCrypto.open(backup.envelope, using: .securityKey(secret: secret))
            try checkStillWanted(started, token)

            try store.install(backup)
            do {
                _ = try store.loadConfirming(backup.envelope)
            } catch {
                store.discardUnverifiedVault()
                refresh()
                throw error
            }
            // The Touch ID secret of the Mac that made the backup isn't here, so only the key opens it.
            vault = opened
            items = Self.sorted(opened.items)
            openedWithKey = true
            hasDeviceUnlock = false
            hasKeyUnlock = true
            fileProblem = nil
            phase = .unlocked
            startWatching()
        }
    }

    func unlock(with method: UnlockMethod) async throws {
        guard phase == .locked else { return }
        try await perform { started, token in
            let envelope = try store.load()
            let unlock: VaultUnlock
            switch method {
            case .device:
                guard envelope.device != nil else { throw VaultError.message("This vault can't be opened with Touch ID.") }
                activity = .confirmingUser
                unlock = .device(secret: try await DeviceSecretStore.unlock(reason: "unlock your passwords"))
            case .securityKey:
                guard let record = envelope.securityKey else {
                    throw VaultError.message("This vault has no YubiKey added.")
                }
                unlock = .securityKey(secret: try await keySecret(for: record, generation: started, cancel: token))
            }
            try checkStillWanted(started, token)

            activity = .encrypting
            let opened = try VaultCrypto.open(envelope, using: unlock)
            try checkStillWanted(started, token)

            vault = opened
            items = Self.sorted(opened.items)
            openedWithKey = method == .securityKey
            fileProblem = nil
            phase = .unlocked
            noteActivity()
            startWatching()
        }
    }

    func lock() {
        lockRequests.send()
        generation += 1
        cancel?.cancel()
        SecureClipboard.shared.clearIfOurs()
        watchTimer?.invalidate()
        watchTimer = nil
        guard vault != nil else { return }
        vault = nil
        items = []
        refresh()
    }

    /// While unlocked, locks after the idle time, or when the security key is pulled out.
    private func startWatching() {
        watchTimer?.invalidate()
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.watch() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        watchTimer = timer
    }

    private func watch() {
        guard vault != nil, !isBusy else { return }
        let minutes = min(max(settings.vaultAutoLockMinutes, 1), 60)
        // Wall-clock time, so time spent asleep counts.
        if Date().timeIntervalSince(lastActivity) >= TimeInterval(minutes * 60) {
            lock()
        } else if openedWithKey, settings.vaultLockOnKeyRemoval, USBSecurityKey.connectedCount() == 0 {
            lock()
        }
    }

    // MARK: Items

    private static func sorted(_ items: [VaultItem]) -> [VaultItem] {
        items.sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
    }

    /// Adds or replaces an item. If it can't be saved, nothing changes.
    func save(_ item: VaultItem) throws {
        guard let vault else { throw VaultError.message("The vault is locked.") }
        var updated = item
        updated.modified = Date()
        var next = vault.items
        if let index = next.firstIndex(where: { $0.id == item.id }) {
            next[index] = updated
        } else {
            next.append(updated)
        }
        try commit(next)
    }

    func delete(_ id: VaultItem.ID) throws {
        guard let vault else { throw VaultError.message("The vault is locked.") }
        try commit(vault.items.filter { $0.id != id })
    }

    private func commit(_ next: [VaultItem]) throws {
        guard let current = vault else { return }
        let updated = try VaultCrypto.updating(current, items: next)
        try store.save(updated.envelope)
        vault = updated
        items = Self.sorted(next)
        noteActivity()
    }

    func copyPassword(_ id: VaultItem.ID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        SecureClipboard.shared.copy(item.password)
        noteActivity()
    }

    func copyUsername(_ id: VaultItem.ID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        SecureClipboard.shared.copy(item.username)
        noteActivity()
    }

    // MARK: Ways in, backups, erasing

    /// Adds Touch ID to an open vault, or makes a fresh secret for it on this Mac.
    func addDeviceUnlock() async throws {
        guard let current = vault else { throw VaultError.message("Unlock the vault first.") }
        try await perform { started, token in
            activity = .confirmingUser
            try await DeviceSecretStore.confirmUser(reason: "unlock your passwords on this Mac")
            try checkStillWanted(started, token)
            let secret = try DeviceSecretStore.create()
            do {
                let updated = try VaultCrypto.settingDevice(secret, in: current)
                try store.save(updated.envelope)
                _ = try VaultCrypto.open(try store.loadConfirming(updated.envelope), using: .device(secret: secret))
                vault = updated
                hasDeviceUnlock = true
            } catch {
                DeviceSecretStore.delete()
                throw error
            }
        }
    }

    func removeDeviceUnlock() throws {
        guard let current = vault else { throw VaultError.message("Unlock the vault first.") }
        let updated = try VaultCrypto.removingDevice(from: current)
        try store.save(updated.envelope, replacingPrevious: true)
        DeviceSecretStore.delete()
        vault = updated
        hasDeviceUnlock = false
    }

    /// Adds a YubiKey to an open vault. Two touches, and the key's PIN if it has one.
    func addSecurityKey(pin: String?) async throws {
        guard let current = vault else { throw VaultError.message("Unlock the vault first.") }
        try await perform { started, token in
            let enrollment = try await enrollKey(pin: pin, generation: started, cancel: token)
            activity = .encrypting
            let updated = try VaultCrypto.settingSecurityKey(enrollment, in: current)
            try store.save(updated.envelope)
            _ = try VaultCrypto.open(try store.loadConfirming(updated.envelope),
                                     using: .securityKey(secret: enrollment.secret))
            vault = updated
            hasKeyUnlock = true
        }
    }

    func removeSecurityKey() throws {
        guard let current = vault else { throw VaultError.message("Unlock the vault first.") }
        let updated = try VaultCrypto.removingSecurityKey(from: current)
        try store.save(updated.envelope, replacingPrevious: true)
        vault = updated
        hasKeyUnlock = false
        openedWithKey = false
    }

    func exportBackup(to url: URL) throws {
        try store.export(to: url)
    }

    func restorePreviousCopy() throws {
        lock()
        try store.restorePrevious()
        refresh()
    }

    /// Moves every vault file to the Trash and forgets this Mac's secret.
    func eraseVault() throws {
        lock()
        try FileManager.default.trashItem(at: store.directory, resultingItemURL: nil)
        DeviceSecretStore.delete()
        refresh()
    }
}
