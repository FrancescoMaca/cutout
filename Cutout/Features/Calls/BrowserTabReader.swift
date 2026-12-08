import Foundation

/// Lists a browser's open tabs with AppleScript. macOS asks you to allow this once for each browser.
nonisolated enum BrowserTabReader {
    nonisolated enum Outcome: Sendable {
        case meeting(BrowserMeeting?)
        /// Automation access was refused.
        case denied
        case failed
    }

    /// Browsers with a scripting dictionary, and what each calls a tab's title. Firefox has none.
    private static let titleProperties = [
        "com.google.Chrome": "title",
        "com.microsoft.edgemac": "title",
        "com.brave.Browser": "title",
        "company.thebrowser.Browser": "title",
        "com.apple.Safari": "name"
    ]

    static func canRead(_ bundleID: String) -> Bool {
        titleProperties[bundleID] != nil
    }

    /// Only the meeting that matched is returned. The rest of the tab list is thrown away.
    static func findMeeting(in bundleID: String) async -> Outcome {
        await withCheckedContinuation { continuation in
            // The script can wait on a permission prompt, so it gets a thread of its own.
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(returning: run(bundleID))
            }
        }
    }

    private static func run(_ bundleID: String) -> Outcome {
        guard let titleProperty = titleProperties[bundleID] else { return .failed }

        let script = """
        set fieldBreak to character id 9
        set rowBreak to character id 10
        set tabList to ""
        with timeout of 20 seconds
            tell application id "\(bundleID)"
                repeat with theWindow in windows
                    try
                        set theAddresses to URL of tabs of theWindow
                        set theTitles to \(titleProperty) of tabs of theWindow
                        repeat with rowNumber from 1 to count of theAddresses
                            try
                                set tabList to tabList & (item rowNumber of theAddresses) & fieldBreak & (item rowNumber of theTitles) & rowBreak
                            end try
                        end repeat
                    end try
                end repeat
            end tell
        end timeout
        return tabList
        """

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors

        do {
            try process.run()
        } catch {
            return .failed
        }

        // Read before waiting, or a long tab list would fill the pipe and stall.
        let listing = output.fileHandleForReading.readDataToEndOfFile()
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {
            // -1743 is "not authorized to send Apple events".
            return String(decoding: message, as: UTF8.self).contains("-1743") ? .denied : .failed
        }

        let tabs = String(decoding: listing, as: UTF8.self)
            .split(separator: "\n")
            .compactMap { row -> (url: String, title: String)? in
                let fields = row.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                guard fields.count == 2 else { return nil }
                return (String(fields[0]), String(fields[1]))
            }
        return .meeting(BrowserMeeting.best(in: tabs))
    }
}
