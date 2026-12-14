import AppKit
import ApplicationServices

/// A notification read from a banner on screen. It is only ever held in memory.
nonisolated struct NotificationAction: Equatable, Sendable, Hashable {
    /// What macOS calls it, which is what it is asked for by.
    let name: String
    /// What the button says.
    let title: String

    /// Dismissing is done by pulling the notification away, so it doesn't get a button.
    var isDismissal: Bool {
        ["close", "clear", "clear all", "dismiss"].contains(title.lowercased())
    }
}

nonisolated struct IslandNotification: Identifiable, Equatable, Sendable {
    var actions: [NotificationAction] = []
    /// A button that only opens the notification, so ignoring it loses nothing. Anything else,
    /// such as "Later" or "Restart", is a question that waits for an answer.
    var needsAnswer: Bool {
        actions.contains { !$0.isDismissal && $0.title.lowercased() != "show details" }
    }
    let id: String
    let appName: String
    let title: String
    let subtitle: String
    let body: String
    let isFromPhone: Bool
}

/// Reads the banners macOS shows, through the Accessibility API. Apple offers no API for other apps'
/// notifications and does not document this layout, so a macOS update can break it.
/// Everything except `init` runs on the private queue.
nonisolated final class NotificationReader: @unchecked Sendable {
    private static let bannerSubroles: Set<String> = [
        "AXNotificationCenterBanner", "AXNotificationCenterAlert",
        "AXNotificationCenterBannerStack", "AXNotificationCenterAlertStack"
    ]
    /// How far down a banner window is moved to take it off every screen. A fixed distance means
    /// a window left there, say after a crash, can be recognised and put back.
    private static let hiddenOffset: CGFloat = 20_000
    /// The history list in the open Notification Center sidebar. Those are old notifications.
    private static let historyIdentifier = "AXNotificationListItems"

    private let queue = DispatchQueue(label: "com.swondi.cutout.notifications", qos: .utility)
    private let onNotification: @Sendable (IslandNotification) -> Void
    private let onHidingFailed: @Sendable () -> Void

    private var timer: DispatchSourceTimer?
    private var seen = Set<String>()
    private var visible: [String: AXUIElement] = [:]
    private var hasBaseline = false

    private var isHiding = false
    /// Banners the island was given. Only those may be hidden.
    private var delivered = Set<String>()
    private var hiddenWindows: [AXUIElement] = []
    private var emptyScans: [(window: AXUIElement, count: Int)] = []
    private var failedMoves = 0
    private var isEventScanPending = false
    private var observer: AXObserver?
    private var observedProcess: pid_t = 0

    init(onNotification: @escaping @Sendable (IslandNotification) -> Void,
         onHidingFailed: @escaping @Sendable () -> Void) {
        self.onNotification = onNotification
        self.onHidingFailed = onHidingFailed
    }

    func start() {
        queue.async { [self] in
            guard timer == nil else { return }
            hasBaseline = false

            // Banners stay up for about five seconds, so checking this often catches them quickly.
            let source = DispatchSource.makeTimerSource(queue: queue)
            source.schedule(deadline: .now(), repeating: checkInterval, leeway: .milliseconds(50))
            source.setEventHandler { [weak self] in self?.scan() }
            source.resume()
            timer = source
        }
    }

    private var checkInterval: DispatchTimeInterval {
        .milliseconds(isHiding ? 250 : 400)
    }

    /// Waits until finished, so windows are back in place even when the app is quitting.
    func stop() {
        queue.sync { [self] in
            timer?.cancel()
            timer = nil
            restoreAll()
            stopObserving()
            seen = []
            delivered = []
            visible = [:]
        }
    }

    func setHiding(_ hides: Bool) {
        queue.async { [self] in
            guard isHiding != hides else { return }
            isHiding = hides
            failedMoves = 0
            // Checking more often means less of the banner is seen before it moves.
            timer?.schedule(deadline: .now(), repeating: checkInterval, leeway: .milliseconds(50))
            if !hides {
                restoreAll()
                stopObserving()
            }
        }
    }

    /// Clicks the banner if it is still on screen, which opens the exact message or item.
    func press(_ id: String, completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            let pressed = visible[id].map { AXUIElementPerformAction($0, kAXPressAction as CFString) == .success } ?? false
            completion(pressed)
        }
    }

    /// Does one of the notification's own buttons, such as "Later" on a software update.
    func perform(_ action: NotificationAction, on id: String, completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            let done = visible[id].map { AXUIElementPerformAction($0, action.name as CFString) == .success } ?? false
            completion(done)
        }
    }

    /// Hands a notification back to macOS, which shows its own banner for it again. Used for ones
    /// that wait for an answer once the island has stopped showing them.
    func release(_ id: String) {
        queue.async { [self] in
            delivered.remove(id)
        }
    }

    /// What one Notification Center window is showing.
    private struct WindowContents {
        var banners: [(IslandNotification, AXUIElement)] = []
        var hasAlert = false
        var hasHistory = false
    }

    private func scan() {
        guard timer != nil, let center = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else { return }

        let application = AXUIElementCreateApplication(center.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.5)
        if isHiding { observe(application, process: center.processIdentifier) }

        var windows: [(AXUIElement, WindowContents)] = []
        var budget = 500
        for window in children(of: application, attribute: kAXWindowsAttribute) {
            var contents = WindowContents()
            collect(window, depth: 0, budget: &budget, into: &contents)
            windows.append((window, contents))
        }

        let found = windows.flatMap { $0.1.banners }
        visible = Dictionary(found.map { ($0.0.id, $0.1) }, uniquingKeysWith: { first, _ in first })
        let fresh = found.map { $0.0 }.filter { !seen.contains($0.id) }

        if seen.count > 500 {
            seen = Set(visible.keys)
            delivered.formIntersection(seen)
        }
        fresh.forEach { seen.insert($0.id) }

        // Whatever is already on screen at launch is old. So is a large batch arriving all at once.
        if hasBaseline && fresh.count <= 3 {
            if UserDefaults.standard.bool(forKey: Self.logKey) {
                fresh.compactMap { visible[$0.id] }.forEach(logStructure)
            }
            fresh.forEach {
                delivered.insert($0.id)
                onNotification($0)
            }
        }
        hasBaseline = true

        // Hidden windows that have since closed don't need tracking.
        hiddenWindows.removeAll { hidden in !windows.contains { CFEqual($0.0, hidden) } }
        emptyScans.removeAll { entry in !windows.contains { CFEqual($0.0, entry.window) } }

        for (window, contents) in windows {
            place(window, showing: contents)
        }
    }

    private func collect(_ element: AXUIElement, depth: Int, budget: inout Int,
                         into contents: inout WindowContents) {
        guard depth <= 8, budget > 0 else { return }
        budget -= 1

        if string(element, kAXIdentifierAttribute) == Self.historyIdentifier {
            contents.hasHistory = true
            return
        }

        if let subrole = string(element, kAXSubroleAttribute), Self.bannerSubroles.contains(subrole) {
            if subrole.contains("Alert") { contents.hasAlert = true }
            if let notification = read(element) {
                contents.banners.append((notification, element))
            }
            return
        }

        for child in children(of: element, attribute: kAXChildrenAttribute) {
            collect(child, depth: depth + 1, budget: &budget, into: &contents)
        }
    }

    // MARK: - Hiding banners

    /// Moves a window off screen while it only holds banners the island has, and puts it back otherwise.
    /// Alerts wait for an answer and the Notification Center list is something you opened, so both stay.
    private func place(_ window: AXUIElement, showing contents: WindowContents) {
        guard let position = position(of: window) else { return }
        let isAway = position.y > Self.hiddenOffset / 2
        // An alert is hidden like a banner, as the island offers its buttons. If the island lets it go
        // unanswered, it is released and comes back.
        let mustShow = !isHiding || contents.hasHistory

        if !mustShow && !contents.banners.isEmpty {
            emptyScans.removeAll { CFEqual($0.window, window) }
            guard contents.banners.allSatisfy({ delivered.contains($0.0.id) }) else {
                if isAway { restore(window) }
                return
            }
            if !isAway { hide(window, from: position) }
        } else if isAway {
            // A banner can leave the list while it is still sliding out, so wait a moment.
            let count = (emptyScans.first { CFEqual($0.window, window) }?.count ?? 0) + 1
            emptyScans.removeAll { CFEqual($0.window, window) }
            if mustShow || count >= 4 {
                restore(window)
            } else {
                emptyScans.append((window, count))
            }
        }
    }

    private func hide(_ window: AXUIElement, from position: CGPoint) {
        guard failedMoves < 3 else { return }

        let target = CGPoint(x: position.x, y: position.y + Self.hiddenOffset)
        move(window, to: target)

        // macOS may refuse or only partly allow the move, so check where things ended up.
        let landed = self.position(of: window).map { $0.y > Self.hiddenOffset / 2 } ?? false
        if landed {
            failedMoves = 0
            if !hiddenWindows.contains(where: { CFEqual($0, window) }) { hiddenWindows.append(window) }
        } else {
            move(window, to: position)
            failedMoves += 1
            if failedMoves == 3 { onHidingFailed() }
        }
    }

    private func restore(_ window: AXUIElement) {
        if let position = position(of: window), position.y > Self.hiddenOffset / 2 {
            move(window, to: CGPoint(x: position.x, y: position.y - Self.hiddenOffset))
        }
        hiddenWindows.removeAll { CFEqual($0, window) }
        emptyScans.removeAll { CFEqual($0.window, window) }
    }

    private func restoreAll() {
        hiddenWindows.forEach(restore)
    }

    private func position(of element: AXUIElement) -> CGPoint? {
        var point = CGPoint.zero
        guard let value = axValue(element, kAXPositionAttribute),
              AXValueGetValue(value, .cgPoint, &point) else { return nil }
        return point
    }

    private func axValue(_ element: AXUIElement, _ attribute: String) -> AXValue? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    private func move(_ window: AXUIElement, to point: CGPoint) {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
    }

    // MARK: - Reacting quickly

    /// Asks to be told when something new appears, so a banner can move before the next timed check.
    /// If macOS doesn't send these, the timer still catches it.
    private func observe(_ application: AXUIElement, process: pid_t) {
        guard observer == nil || observedProcess != process else { return }
        stopObserving()

        let callback: AXObserverCallback = { _, _, _, context in
            guard let context else { return }
            Unmanaged<NotificationReader>.fromOpaque(context).takeUnretainedValue().somethingAppeared()
        }
        var created: AXObserver?
        guard AXObserverCreate(process, callback, &created) == .success, let created else { return }

        // stop() removes the observer before the reader can be released.
        let context = Unmanaged.passUnretained(self).toOpaque()
        AXObserverAddNotification(created, application, kAXWindowCreatedNotification as CFString, context)
        AXObserverAddNotification(created, application, kAXCreatedNotification as CFString, context)
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)

        observer = created
        observedProcess = process
    }

    private func stopObserving() {
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        observedProcess = 0
    }

    private func somethingAppeared() {
        queue.async { [weak self] in
            guard let self, !self.isEventScanPending else { return }
            self.isEventScanPending = true
            self.scan()
            // The banner's text can arrive a moment after the window does.
            self.queue.asyncAfter(deadline: .now() + .milliseconds(90)) { [weak self] in
                self?.isEventScanPending = false
                self?.scan()
            }
        }
    }

    private func read(_ banner: AXUIElement) -> IslandNotification? {
        var texts: [String: String] = [:]
        for child in children(of: banner, attribute: kAXChildrenAttribute) {
            if let key = string(child, kAXIdentifierAttribute), let value = string(child, kAXValueAttribute) {
                texts[key] = value
            }
        }

        // The app's name has no element of its own. It leads the banner's spoken description.
        let description = string(banner, kAXDescriptionAttribute) ?? ""
        let appName = NotificationDevice.appName(fromDescription: description)

        let title = texts["title"] ?? ""
        let subtitle = texts["subtitle"] ?? ""
        let body = texts["body"] ?? ""
        guard !(appName.isEmpty && title.isEmpty && body.isEmpty) else { return nil }

        let identifier = string(banner, kAXIdentifierAttribute) ?? ""
        return IslandNotification(
            // Only an alert's buttons do their job on their own. A banner's, such as Reply, would
            // only open something on the macOS banner, which is hidden.
            actions: actions(of: banner).filter { ((string(banner, kAXSubroleAttribute) ?? "").contains("Alert") && $0.title.lowercased() != "settings") || $0.isDismissal },
            id: [identifier, title, subtitle, body].joined(separator: "|"),
            appName: appName,
            title: title,
            subtitle: subtitle,
            body: body,
            isFromPhone: NotificationDevice.isFromPhone(
                labels: labels(in: banner), messageTexts: [title, subtitle, body]
            )
        )
    }

    /// The buttons a notification has. macOS lists them as actions named like "Name:Later" followed
    /// by a target and a selector, apart from its own such as AXPress.
    private func actions(of element: AXUIElement) -> [NotificationAction] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success, let names = names as? [String] else { return [] }
        var found: [NotificationAction] = []
        for name in names where name.hasPrefix("Name:") {
            let first = name.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? name
            let title = String(first.dropFirst("Name:".count)).trimmingCharacters(in: .whitespaces)
            let action = NotificationAction(name: name, title: title)
            if !title.isEmpty, !found.contains(action) { found.append(action) }
        }
        return found
    }

    private static let labelAttributes = [
        kAXDescriptionAttribute, "AXAttributedDescription", kAXValueAttribute, kAXTitleAttribute,
        kAXHelpAttribute, kAXRoleDescriptionAttribute, kAXValueDescriptionAttribute
    ]
    /// The elements holding what the sender wrote.
    private static let messageIdentifiers: Set<String> = ["title", "subtitle", "body"]

    /// Everything the banner says about itself, apart from the message.
    private func labels(in element: AXUIElement, depth: Int = 0) -> [String] {
        if let identifier = string(element, kAXIdentifierAttribute), Self.messageIdentifiers.contains(identifier) {
            return []
        }
        var found = Self.labelAttributes.compactMap { text(element, $0) }
        if depth < 3 {
            found += children(of: element, attribute: kAXChildrenAttribute)
                .flatMap { labels(in: $0, depth: depth + 1) }
        }
        return found
    }

    // MARK: - Troubleshooting

    /// Off unless switched on in Terminal. See the README.
    private static let logKey = "logNotificationBanners"

    /// Writes down how a banner is put together, with the message replaced by placeholders.
    private func logStructure(of banner: AXUIElement) {
        var message: [(text: String, placeholder: String)] = []
        for child in children(of: banner, attribute: kAXChildrenAttribute) {
            if let key = string(child, kAXIdentifierAttribute), Self.messageIdentifiers.contains(key),
               let value = string(child, kAXValueAttribute), !value.isEmpty {
                message.append((value, "<\(key)>"))
            }
        }
        message.sort { $0.text.count > $1.text.count }

        var lines: [String] = []
        func describe(_ element: AXUIElement, depth: Int) {
            let identifier = string(element, kAXIdentifierAttribute) ?? ""
            var parts = [string(element, kAXRoleAttribute) ?? "?", string(element, kAXSubroleAttribute) ?? ""]
            if !identifier.isEmpty { parts.append("id=\(identifier)") }
            if !Self.messageIdentifiers.contains(identifier) {
                for attribute in Self.labelAttributes {
                    guard var value = text(element, attribute), !value.isEmpty else { continue }
                    for entry in message {
                        value = value.replacingOccurrences(of: entry.text, with: entry.placeholder)
                    }
                    parts.append("\(attribute)=\"\(value)\"")
                }
            }
            lines.append(String(repeating: "  ", count: depth) + parts.joined(separator: " "))
            guard depth < 3 else { return }
            children(of: element, attribute: kAXChildrenAttribute).forEach { describe($0, depth: depth + 1) }
        }
        describe(banner, depth: 0)
        var names: CFArray?
        if AXUIElementCopyActionNames(banner, &names) == .success, let names = names as? [String] {
            lines.append("actions: " + names.map { $0.replacingOccurrences(of: "\n", with: " | ") }.joined(separator: "; "))
        }

        let folder = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Logs/Cutout")
        let file = folder.appendingPathComponent("banners.txt")
        let entry = Data((lines.joined(separator: "\n") + "\n\n").utf8)

        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: entry)
        } else {
            try? entry.write(to: file)
        }
    }

    private func text(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return (value as? String) ?? (value as? NSAttributedString)?.string
    }

    private func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func children(of element: AXUIElement, attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return [] }
        return value as? [AXUIElement] ?? []
    }
}
