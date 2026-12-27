//
//  Shortcuts.swift
//  Cutout
//
//  System-wide keyboard shortcuts for pads and actions. They work while Cutout is in the
//  background and need no permission. One handler serves every shortcut, and tells a press from
//  a release so that a pad can play only while it is held.
//

import AppKit
import Carbon.HIToolbox

nonisolated struct Shortcut: Codable, Equatable, Hashable {
    var keyCode: Int
    /// Carbon modifier mask: cmdKey, shiftKey, optionKey, controlKey.
    var modifiers: Int

    var text: String { "\(keyCode):\(modifiers)" }

    init(keyCode: Int, modifiers: Int) { self.keyCode = keyCode; self.modifiers = modifiers }

    init?(text: String?) {
        guard let parts = text?.split(separator: ":"), parts.count == 2, let k = Int(parts[0]), let m = Int(parts[1]) else { return nil }
        self.init(keyCode: k, modifiers: m)
    }

    init(event: NSEvent) {
        var mods = 0
        let flags = event.modifierFlags
        if flags.contains(.command) { mods |= cmdKey }
        if flags.contains(.shift) { mods |= shiftKey }
        if flags.contains(.option) { mods |= optionKey }
        if flags.contains(.control) { mods |= controlKey }
        self.init(keyCode: Int(event.keyCode), modifiers: mods)
    }

    var display: String {
        var result = ""
        if modifiers & controlKey != 0 { result += "⌃" }
        if modifiers & optionKey != 0 { result += "⌥" }
        if modifiers & shiftKey != 0 { result += "⇧" }
        if modifiers & cmdKey != 0 { result += "⌘" }
        return result + (Self.names[keyCode] ?? "Key \(keyCode)")
    }

    private static let names: [Int: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
        16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        82: "Pad 0", 83: "Pad 1", 84: "Pad 2", 85: "Pad 3", 86: "Pad 4", 87: "Pad 5", 88: "Pad 6", 89: "Pad 7", 91: "Pad 8", 92: "Pad 9"
    ]
}

/// What a shortcut that isn't a pad does.
enum AudioAction: String, CaseIterable, Identifiable {
    case muteAll, stopClips, saveReplay, toggleRecording, undo, redo
    var id: String { rawValue }
    var title: String {
        switch self {
        case .muteAll: return "Mute the System Output"
        case .stopClips: return "Stop All Sounds"
        case .saveReplay: return "Save the Replay Buffer"
        case .toggleRecording: return "Start or Stop Recording"
        case .undo: return "Undo Mixer Change"
        case .redo: return "Redo Mixer Change"
        }
    }
}

nonisolated final class HotKeys: @unchecked Sendable {
    var onPress: (@Sendable (UInt32) -> Void)?
    var onRelease: (@Sendable (UInt32) -> Void)?
    private var references: [UInt32: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?

    /// Replaces everything registered. The id of each is what the callbacks report.
    @discardableResult
    func set(_ shortcuts: [UInt32: Shortcut]) -> Set<UInt32> {
        clear()
        guard !shortcuts.isEmpty else { return [] }
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        guard InstallEventHandler(GetApplicationEventTarget(), audioHotKeyCallback, 2, &specs, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr else { return [] }
        var failed = Set<UInt32>()
        for (id, shortcut) in shortcuts {
            var reference: EventHotKeyRef?
            let key = EventHotKeyID(signature: OSType(0x4155_4D58), id: id)
            if RegisterEventHotKey(UInt32(shortcut.keyCode), UInt32(shortcut.modifiers), key, GetApplicationEventTarget(), 0, &reference) == noErr, let reference {
                references[id] = reference
            } else { failed.insert(id) }
        }
        return failed
    }

    func clear() {
        for (_, reference) in references { UnregisterEventHotKey(reference) }
        references = [:]
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    fileprivate func fire(id: UInt32, pressed: Bool) { pressed ? onPress?(id) : onRelease?(id) }
    deinit { clear() }
}

nonisolated private func audioHotKeyCallback(_ next: EventHandlerCallRef?, _ event: EventRef?, _ context: UnsafeMutableRawPointer?) -> OSStatus {
    guard let context, let event else { return OSStatus(eventNotHandledErr) }
    var key = EventHotKeyID()
    guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr,
          key.signature == OSType(0x4155_4D58) else { return OSStatus(eventNotHandledErr) }
    let hot = Unmanaged<HotKeys>.fromOpaque(context).takeUnretainedValue()
    let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
    DispatchQueue.main.async { hot.fire(id: key.id, pressed: pressed) }
    return noErr
}
