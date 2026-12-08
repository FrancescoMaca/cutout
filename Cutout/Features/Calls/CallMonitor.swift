import AppKit
import Combine
import ApplicationServices
import Contacts

/// A calling app that currently has the microphone open.
struct ActiveCall: Equatable {
    let appName: String
    let bundleID: String
    let isBrowser: Bool
    /// When Cutout first noticed it.
    let started: Date
    /// For browser calls, the meeting site found among the tabs.
    var meeting: BrowserMeeting?
    /// For FaceTime calls, the contact on the other end, if Cutout can tell.
    var person: CallPerson?

    var name: String { meeting?.service.name ?? appName }

    var status: String {
        if meeting != nil { return "On a call in \(appName)" }
        return isBrowser ? "Using the mic" : "On a call"
    }
}

struct CallPerson: Equatable {
    let name: String
    let photo: NSImage?
}

/// Apps can't ask each other about calls, so this treats "a calling app is using the microphone" as a call.
/// Only the apps listed here count, which keeps dictation and screen recorders from showing up.
@MainActor
final class CallMonitor: ObservableObject {
    @Published private(set) var call: ActiveCall?
    /// True when macOS won't let Cutout list the browser's tabs, so the meeting can't be named.
    @Published private(set) var needsAutomation = false
    /// True when macOS won't let Cutout read Contacts, so a FaceTime caller can't be shown.
    @Published private(set) var needsContacts = false

    private struct KnownApp {
        let bundleID: String
        /// Other process IDs that record on the app's behalf.
        var extraProcessIDs: [String] = []
        var isBrowser = false
    }

    private static let knownApps: [KnownApp] = [
        KnownApp(bundleID: "com.hnc.Discord"),
        KnownApp(bundleID: "com.hnc.DiscordPTB"),
        KnownApp(bundleID: "com.hnc.DiscordCanary"),
        KnownApp(bundleID: "us.zoom.xos"),
        KnownApp(bundleID: "com.microsoft.teams2"),
        KnownApp(bundleID: "com.microsoft.teams"),
        KnownApp(bundleID: "com.apple.FaceTime", extraProcessIDs: ["com.apple.avconferenced"]),
        KnownApp(bundleID: "com.tinyspeck.slackmacgap"),
        KnownApp(bundleID: "net.whatsapp.WhatsApp"),
        KnownApp(bundleID: "ru.keepcoder.Telegram"),
        KnownApp(bundleID: "org.telegram.desktop"),
        KnownApp(bundleID: "org.whispersystems.signal-desktop"),
        KnownApp(bundleID: "Cisco-Systems.Spark"),
        KnownApp(bundleID: "com.skype.skype"),
        KnownApp(bundleID: "com.google.Chrome", isBrowser: true),
        KnownApp(bundleID: "com.apple.Safari", extraProcessIDs: ["com.apple.WebKit.GPU"], isBrowser: true),
        KnownApp(bundleID: "company.thebrowser.Browser", isBrowser: true),
        KnownApp(bundleID: "com.microsoft.edgemac", isBrowser: true),
        KnownApp(bundleID: "com.brave.Browser", isBrowser: true),
        KnownApp(bundleID: "org.mozilla.firefox", extraProcessIDs: ["org.mozilla.plugincontainer"], isBrowser: true),
        KnownApp(bundleID: "app.zen-browser.zen", isBrowser: true)
    ]

    private var pollTask: Task<Void, Never>?
    private var candidate: String?
    private var missedChecks = 0
    private var namingTask: Task<Void, Never>?
    private var namesBrowserCalls = false
    private var meetingAppIcon: NSImage?
    private var identifyTask: Task<Void, Never>?
    private var showsCallerPhoto = false

    /// True while the call showing was made up on the Testing page. The microphone is ignored then.
    private(set) var isShowingTest = false

    /// Asked before ending a call whose app let go of the mic.
    var stillOnCall: ((ActiveCall) -> Bool)?

    func setNamesBrowserCalls(_ enabled: Bool) {
        namesBrowserCalls = enabled
        if enabled {
            startNaming()
        } else {
            stopNaming()
            needsAutomation = false
            meetingAppIcon = nil
            call?.meeting = nil
        }
    }

    func setShowsCallerPhoto(_ enabled: Bool) {
        showsCallerPhoto = enabled
        if enabled {
            startIdentifying()
        } else {
            stopIdentifying()
            call?.person = nil
        }
    }

    /// During a FaceTime call, looks for the name on the call panel until it finds one contact.
    /// The panel may be hidden or still connecting at first, so it keeps looking.
    private func startIdentifying() {
        stopIdentifying()
        guard showsCallerPhoto, let current = call, current.bundleID == "com.apple.FaceTime",
              current.person == nil else { return }
        let started = current.started

        identifyTask = Task { [weak self] in
            if CallerNames.access == .notDetermined {
                await CallerNames.requestAccess()
            }
            guard !Task.isCancelled else { return }
            guard CallerNames.access == .authorized else {
                self?.needsContacts = true
                return
            }
            let names = await Task.detached(priority: .utility) { CallerNames.load() }.value
            var looks = 0

            while !Task.isCancelled {
                // Accessibility may be granted partway through.
                if AXIsProcessTrusted() {
                    let targets = CallWindowReader.targets()
                    // Only filled in while the troubleshooting log is on.
                    let floating = UserDefaults.standard.bool(forKey: CallWindowReader.logKey)
                        ? CallWindowReader.floatingSummary() : nil
                    let found = await Task.detached(priority: .utility) {
                        Self.findCaller(in: targets, names: names, floating: floating)
                    }.value
                    guard !Task.isCancelled, let self, self.call?.started == started else { return }

                    if let found {
                        let photo = found.photo.flatMap { NSImage(data: $0) }
                        self.call?.person = CallPerson(name: found.name, photo: photo)
                        return
                    }
                }

                looks += 1
                try? await Task.sleep(for: .seconds(looks < 10 ? 2 : 5))
            }
        }
    }

