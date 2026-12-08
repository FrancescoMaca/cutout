//
//  CallWindowReader.swift
//  Cutout
//

import AppKit
import ApplicationServices

/// Finds the floating FaceTime call panel through Accessibility, to see who the call is with.
/// Apple has no API for this, and doesn't say which process draws the panel or how it's built.
/// So it is recognised by what it shows: "FaceTime" with a running call timer.
nonisolated enum CallWindowReader {
    nonisolated struct Target: Sendable {
        let processID: pid_t
        /// The bundle identifier, or the process name for something that isn't an app.
        let name: String
    }

    /// An element and what's inside it.
    nonisolated struct Node: Sendable {
        let role: String
        let identifier: String
        let attributes: [String]
        let texts: [String]
        let children: [Node]

        var allTexts: [String] { texts + children.flatMap { $0.allTexts } }
    }

    /// Apple's calling apps, and the system processes that put panels on screen.
    @MainActor
    static func targets() -> [Target] {
        var found: [pid_t: String] = [:]

        for app in NSWorkspace.shared.runningApplications {
            guard let bundleID = app.bundleIdentifier else { continue }
            if isLikelyHost(bundleID) { found[app.processIdentifier] = bundleID }
        }

        // Whatever else of Apple's has a window floating above the normal ones right now.
        for window in floatingWindows() where found[window.processID] == nil {
            let app = NSRunningApplication(processIdentifier: window.processID)
            if let bundleID = app?.bundleIdentifier {
                if bundleID.hasPrefix("com.apple.") && bundleID != "com.apple.dock" {
                    found[window.processID] = bundleID
                }
            } else if isLikelyHost(window.owner) {
                found[window.processID] = window.owner
            }
        }

        return found.map { Target(processID: $0.key, name: $0.value) }
    }

    private static func isLikelyHost(_ name: String) -> Bool {
        let lowered = name.lowercased()
        if lowered == "com.apple.notificationcenterui" || lowered == "com.apple.controlcenter" { return true }
        return ["facetime", "callservices", "telephony", "incall", "com.apple.mobilephone"]
            .contains { lowered.contains($0) }
    }

    /// Owner names and positions don't need screen recording access. Titles and pictures aren't read.
    private static func floatingWindows() -> [(processID: pid_t, owner: String, layer: Int)] {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { window -> (processID: pid_t, owner: String, layer: Int)? in
            guard let processID = window[kCGWindowOwnerPID as String] as? Int,
                  let layer = window[kCGWindowLayer as String] as? Int, layer > 0 else { return nil }
            return (pid_t(processID), window[kCGWindowOwnerName as String] as? String ?? "?", layer)
        }
    }

    static func windows(of target: Target) -> [Node] {
        let app = AXUIElementCreateApplication(target.processID)
        AXUIElementSetMessagingTimeout(app, 0.4)

        var roots = elements(app, kAXWindowsAttribute)
        // Some panels aren't listed as windows, only as parts of the app.
        for child in elements(app, kAXChildrenAttribute) where string(child, kAXRoleAttribute) != "AXMenuBar" {
            if !roots.contains(where: { CFEqual($0, child) }) { roots.append(child) }
        }

        return roots.map { root in
            var budget = 600
            return read(root, depth: 0, budget: &budget)
        }
    }

    private static let textAttributes = [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute]

    private static func read(_ element: AXUIElement, depth: Int, budget: inout Int) -> Node {
        var attributes: [String] = []
        var texts: [String] = []
        for attribute in textAttributes {
            guard let value = string(element, attribute), !value.isEmpty else { continue }
            attributes.append(attribute)
            texts.append(value)
        }

        var children: [Node] = []
        if depth < 18 {
            for child in elements(element, kAXChildrenAttribute) where budget > 0 {
                budget -= 1
                children.append(read(child, depth: depth + 1, budget: &budget))
            }
        }

        return Node(role: string(element, kAXRoleAttribute) ?? "?",
                    identifier: string(element, kAXIdentifierAttribute) ?? "",
                    attributes: attributes, texts: texts, children: children)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? String) ?? (value as? NSAttributedString)?.string
    }

    private static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }

    // MARK: - Finding the call

    /// A length of time such as 47:13 or 1:28:28. A time of day with AM or PM doesn't count.
    private static let timer = #"(?<![\d:])(\d{1,2}:)?\d{1,2}:\d{2}(?![\d:])(?!\s*[AaPp]\.?[Mm])"#
    /// How far above the "FaceTime" and timer the name may sit. Any higher and it could come
    /// from something else, such as another notification.
    private static let reach = 2

    private static func showsCall(_ texts: [String]) -> Bool {
        texts.contains { $0.localizedCaseInsensitiveContains("FaceTime") }
            && texts.contains { $0.range(of: timer, options: .regularExpression) != nil }
    }

    /// Everyone named on a call panel inside this window.
    static func callers(in window: Node, names: CallerNames) -> [[CallerNames.Person]] {
        var found: [[CallerNames.Person]] = []

        /// Returns how many levels above the smallest call panel this element is, if it holds one.
        func search(_ node: Node) -> (height: Int, isNamed: Bool)? {
            let inside = node.children.compactMap(search)
            let texts = node.allTexts
            guard showsCall(texts) else { return nil }

            if inside.contains(where: { $0.isNamed }) { return (0, true) }
            let height = inside.map { $0.height + 1 }.min() ?? 0
            guard height <= reach, let people = names.match(texts) else { return (height, false) }
            found.append(people)
            return (height, true)
        }

        _ = search(window)
        return found
    }

    // MARK: - Troubleshooting

    /// Off unless switched on in Terminal. See the README.
    static let logKey = "logCallWindows"

    /// Writes down which processes were read, and how any window mentioning FaceTime is put
    /// together. Window text is swapped for placeholders.
    @MainActor
    static func floatingSummary() -> String {
        let owners = floatingWindows().map { "\($0.owner) (layer \($0.layer))" }
        return Set(owners).sorted().joined(separator: ", ")
    }

    static func log(_ read: [(Target, [Node])], floating: String, names: CallerNames) {
        var lines = ["Floating windows on screen: \(floating)", ""]

        for (target, windows) in read {
            lines.append("\(target.name): \(windows.count) windows")
            for (index, window) in windows.enumerated() {
                let texts = window.allTexts
                guard texts.contains(where: { $0.localizedCaseInsensitiveContains("FaceTime") }) else { continue }
                let panel = showsCall(texts) ? "has a call timer" : "no call timer"
                let people = callers(in: window, names: names).count
                lines.append("  window \(index + 1): \(panel), \(people) named")
                describe(window, depth: 2, names: names, into: &lines)
            }
        }

        let folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/Cutout")
        let file = folder.appendingPathComponent("calls.txt")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Only the latest look is kept.
        try? Data((lines.joined(separator: "\n") + "\n").utf8).write(to: file)
    }

    private static func describe(_ node: Node, depth: Int, names: CallerNames, into lines: inout [String]) {
        var parts = [node.role]
        // Identifiers are usually code names. Any that could hold an address or number are hidden.
        if !node.identifier.isEmpty {
            let isPrivate = node.identifier.range(of: #"@|\d{5}"#, options: .regularExpression) != nil
                || names.recognises(node.identifier)
            parts.append("id=\(isPrivate ? "<hidden>" : node.identifier)")
        }
        for (attribute, text) in zip(node.attributes, node.texts) {
            var notes: [String] = []
            if names.recognises(text) { notes.append("a contact name") }
            if text.localizedCaseInsensitiveContains("FaceTime") { notes.append("FaceTime") }
            if text.range(of: timer, options: .regularExpression) != nil { notes.append("a timer") }
            let holds = notes.isEmpty ? "" : " with \(notes.joined(separator: ", "))"
            parts.append("\(attribute)=<\(text.count) characters\(holds)>")
        }
        lines.append(String(repeating: "  ", count: depth) + parts.joined(separator: " "))
        for child in node.children {
            describe(child, depth: depth + 1, names: names, into: &lines)
        }
    }
}
