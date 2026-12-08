//
//  MusicAppScript.swift
//  Cutout
//

import Foundation

/// Reads and changes shuffle, and goes back a song, by asking Apple Music itself. The system's
/// Now Playing controls don't do these reliably. macOS asks you to allow it once.
nonisolated enum MusicAppScript {
    nonisolated enum Outcome: Sendable {
        case shuffle(Bool)
        case done
        /// Automation access was refused.
        case denied
        case failed
    }

    static func shuffleState() async -> Outcome {
        await run(changing: "")
    }

    static func toggleShuffle() async -> Outcome {
        await run(changing: "set shuffle enabled to not (shuffle enabled)")
    }

    /// The apps that can be told what to do even when macOS's media commands go to another.
    static func canControl(_ bundleIdentifier: String) -> Bool {
        bundleIdentifier == "com.apple.Music" || bundleIdentifier == "com.spotify.client"
    }

    /// Sends one command, such as "playpause", to Music or Spotify.
    static func send(_ command: String, to bundleIdentifier: String) async -> Outcome {
        guard canControl(bundleIdentifier) else { return .failed }
        let script = """
        if application id "\(bundleIdentifier)" is running then
            with timeout of 20 seconds
                tell application id "\(bundleIdentifier)" to \(command)
            end timeout
        end if
        """

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = osascript(script)
                guard result.status != 0 else { return continuation.resume(returning: .done) }
                NSLog("Cutout: the player didn't take a command: %@", result.errors)
                continuation.resume(returning: result.errors.contains("-1743") ? .denied : .failed)
            }
        }
    }

    /// Goes to the song before this one. With none before it, this one starts over.
    /// False when Music couldn't be asked.
    static func previousTrack() async -> Bool {
        // At the very start of a song, "back track" goes to the one before it.
        let script = """
        if application id "com.apple.Music" is running then
            with timeout of 20 seconds
                tell application id "com.apple.Music"
                    set wasPlaying to (player state is playing)
                    set player position to 0
                    back track
                    delay 0.3
                    if wasPlaying and player state is not playing then play
                end tell
            end timeout
            return "done"
        end if
        return ""
        """

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let result = osascript(script)
                if result.status != 0 {
                    NSLog("Cutout: Music didn't go back a song: %@", result.errors)
                }
                continuation.resume(returning: result.status == 0 && result.output == "done")
            }
        }
    }

    private static func run(changing command: String) async -> Outcome {
        // The check comes first because talking to Music would otherwise open it.
        let script = """
        if application id "com.apple.Music" is running then
            with timeout of 20 seconds
                tell application id "com.apple.Music"
                    \(command)
                    return shuffle enabled
                end tell
            end timeout
        end if
        return ""
        """

        return await withCheckedContinuation { continuation in
            // The script can wait on a permission prompt, so it gets a thread of its own.
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: execute(script))
            }
        }
    }

    private static func execute(_ script: String) -> Outcome {
        let result = osascript(script)

        guard result.status == 0 else {
            NSLog("Cutout: Music didn't take the shuffle command: %@", result.errors)
            // -1743 is "not authorized to send Apple events".
            return result.errors.contains("-1743") ? .denied : .failed
        }

        switch result.output {
        case "true": return .shuffle(true)
        case "false": return .shuffle(false)
        default: return .failed
        }
    }

    /// Runs a script and waits for it. The status is -1 if it couldn't be started.
    private static func osascript(_ script: String) -> (status: Int32, output: String, errors: String) {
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
            return (-1, "", error.localizedDescription)
        }

        let answer = output.fileHandleForReading.readDataToEndOfFile()
        let message = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return (process.terminationStatus,
                String(decoding: answer, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines),
                String(decoding: message, as: UTF8.self))
    }
}
