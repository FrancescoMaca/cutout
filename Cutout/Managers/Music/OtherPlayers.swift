//
//  OtherPlayers.swift
//  Cutout
//
//  Runs PlayerWatch, which sees the players macOS doesn't currently call "now playing".
//

import Foundation
import MediaRemoteAdapter

@MainActor
final class OtherPlayers {
    /// Every player, and the one macOS sends media commands to, each time something about one
    /// changes while watching.
    var onChange: (([TrackInfo], String?) -> Void)?

    private struct Mark: Decodable {
        struct Payload: Decodable {
            let bundleIdentifier: String?
            let isCurrent: Bool?
        }
        let payload: Payload
    }

    private var process: Process?
    private var buffer = Data()
    private var isWanted = false
    /// When it was last started again after ending by itself.
    private var restarts: [Date] = []

    func start() {
        isWanted = true
        guard process == nil, let watcher = makeProcess("watch") else { return }
        let output = Pipe()
        watcher.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { [weak self, weak watcher] handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, let watcher, self.process === watcher else { return }
                    self.read(data)
                }
            }
        }
        watcher.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.process === ended else { return }
                    self.process = nil
                    self.restartLater()
                }
            }
        }
        buffer = Data()
        do {
            try watcher.run()
            process = watcher
        } catch {
            NSLog("Cutout: couldn't watch other players: %@", error.localizedDescription)
        }
    }

    func stop() {
        isWanted = false
        process?.terminate()
        process = nil
        buffer = Data()
    }

    /// It should run for as long as Cutout does. One that keeps ending is left alone, so that a
    /// macOS update that breaks it doesn't have it starting over and over.
    private func restartLater() {
        restarts = restarts.filter { Date().timeIntervalSince($0) < 60 }
        guard restarts.count < 3 else { return }
        restarts.append(Date())
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            MainActor.assumeIsolated {
                if self?.isWanted == true { self?.start() }
            }
        }
    }

    /// Nil in a copy built without build.sh, which is what puts PlayerWatch in the app.
    private func makeProcess(_ function: String) -> Process? {
        guard let script = Bundle.main.path(forResource: "players", ofType: "pl"),
              let library = Bundle.main.path(forResource: "PlayerWatch", ofType: "dylib") else { return nil }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script, library, function]
        return process
    }

    private func read(_ data: Data) {
        buffer.append(data)
        while let end = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = buffer.subdata(in: buffer.startIndex..<end)
            buffer.removeSubrange(buffer.startIndex...end)
            if let players = try? JSONDecoder().decode([TrackInfo].self, from: line) {
                let marks = (try? JSONDecoder().decode([Mark].self, from: line)) ?? []
                let current = marks.first { $0.payload.isCurrent == true }?.payload.bundleIdentifier
                onChange?(players, current)
            }
        }
    }
}
