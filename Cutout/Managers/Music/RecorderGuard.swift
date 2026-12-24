import AppKit

/// Screen and audio recorders don't get along with Cutout's audio taps: the app's sound is
/// moved to a device of Cutout's own and played again, so a recording can pick it up twice or
/// not at all. While one of these is open, Cutout leaves audio alone.
@MainActor
enum RecorderGuard {
    static let bundleIDs: Set<String> = [
        "com.obsproject.obs-studio",
        "com.telestream.screenflow10",
        "com.telestream.screenflow11",
        "com.blackmagic-design.DaVinciResolveLite",
        "com.rogueamoeba.audiohijack",
        "com.rogueamoeba.loopback"
    ]

    static var isActive: Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            app.bundleIdentifier.map(bundleIDs.contains) ?? false
        }
    }

    /// Calls `change` whenever a recorder opens or quits.
    static func observe(_ change: @escaping @MainActor () -> Void) -> [NSObjectProtocol] {
        let center = NSWorkspace.shared.notificationCenter
        return [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification].map {
            center.addObserver(forName: $0, object: nil, queue: .main) { note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                guard let id, bundleIDs.contains(id) else { return }
                MainActor.assumeIsolated { change() }
            }
        }
    }
}
