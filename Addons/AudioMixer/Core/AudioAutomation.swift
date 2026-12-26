//
//  AudioAutomation.swift
//  Cutout
//
//  Rules and profiles, as data. A rule says "when this happens, and these things are true, do
//  that". Triggers and actions are a name and some text arguments, which is also how the local API
//  and the files of exported profiles write them.
//

import Foundation

nonisolated enum TriggerType: String, Codable, CaseIterable, Identifiable {
    case appLaunched, appQuit, appStartsPlaying, appStopsPlaying
    case deviceConnected, deviceDisconnected, outputChanged
    case audioAbove, audioBelow
    case time, focusChanged, displaysChanged, shortcut, profileApplied

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appLaunched: return "An app opens"
        case .appQuit: return "An app quits"
        case .appStartsPlaying: return "An app starts playing sound"
        case .appStopsPlaying: return "An app stops playing sound"
        case .deviceConnected: return "A device is connected"
        case .deviceDisconnected: return "A device is disconnected"
        case .outputChanged: return "The Mac's output changes"
        case .audioAbove: return "A source gets louder than a level"
        case .audioBelow: return "A source gets quieter than a level"
        case .time: return "At a time of day"
        case .focusChanged: return "Focus changes"
        case .displaysChanged: return "A display is connected or removed"
        case .shortcut: return "A keyboard shortcut is pressed"
        case .profileApplied: return "A profile is applied"
        }
    }

    /// The arguments it takes, as (key, label, hint).
    var arguments: [(key: String, label: String, kind: ArgumentKind)] {
        switch self {
        case .appLaunched, .appQuit, .appStartsPlaying, .appStopsPlaying: return [("app", "App", .app)]
        case .deviceConnected, .deviceDisconnected: return [("device", "Device", .deviceName)]
        case .outputChanged, .displaysChanged: return []
        case .audioAbove, .audioBelow: return [("source", "Source", .source), ("level", "Level (dB)", .number)]
        case .time: return [("time", "Time (HH:MM)", .text), ("days", "Days (1 = Monday … 7 = Sunday, e.g. 12345)", .text)]
        case .focusChanged: return [("focus", "Focus (empty for any)", .text)]
        case .shortcut: return [("keys", "Shortcut", .shortcut)]
        case .profileApplied: return [("profile", "Profile", .profile)]
        }
    }
}

nonisolated enum ArgumentKind { case app, deviceName, source, number, text, shortcut, profile, device, bool, clip, effect, route }

nonisolated enum ConditionType: String, Codable, CaseIterable, Identifiable {
    case appRunning, appNotRunning, deviceConnected, deviceNotConnected, timeBetween, focusActive, displayCountAtLeast, outputIs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appRunning: return "An app is open"
        case .appNotRunning: return "An app is not open"
        case .deviceConnected: return "A device is connected"
        case .deviceNotConnected: return "A device is not connected"
        case .timeBetween: return "The time is between"
        case .focusActive: return "A Focus is on"
        case .displayCountAtLeast: return "At least this many displays"
        case .outputIs: return "The Mac's output is"
        }
    }

    var arguments: [(key: String, label: String, kind: ArgumentKind)] {
        switch self {
        case .appRunning, .appNotRunning: return [("app", "App", .app)]
        case .deviceConnected, .deviceNotConnected: return [("device", "Device", .deviceName)]
        case .timeBetween: return [("from", "From (HH:MM)", .text), ("to", "To (HH:MM)", .text)]
        case .focusActive: return [("focus", "Focus (empty for any)", .text)]
        case .displayCountAtLeast: return [("count", "Displays", .number)]
        case .outputIs: return [("device", "Device", .deviceName)]
        }
    }
}