    /// Panels that name different people cancel out, since there's no telling which is right.
    private nonisolated static func findCaller(in targets: [CallWindowReader.Target], names: CallerNames,
                                               floating: String?) -> (name: String, photo: Data?)? {
        let read = targets.map { ($0, CallWindowReader.windows(of: $0)) }
        if let floating { CallWindowReader.log(read, floating: floating, names: names) }

        let matches = read.flatMap { $0.1 }.flatMap { CallWindowReader.callers(in: $0, names: names) }
        guard let people = matches.first, let person = people.first,
              matches.allSatisfy({ $0.first?.name == person.name }) else { return nil }
        return (person.name, CallerNames.photo(of: people))
    }

    private func stopIdentifying() {
        identifyTask?.cancel()
        identifyTask = nil
        needsContacts = false
    }

    func openContactsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts") {
            NSWorkspace.shared.open(url)
        }
    }

    /// While a browser has the mic, looks for the meeting tab. It keeps looking, since the meeting
    /// page may load after the mic opens.
    private func startNaming() {
        stopNaming()
        guard namesBrowserCalls, let current = call, current.isBrowser,
              BrowserTabReader.canRead(current.bundleID) else { return }
        let bundleID = current.bundleID

        namingTask = Task { [weak self] in
            while !Task.isCancelled {
                let outcome = await BrowserTabReader.findMeeting(in: bundleID)
                guard !Task.isCancelled, let self, self.call?.bundleID == bundleID else { return }

                switch outcome {
                case .meeting(let found):
                    self.needsAutomation = false
                    // A meeting already found is kept if a later look comes up empty.
                    if let found, found != self.call?.meeting {
                        self.meetingAppIcon = Self.appIcon(for: found.service)
                        self.call?.meeting = found
                    }
                case .denied:
                    self.needsAutomation = true
                    return
                case .failed:
                    break
                }

                try? await Task.sleep(for: .seconds(self.call?.meeting == nil ? 4 : 15))
            }
        }
    }

    private func stopNaming() {
        namingTask?.cancel()
        namingTask = nil
    }

    private static func appIcon(for service: BrowserMeeting.Service) -> NSImage? {
        service.appBundleIDs.lazy
            .compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .first
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    func openAutomationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    func start() {
        guard pollTask == nil else { return }

        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                let processes = await Task.detached(priority: .utility) { MicrophoneUsage.activeProcesses() }.value
                guard !Task.isCancelled else { return }
                self?.update(with: processes)
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        candidate = nil
        missedChecks = 0
        endCall()
    }

    /// Shows a made-up call that has already been going for `elapsed` seconds.
    func showTest(appName: String, elapsed: TimeInterval) {
        endCall()
        candidate = nil
        missedChecks = 0
        isShowingTest = true
        call = ActiveCall(appName: appName, bundleID: "com.swondi.cutout.test-call", isBrowser: false,
                          started: Date().addingTimeInterval(-elapsed))
    }

    func endTest() {
        guard isShowingTest else { return }
        endCall()
    }

    private func endCall() {
        isShowingTest = false
        stopNaming()
        stopIdentifying()
        meetingAppIcon = nil
        call = nil
    }

    func openApp() {
        guard let bundleID = call?.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The calling app's icon. For a named browser call it's the service's own app, if installed.
    var icon: NSImage? {
        if call?.meeting != nil { return meetingAppIcon }
        guard let bundleID = call?.bundleID else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.icon
    }

    private func update(with processes: [MicrophoneUsage.Process]) {
        guard !isShowingTest else { return }

        let active = Self.knownApps.filter { app in
            processes.contains { Self.process($0, belongsTo: app) }
        }

        if let current = call {
            if active.contains(where: { $0.bundleID == current.bundleID }) || stillOnCall?(current) == true {
                missedChecks = 0
            } else {
                // Apps briefly close the mic when switching devices or reconnecting.
                missedChecks += 1
                if missedChecks >= 3 {
                    endCall()
                    missedChecks = 0
                }
            }
            return
        }

        // A browser or shared helper only counts while its app is actually open.
        guard let app = active.first(where: {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0.bundleID).isEmpty
        }) else {
            candidate = nil
            return
        }

        // Two checks in a row, so a quick mic test doesn't count.
        guard candidate == app.bundleID else {
            candidate = app.bundleID
            return
        }

        candidate = nil
        let name = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
            .first?.localizedName ?? "Call"
        call = ActiveCall(appName: name, bundleID: app.bundleID, isBrowser: app.isBrowser, started: Date())
        startNaming()
        startIdentifying()
    }

    private static func process(_ process: MicrophoneUsage.Process, belongsTo app: KnownApp) -> Bool {
        if process.hostBundleID == app.bundleID { return true }
        return ([app.bundleID] + app.extraProcessIDs).contains { identifier in
            process.bundleID == identifier || process.bundleID.hasPrefix(identifier + ".")
        }
    }
}
