import AppKit
import ApplicationServices
import Combine

/// Passes on-screen notifications to the island, and can hide the banners macOS shows for them.
@MainActor
final class NotificationMirror: ObservableObject {
    /// True while the feature is on but Accessibility access is missing.
    @Published private(set) var needsPermission = false

    /// True when macOS refused to move a banner out of the way.
    @Published private(set) var hidingFailed = false

    /// Icons fetched for iPhone apps that aren't on this Mac. Kept only until Cutout quits.
    @Published private var phoneAppIcons: [String: NSImage] = [:]
    /// Names already searched for, so each is only sent once.
    private var searchedAppNames = Set<String>()
    private var fetchesPhoneAppIcons = false

    let received = PassthroughSubject<IslandNotification, Never>()

    private var reader: NotificationReader?
    private var continuation: AsyncStream<IslandNotification>.Continuation?
    private var permissionTask: Task<Void, Never>?
    private var hasPrompted = false
    private var icons: [String: NSImage] = [:]

    private var hidesBanners = false
    private var islandCanShow = true

    func setFetchesPhoneAppIcons(_ fetches: Bool) {
        fetchesPhoneAppIcons = fetches
        if !fetches {
            phoneAppIcons = [:]
            searchedAppNames = []
        }
    }

    /// The App Store icon of an iPhone notification's app, once it has arrived.
    func phoneAppIcon(for notification: IslandNotification) -> NSImage? {
        notification.isFromPhone ? phoneAppIcons[notification.appName] : nil
    }

    /// Also asked for by a popup that is showing without the icon, in case the first try was missed.
    func fetchPhoneAppIcon(for notification: IslandNotification) {
        let name = notification.appName
        guard fetchesPhoneAppIcons, notification.isFromPhone, !name.isEmpty,
              icon(for: name) == nil, !searchedAppNames.contains(name) else { return }
        searchedAppNames.insert(name)

        Task { [weak self] in
            let outcome = await PhoneAppIconSearch.icon(forAppNamed: name)
            // It may have been switched off while the search was running.
            guard let self, self.fetchesPhoneAppIcons else { return }

            switch outcome {
            case .found(let data): self.phoneAppIcons[name] = NSImage(data: data)
            case .noMatch: break
            case .failed: self.searchedAppNames.remove(name)
            }
        }
    }

    func setHidesBanners(_ hides: Bool) {
        hidesBanners = hides
        hidingFailed = false
        updateHiding()
    }

    /// While the island is open it shows no popups, so the macOS banner has to stay visible.
    func setIslandCanShow(_ canShow: Bool) {
        guard islandCanShow != canShow else { return }
        islandCanShow = canShow
        updateHiding()
    }

    private func updateHiding() {
        reader?.setHiding(hidesBanners && islandCanShow)
    }

    func start() {
        guard reader == nil, permissionTask == nil else { return }

        if AXIsProcessTrusted() {
            beginReading()
            return
        }

        needsPermission = true
        if !hasPrompted {
            hasPrompted = true
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }

        // macOS does not say when access is granted, so check back until it is.
        permissionTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                if AXIsProcessTrusted() {
                    self?.beginReading()
                    return
                }
            }
        }
    }

    func stop() {
        permissionTask?.cancel()
        permissionTask = nil
        reader?.stop()
        reader = nil
        continuation?.finish()
        continuation = nil
        needsPermission = false
    }

    private func beginReading() {
        permissionTask = nil
        needsPermission = false

        let (stream, continuation) = AsyncStream.makeStream(of: IslandNotification.self)
        let newReader = NotificationReader(
            onNotification: { notification in
                continuation.yield(notification)
            },
            onHidingFailed: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.hidingFailed = true
                }
            }
        )
        reader = newReader
        self.continuation = continuation
        updateHiding()
        newReader.start()

        // The stream ends when stop() finishes it.
        Task { [weak self] in
            for await notification in stream {
                self?.fetchPhoneAppIcon(for: notification)
                self?.received.send(notification)
            }
        }
    }

    /// Opens the notification itself while its banner is up, and otherwise the app that sent it.
    func open(_ notification: IslandNotification) {
        guard let reader else { return }
        let appName = notification.appName
        let isFromPhone = notification.isFromPhone
        reader.press(notification.id) { pressed in
            guard !pressed else { return }
            Task { @MainActor in
                // A Mac app with the same name wouldn't have the iPhone's notification.
                if isFromPhone {
                    NotificationMirror.openPhoneMirroring()
                } else {
                    NotificationMirror.activateApp(named: appName)
                }
            }
        }
    }

    /// Presses one of the notification's own buttons while its banner is still there.
    func perform(_ action: NotificationAction, on notification: IslandNotification) {
        reader?.perform(action, on: notification.id) { _ in }
    }

    /// Pulling the popup away: the notification is dismissed too, if it has a way to.
    func dismiss(_ notification: IslandNotification) {
        if let close = notification.actions.first(where: \.isDismissal) {
            reader?.perform(close, on: notification.id) { _ in }
        }
    }

    /// The island is done with it. If it still waits for an answer, macOS shows it again.
    func release(_ notification: IslandNotification) {
        guard notification.needsAnswer else { return }
        reader?.release(notification.id)
    }

    private static func openPhoneMirroring() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.ScreenContinuity")
        else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The banner only gives the app's display name, so the icon is looked up from that.
    func icon(for appName: String) -> NSImage? {
        if let cached = icons[appName] { return cached }

        let running = NSWorkspace.shared.runningApplications.first { $0.localizedName == appName }
        let image = running?.icon
            ?? Self.applicationURL(named: appName).map { NSWorkspace.shared.icon(forFile: $0.path) }

        if let image { icons[appName] = image }
        return image
    }

    private static func activateApp(named name: String) {
        if let url = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == name })?.bundleURL
            ?? applicationURL(named: name) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private static func applicationURL(named name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/") else { return nil }
        return ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
            .map { URL(fileURLWithPath: $0).appendingPathComponent("\(name).app") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
