import Foundation
import Combine

private nonisolated struct CommandResult: Sendable {
    let status: Int32
    let output: String
}

/// Runs the macOS `shortcuts` tool off the main thread.
private nonisolated func runShortcutsTool(_ arguments: [String]) async -> CommandResult {
    await Task.detached(priority: .userInitiated) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = arguments

        // One pipe for both streams, drained before waiting, so neither can fill up and stall.
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            return CommandResult(status: -1, output: error.localizedDescription)
        }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
    }.value
}

@MainActor
final class ShortcutsManager: ObservableObject {
    @Published private(set) var names: [String] = []
    @Published private(set) var running = Set<String>()
    @Published private(set) var message: String?
    @Published private(set) var isLoading = false

    private var lastLoad = Date.distantPast

    func refresh() {
        guard !isLoading, Date().timeIntervalSince(lastLoad) > 20 else { return }
        isLoading = true

        Task { [weak self] in
            let result = await runShortcutsTool(["list"])
            guard let self else { return }
            self.isLoading = false
            self.lastLoad = Date()

            if result.status == 0 {
                self.names = result.output
                    .split(whereSeparator: \.isNewline)
                    .map(String.init)
                    .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
                self.message = nil
            } else {
                self.message = "Could not list your Shortcuts."
            }
        }
    }

    func run(_ name: String) {
        guard !running.contains(name) else { return }
        running.insert(name)
        message = nil

        Task { [weak self] in
            let result = await runShortcutsTool(["run", name])
            guard let self else { return }
            self.running.remove(name)
            self.message = result.status == 0 ? "Ran \(name)" : "\(name) failed"
        }
    }
}
