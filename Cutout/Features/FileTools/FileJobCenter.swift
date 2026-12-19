//
//  FileJobCenter.swift
//  Cutout
//
//  The file tools' running jobs. The island shows the latest one as a bar while it works and as a
//  line with what came out once it is done.
//

import Foundation
import SwiftUI
import Combine

/// What a finished job leaves for the person to read, as opposed to files.
struct FileReport: Identifiable {
    let id = UUID()
    let title: String
    let text: String
    /// For duplicates: the sets, so each can be looked at and cleaned up.
    var duplicates: DuplicateReport?
    /// Saves the text next to its source, for the ones that make sense as a file.
    var save: (@Sendable () throws -> URL)?
    var saveTitle = "Save as file"
}

struct FileJobState: Identifiable {
    enum Phase {
        case running
        case finished
        case failed(String)
        case cancelled
    }
    enum Outcome {
        case files([URL])
        case report(FileReport)
    }

    let id: UUID
    var title: String
    var symbol: String
    var progress: Double?
    var phase: Phase = .running
    var outcome: Outcome?
    var finishedAt: Date?

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }
}

@MainActor
final class FileJobCenter: ObservableObject {
    @Published private(set) var jobs: [FileJobState] = []
    /// A report being read. The shelf page shows it over its files.
    @Published var report: FileReport?

    private var controls: [UUID: JobControl] = [:]
    private var dismissals: [UUID: Task<Void, Never>] = [:]
    /// Called with files a job made, so they can be put on the shelf to drag out.
    var onFiles: ([URL]) -> Void = { _ in }

    /// What the island shows: a running job, otherwise the latest one that is done.
    var visible: FileJobState? {
        jobs.last(where: \.isRunning) ?? jobs.last
    }

    var runningCount: Int { jobs.filter(\.isRunning).count }

    typealias Work = @Sendable (JobControl, @escaping ProgressReport) async throws -> FileJobState.Outcome

    @discardableResult
    func start(_ title: String, symbol: String, work: @escaping Work) -> UUID {
        let id = UUID()
        let control = JobControl()
        controls[id] = control
        jobs.append(FileJobState(id: id, title: title, symbol: symbol, progress: nil))
        if jobs.count > 6 { jobs.removeAll { !$0.isRunning && $0.id != id } }

        let throttle = Throttle()
        let report: ProgressReport = { [weak self] value in
            guard throttle.allows(value) else { return }
            Task { @MainActor in self?.update(id, progress: value) }
        }
        Task.detached(priority: .userInitiated) { [weak self] in
            let result: Result<FileJobState.Outcome, Error>
            do { result = .success(try await work(control, report)) }
            catch { result = .failure(error) }
            await self?.finish(id, result)
        }
        return id
    }

    private func update(_ id: UUID, progress: Double?) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].isRunning else { return }
        jobs[index].progress = progress
    }

    private func finish(_ id: UUID, _ result: Result<FileJobState.Outcome, Error>) {
        controls[id] = nil
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        jobs[index].finishedAt = Date()
        jobs[index].progress = 1

        switch result {
        case .success(let outcome):
            jobs[index].phase = .finished
            jobs[index].outcome = outcome
            switch outcome {
            case .files(let urls): onFiles(urls)
            case .report(let report): self.report = report
            }
            // Files can be dismissed by hand, and go by themselves. A report waits to be read.
            if case .files = outcome { dismissLater(id, after: 12) }
        case .failure(let error):
            if (error as? FileToolError) == .cancelled {
                jobs[index].phase = .cancelled
                dismissLater(id, after: 2)
            } else {
                jobs[index].phase = .failed(error.localizedDescription)
                dismissLater(id, after: 15)
            }
        }
    }

    func cancel(_ id: UUID) { controls[id]?.cancel() }

    func dismiss(_ id: UUID) {
        dismissals[id]?.cancel()
        dismissals[id] = nil
        guard let job = jobs.first(where: { $0.id == id }) else { return }
        if job.isRunning { cancel(id) } else { jobs.removeAll { $0.id == id } }
    }

    private func dismissLater(_ id: UUID, after seconds: Double) {
        dismissals[id]?.cancel()
        dismissals[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.jobs.removeAll { $0.id == id && !$0.isRunning }
        }
    }

    /// Progress can arrive many times a second, and the island only needs ten of them.
    private final class Throttle: @unchecked Sendable {
        private let lock = NSLock()
        private var last = Date.distantPast
        private var lastValue: Double?
        func allows(_ value: Double?) -> Bool {
            lock.lock(); defer { lock.unlock() }
            let now = Date()
            if now.timeIntervalSince(last) >= 0.1 || value == 1 || (value == nil) != (lastValue == nil) {
                last = now
                lastValue = value
                return true
            }
            return false
        }
    }
}
