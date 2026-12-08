//
//  ScreenLockMonitor.swift
//  Cutout
//

import AppKit

/// Reports when the screen locks and unlocks.
final class ScreenLockMonitor: NSObject {
    private let onLock: () -> Void
    private let onUnlock: () -> Void
    private var isLocked = false
    private var unlockCheck: Task<Void, Never>?

    init(onLock: @escaping () -> Void, onUnlock: @escaping () -> Void) {
        self.onLock = onLock
        self.onUnlock = onUnlock
        super.init()

        // Without `.deliverImmediately`, these wait until the app is active, which a menu bar app rarely is.
        let center = DistributedNotificationCenter.default()
        center.addObserver(self, selector: #selector(screenLocked),
                           name: Notification.Name("com.apple.screenIsLocked"), object: nil,
                           suspensionBehavior: .deliverImmediately)
        center.addObserver(self, selector: #selector(screenUnlocked),
                           name: Notification.Name("com.apple.screenIsUnlocked"), object: nil,
                           suspensionBehavior: .deliverImmediately)
    }

    @objc private func screenLocked() {
        guard !isLocked else { return }
        isLocked = true
        onLock()
        watchForUnlock()
    }

    @objc private func screenUnlocked() {
        guard isLocked else { return }
        isLocked = false
        unlockCheck?.cancel()
        onUnlock()
    }

    /// The island would stay hidden if the unlock notice went missing, so the session is checked too.
    /// The check only counts once it has shown that it can see this lock.
    private func watchForUnlock() {
        unlockCheck?.cancel()
        unlockCheck = Task { [weak self] in
            var hasSeenLock = false
            var unlockedReadings = 0

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }

                if Self.sessionIsLocked {
                    hasSeenLock = true
                    unlockedReadings = 0
                } else if hasSeenLock {
                    unlockedReadings += 1
                    if unlockedReadings >= 3 {
                        self?.screenUnlocked()
                        return
                    }
                }
            }
        }
    }

    private static var sessionIsLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }
}
