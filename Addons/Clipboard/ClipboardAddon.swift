//
//  ClipboardAddon.swift
//  Cutout
//
//  The clipboard history add-on: the Clipboard page of the island, the notice for text that
//  looked private, a line in the menu bar menu, and a switch on the island's Settings page.
//

import AppKit
import SwiftUI
import Combine

/// What happens to copied text that looks private.
enum SensitiveClipboardAction: String, CaseIterable, Identifiable {
    case keepInMemory
    case doNotSave

    var id: String { rawValue }
    var title: String {
        switch self {
        case .keepInMemory: return "Keep in Memory Only"
        case .doNotSave: return "Don't Save to History"
        }
    }
}

/// The add-on's settings, kept under the keys they always had so that an upgrade keeps the choices made.
/// Each one is published, so the parts that depend on one hear when it changes.
@MainActor
final class ClipboardSettings: ObservableObject {
    @Published private(set) var enableClipboard = true
    @Published private(set) var persistClipboard = false
    @Published private(set) var clipboardLimit = 40
    @Published private(set) var sensitiveClipboardAction = SensitiveClipboardAction.keepInMemory
    @Published private(set) var hideSensitiveClipboard = true
    /// How long a sensitive item stays in the history. 0 means until Cutout quits.
    @Published private(set) var sensitiveClipboardMinutes = 15
    @Published private(set) var clearSensitiveOnLock = true
    @Published private(set) var warnWhenSensitiveSkipped = true

    private var observer: AnyCancellable?

    init() {
        reload()
        observer = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload() }
    }

    private func reload() {
        let defaults = UserDefaults.standard
        func set<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<ClipboardSettings, T>, _ value: T) {
            if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
        }
        set(\.enableClipboard, defaults.object(forKey: "enableClipboard") as? Bool ?? true)
        set(\.persistClipboard, defaults.object(forKey: "persistClipboard") as? Bool ?? false)
        set(\.clipboardLimit, defaults.object(forKey: "clipboardLimit") as? Int ?? 40)
        set(\.sensitiveClipboardAction,
            SensitiveClipboardAction(rawValue: defaults.string(forKey: "sensitiveClipboardAction") ?? "") ?? .keepInMemory)
        set(\.hideSensitiveClipboard, defaults.object(forKey: "hideSensitiveClipboard") as? Bool ?? true)
        set(\.sensitiveClipboardMinutes, defaults.object(forKey: "sensitiveClipboardMinutes") as? Int ?? 15)
        set(\.clearSensitiveOnLock, defaults.object(forKey: "clearSensitiveOnLock") as? Bool ?? true)
        set(\.warnWhenSensitiveSkipped, defaults.object(forKey: "warnWhenSensitiveSkipped") as? Bool ?? true)
    }
}

@objc(CutoutClipboardAddon)
final class ClipboardAddon: NSObject, CutoutAddon {
    private var host: CutoutAddonHost?
    private var settings: ClipboardSettings?
    private var manager: ClipboardManager?
    private var cancellables = Set<AnyCancellable>()

    func start(host: CutoutAddonHost) {
        self.host = host
        let settings = ClipboardSettings()
        let manager = ClipboardManager(settings: settings)
        self.settings = settings
        self.manager = manager

        settings.$enableClipboard
            .removeDuplicates()
            .sink { enabled in if enabled { manager.start() } else { manager.stop() } }
            .store(in: &cancellables)

        manager.sensitiveSkipped
            .sink { [weak host, weak settings] in
                guard settings?.warnWhenSensitiveSkipped == true else { return }
                host?.showToast("warning")
            }
            .store(in: &cancellables)
    }

    func stop() {
        cancellables.removeAll()
        manager?.stop()
        manager = nil
    }

    func uninstall() {
        // The history is only the add-on's, so it goes with it.
        let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Cutout/clipboard.json")
        try? FileManager.default.removeItem(at: file)
    }

