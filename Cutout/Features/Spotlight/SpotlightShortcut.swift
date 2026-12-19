//
//  SpotlightShortcut.swift
//  Cutout
//
//  What it takes to own ⌘Space. macOS keeps the shortcut for its own Spotlight in the keyboard
//  shortcut preferences, and an app can't take a key that is still bound there. So Cutout turns
//  that entry off while it handles the key itself, and turns it back on if it is told to leave
//  Spotlight alone, or when it quits with nothing else to take over.
//

import AppKit
import Carbon.HIToolbox

/// The "Show Spotlight search" entry of System Settings > Keyboard > Keyboard Shortcuts.
enum SpotlightShortcut {
    private static let domain = "com.apple.symbolichotkeys" as CFString
    private static let listKey = "AppleSymbolicHotKeys" as CFString
    /// How the preferences number it.
    private static let identifier = "64"
    /// ⌘Space, as macOS writes it: the character, the key code and the modifier mask.
    private static let standardValue: [String: Any] = [
        "type": "standard", "parameters": [32, 49, 1_048_576]
    ]

    /// Set while the entry is off because Cutout turned it off, so that only that is undone.
    private static let releasedKey = "spotlightShortcutReleased"

    /// A missing entry is how macOS ships it: on.
    static var isNativeEnabled: Bool {
        let list = CFPreferencesCopyAppValue(listKey, domain) as? [String: Any]
        let entry = list?[identifier] as? [String: Any]
        return (entry?["enabled"] as? Bool) ?? true
    }

    /// Turns the built-in shortcut off, remembering that it was Cutout that did.
    static func releaseNative() {
        guard isNativeEnabled else { return }
        guard set(enabled: false) else { return }
        UserDefaults.standard.set(true, forKey: releasedKey)
    }

    /// Turns it back on, but only if Cutout was the one that turned it off.
    static func restoreNative() {
        guard UserDefaults.standard.bool(forKey: releasedKey) else { return }
        UserDefaults.standard.set(false, forKey: releasedKey)
        if !isNativeEnabled { set(enabled: true) }
    }

    @discardableResult
    private static func set(enabled: Bool) -> Bool {
        var list = (CFPreferencesCopyAppValue(listKey, domain) as? [String: Any]) ?? [:]
        var entry = (list[identifier] as? [String: Any]) ?? ["value": standardValue]
        entry["enabled"] = enabled
        list[identifier] = entry
        CFPreferencesSetAppValue(listKey, list as CFDictionary, domain)
        guard CFPreferencesAppSynchronize(domain) else { return false }
        applyChanges()
        return true
    }

    /// Asks the system to read the preferences again, so that it takes effect without a log out.
    private static func applyChanges() {
        let tool = "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings"
        guard FileManager.default.isExecutableFile(atPath: tool) else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["-u"]
        try? process.run()
    }

    static func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// One system-wide shortcut. It works while Cutout is in the background and needs no permission.
nonisolated final class GlobalHotKey: @unchecked Sendable {
    var onPress: (@Sendable () -> Void)?

    private var reference: EventHotKeyRef?
    private var handler: EventHandlerRef?

    @discardableResult
    func register(keyCode: Int, modifiers: Int) -> Bool {
        unregister()

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(
            GetApplicationEventTarget(), hotKeyCallback, 1, &spec,
            Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        guard status == noErr else { return false }

        let identifier = EventHotKeyID(signature: OSType(0x4355_5453), id: 1)
        let registered = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), identifier,
                                             GetApplicationEventTarget(), 0, &reference)
        if registered != noErr { unregister() }
        return registered == noErr
    }

    func unregister() {
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    fileprivate func fire() { onPress?() }

    deinit { unregister() }
}

nonisolated private func hotKeyCallback(_ next: EventHandlerCallRef?, _ event: EventRef?,
                                        _ context: UnsafeMutableRawPointer?) -> OSStatus {
    guard let context else { return OSStatus(eventNotHandledErr) }
    let key = Unmanaged<GlobalHotKey>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async { key.fire() }
    return noErr
}