nonisolated enum ActionType: String, Codable, CaseIterable, Identifiable {
    case setVolume, setMute, setSolo, setRoute, setDefaultOutput, setDefaultInput, setDeviceVolume
    case setEffectBypass, applyProfile, startRecording, stopRecording, playClip, stopClips, notify

    var id: String { rawValue }

    var title: String {
        switch self {
        case .setVolume: return "Set a volume"
        case .setMute: return "Mute or unmute"
        case .setSolo: return "Solo or unsolo"
        case .setRoute: return "Send a source to a device"
        case .setDefaultOutput: return "Set the Mac's output"
        case .setDefaultInput: return "Set the Mac's input"
        case .setDeviceVolume: return "Set a device's volume"
        case .setEffectBypass: return "Turn an effect on or off"
        case .applyProfile: return "Apply a profile"
        case .startRecording: return "Start recording"
        case .stopRecording: return "Stop recording"
        case .playClip: return "Play a soundboard clip"
        case .stopClips: return "Stop all clips"
        case .notify: return "Show a notification"
        }
    }

    var arguments: [(key: String, label: String, kind: ArgumentKind)] {
        switch self {
        case .setVolume: return [("target", "Source, bus or device", .source), ("value", "Volume (0 to 100)", .number)]
        case .setMute, .setSolo: return [("target", "Source, bus or device", .source), ("on", "On", .bool)]
        case .setRoute: return [("source", "Source", .source), ("device", "Device", .route)]
        case .setDefaultOutput, .setDefaultInput: return [("device", "Device", .device)]
        case .setDeviceVolume: return [("device", "Device", .device), ("value", "Volume (0 to 100)", .number)]
        case .setEffectBypass: return [("target", "Source, bus or device", .source), ("effect", "Effect", .effect), ("on", "Bypassed", .bool)]
        case .applyProfile: return [("profile", "Profile", .profile)]
        case .startRecording, .stopRecording: return [("source", "Source, bus or device", .source)]
        case .playClip: return [("clip", "Clip", .clip)]
        case .stopClips: return []
        case .notify: return [("text", "Message", .text)]
        }
    }
}

nonisolated struct RuleTrigger: Codable, Equatable {
    var type: TriggerType
    var args: [String: String] = [:]
}

nonisolated struct RuleCondition: Codable, Equatable, Identifiable {
    var id = UUID()
    var type: ConditionType
    var args: [String: String] = [:]
}

nonisolated struct RuleAction: Codable, Equatable, Identifiable {
    var id = UUID()
    var type: ActionType
    var args: [String: String] = [:]
}

nonisolated struct AutomationRule: Codable, Equatable, Identifiable {
    var id = UUID()
    var name: String
    var enabled = true
    /// When two rules fire together, the higher number runs first.
    var priority = 0
    var trigger: RuleTrigger
    var conditions: [RuleCondition] = []
    var actions: [RuleAction] = []
    /// Waits this long after the trigger before acting, and checks the conditions again then.
    var delaySeconds = 0.0
    /// Won't fire again within this time.
    var cooldownSeconds = 0.0
}

nonisolated struct RuleLogEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var rule: String
    var result: String
}

/// A saved arrangement. Any part left out is left alone when the profile is applied.
nonisolated struct AudioProfile: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var date = Date()
    var strips: [String: ChannelSettings]?
    var buses: [Bus]?
    var connections: [Connection]?
    var devices: [String: DeviceSettings]?
    var clips: [SoundClip]?
    var rules: [AutomationRule]?
    var defaultOutput: String?
    var defaultInput: String?
    /// The names of the devices the profile mentions, so a message can name one that is missing.
    var deviceNames: [String: String] = [:]
    /// Switched on by itself when one of these devices appears.
    var autoSwitchDevices: [String] = []
    /// When a device the profile uses isn't there.
    var whenMissing = MissingDevicePolicy.useDefault
}

nonisolated enum MissingDevicePolicy: String, Codable, CaseIterable, Identifiable {
    case useDefault, dropRoute
    var id: String { rawValue }
    var title: String { self == .useDefault ? "Play on the Mac's output instead" : "Leave that route out" }
}

nonisolated enum ProfilePart: String, CaseIterable, Identifiable {
    case mixer, routing, devices, effects, soundboard, automation, defaults
    var id: String { rawValue }
    var title: String {
        switch self {
        case .mixer: return "Mixer levels"
        case .routing: return "Routing and buses"
        case .devices: return "Device settings"
        case .effects: return "Effects"
        case .soundboard: return "Soundboard"
        case .automation: return "Automation rules"
        case .defaults: return "Default input and output"
        }
    }
}