    func perform(action: String) {
        switch action {
        case "menu.pause", "quick.record": manager?.isPaused.toggle()
        case "testWarning": host?.showToast("warning")
        default: break
        }
    }

    func settingsState() -> [String: Any] {
        let enabled = settings?.enableClipboard ?? true
        let paused = manager?.isPaused ?? false
        return [
            "menu.pause.hidden": !enabled, "menu.pause.checked": paused,
            "quick.record.hidden": !enabled, "quick.record.on": !paused
        ]
    }

    func settingsPage() -> [[String: Any]] {
        let recording: [[String: Any]] = [["key": "enableClipboard", "equals": true]]
        let keeps: [[String: Any]] = [["key": "sensitiveClipboardAction", "notEquals": "doNotSave"]]
        let skips: [[String: Any]] = [["key": "sensitiveClipboardAction", "notEquals": "keepInMemory"]]

        return [
            [
                "title": "Clipboard",
                "items": [
                    ["type": "toggle", "key": "enableClipboard", "title": "Clipboard History", "default": true],
                    ["type": "stepper", "key": "clipboardLimit", "title": "History Limit",
                     "detail": "Pinned items don't count toward the limit.",
                     "min": 10, "max": 100, "step": 10, "default": 40, "unit": "Items", "enabledWhen": recording],
                    ["type": "toggle", "key": "persistClipboard", "title": "Save History Between Launches",
                     "default": false, "enabledWhen": recording]
                ],
                "footer": ["Saved history is stored unencrypted in your Library folder."]
            ],
            [
                "title": "Sensitive Information",
                "enabledWhen": recording,
                "items": [
                    ["type": "choice", "style": "menu", "key": "sensitiveClipboardAction", "title": "Sensitive Text",
                     "default": SensitiveClipboardAction.keepInMemory.rawValue,
                     "options": SensitiveClipboardAction.allCases.map { ["value": $0.rawValue, "title": $0.title] }],
                    ["type": "toggle", "key": "hideSensitiveClipboard", "title": "Hide Sensitive Text",
                     "default": true, "enabledWhen": keeps],
                    ["type": "choice", "style": "menu", "valueType": "int", "key": "sensitiveClipboardMinutes",
                     "title": "Forget Sensitive Text After", "default": "15", "enabledWhen": keeps,
                     "options": [["value": "0", "title": "Never"], ["value": "1", "title": "1 Minute"],
                                 ["value": "5", "title": "5 Minutes"], ["value": "15", "title": "15 Minutes"],
                                 ["value": "60", "title": "1 Hour"]]],
                    ["type": "toggle", "key": "clearSensitiveOnLock", "title": "Clear Sensitive Text When the Mac Locks",
                     "default": true, "enabledWhen": keeps],
                    ["type": "toggle", "key": "warnWhenSensitiveSkipped", "title": "Warn When Text Isn't Saved",
                     "default": true, "enabledWhen": skips]
                ],
                "footer": ["Sensitive text stays in memory and never reaches disk. Detection is a best guess."]
            ]
        ]
    }

    func contributions() -> [[String: Any]] {
        [
            // The page keeps the name it always had, so menus saved before this was an add-on still list it.
            ["slot": AddonContribution.tab, "id": "tab", "tabID": "clipboard", "title": "Clipboard",
             "symbol": "doc.on.clipboard.fill", "width": 560.0, "height": 316.0],
            ["slot": AddonContribution.toast, "id": "warning", "width": 420.0, "height": 82.0],
            ["slot": AddonContribution.menuItem, "id": "pause", "title": "Pause clipboard history"],
            ["slot": AddonContribution.quickToggle, "id": "record", "title": "Record clipboard", "symbol": "doc.on.clipboard"]
        ]
    }

    func view(for id: String) -> Any? {
        switch id {
        case "tab":
            guard let manager, let host else { return nil }
            return AnyView(ClipboardTabView(manager: manager, host: host))
        case "warning":
            return AnyView(ClipboardWarningToastView())
        default:
            return nil
        }
    }
}
