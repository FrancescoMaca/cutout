import SwiftUI
import AppKit
import Combine

enum TimerKind: String, CaseIterable, Identifiable {
    case countdown
    case stopwatch

    var id: String { rawValue }
    var title: String { self == .countdown ? "Timer" : "Stopwatch" }
}

/// One countdown or stopwatch. Based on dates, so it stays accurate if the Mac sleeps.
struct TimerItem: Identifiable, Equatable {
    let id = UUID()
    let kind: TimerKind
    /// Tells apart unnamed ones: "Timer 1", "Timer 2".
    let number: Int
    var label = ""
    /// How long a countdown lasts. Not used by stopwatches.
    var length: TimeInterval = 0
    /// Time counted before the latest start.
    var banked: TimeInterval = 0
    var startedAt: Date?
    /// A countdown that has reached zero.
    var isDone = false

    var isRunning: Bool { startedAt != nil }

    var defaultName: String { "\(kind.title) \(number)" }

    var name: String {
        let trimmed = label.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? defaultName : trimmed
    }

    func elapsed(at date: Date) -> TimeInterval {
        banked + (startedAt.map { max(0, date.timeIntervalSince($0)) } ?? 0)
    }

    func remaining(at date: Date) -> TimeInterval {
        max(0, length - elapsed(at: date))
    }

    /// The time to show: what's left of a countdown, or what a stopwatch has counted.
    @MainActor
    func clock(at date: Date) -> String {
        TimerManager.clock(kind == .countdown ? remaining(at: date).rounded(.up) : elapsed(at: date))
    }
}

/// Any number of countdowns and stopwatches, up to a limit.
@MainActor
final class TimerManager: ObservableObject {
    /// What the add bar on the Timer page makes.
    @Published var kind = TimerKind.countdown
    /// Newest first.
    @Published private(set) var items: [TimerItem] = []
    /// The countdown that ended last.
    @Published private(set) var lastFinishedName = ""
    /// The one last added, paused or resumed.
    @Published private var touchedID: TimerItem.ID?

    let finished = PassthroughSubject<Void, Never>()

    static let limit = 8
    private static let motion = Animation.spring(response: 0.42, dampingFraction: 0.76)

    private var finishTask: Task<Void, Never>?
    private var soundTask: Task<Void, Never>?

    private var unfinished: [TimerItem] { items.filter { !$0.isDone } }

    var activeCount: Int { unfinished.count }

    var canAdd: Bool { items.count < Self.limit || items.contains { $0.isDone } }

    /// The one shown where there's only room for one: the one you last added, paused or resumed.
    /// Failing that, the countdown closest to ending, then a running stopwatch.
    var featured: TimerItem? {
        let candidates = unfinished
        if let touched = candidates.first(where: { $0.id == touchedID }) { return touched }

        let now = Date()
        let countdowns = candidates.filter { $0.kind == .countdown && $0.isRunning }
        if let soonest = countdowns.min(by: { $0.remaining(at: now) < $1.remaining(at: now) }) {
            return soonest
        }
        return candidates.first(where: { $0.isRunning }) ?? candidates.first
    }

    /// Whether the closed island should show a time.
    var showsInIsland: Bool { activeCount > 0 }

    // MARK: Adding and removing

    func startCountdown(minutes: Int) {
        add(.countdown, length: Double(minutes) * 60)
    }

    func startStopwatch() {
        add(.stopwatch, length: 0)
    }

    /// A timer from the Testing page, which can start partway through. Nil when the list is full.
    func addTest(_ kind: TimerKind, length: TimeInterval = 0, elapsed: TimeInterval = 0) -> TimerItem.ID? {
        add(kind, length: length, elapsed: elapsed, label: "Test")
    }

    @discardableResult
    private func add(_ kind: TimerKind, length: TimeInterval, elapsed: TimeInterval = 0,
                     label: String = "") -> TimerItem.ID? {
        guard canAdd else { return nil }
        soundTask?.cancel()

        var number = 1
        while items.contains(where: { $0.kind == kind && $0.number == number }) { number += 1 }
        var item = TimerItem(kind: kind, number: number)
        item.length = length
        item.label = label
        item.banked = elapsed
        item.startedAt = Date()

        withAnimation(Self.motion) {
            // A full list makes room by dropping the oldest finished countdown.
            if items.count >= Self.limit, let index = items.lastIndex(where: { $0.isDone }) {
                items.remove(at: index)
            }
            items.insert(item, at: 0)
            touchedID = item.id
        }
        scheduleFinish()
        return item.id
    }

    func remove(_ id: TimerItem.ID) {
        soundTask?.cancel()
        withAnimation(Self.motion) {
            items.removeAll { $0.id == id }
        }
        scheduleFinish()
    }

    // MARK: Controls

    /// Pauses or resumes. A finished countdown starts over.
    func toggle(_ id: TimerItem.ID) {
        update(id) { item in
            if item.isDone {
                item.isDone = false
                item.banked = 0
                item.startedAt = Date()
            } else if item.isRunning {
                item.banked = item.elapsed(at: Date())
                item.startedAt = nil
            } else {
                item.startedAt = Date()
            }
        }
    }

    func addMinute(_ id: TimerItem.ID) {
        update(id) { item in
            guard item.kind == .countdown, !item.isDone else { return }
            item.length += 60
        }
    }

    /// Puts a stopwatch back to zero and stops it.
    func reset(_ id: TimerItem.ID) {
        update(id) { item in
            item.banked = 0
            item.startedAt = nil
        }
    }

    func rename(_ id: TimerItem.ID, to label: String) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].label = String(label.prefix(24))
    }

    private func update(_ id: TimerItem.ID, _ change: (inout TimerItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        soundTask?.cancel()
        var item = items[index]
        change(&item)

        withAnimation(Self.motion) {
            items[index] = item
            touchedID = id
        }
        scheduleFinish()
    }

    // MARK: Finishing

    /// Waits for whichever running countdown ends first.
    private func scheduleFinish() {
        finishTask?.cancel()
        let now = Date()
        let waits = items.filter { $0.kind == .countdown && $0.isRunning }.map { $0.remaining(at: now) }
        guard let shortest = waits.min() else { return }
        let end = now.addingTimeInterval(shortest)

        finishTask = Task { [weak self] in
            // Short sleeps compared against the clock, because Task.sleep pauses while the Mac sleeps.
            while !Task.isCancelled && Date() < end {
                let wait = min(max(end.timeIntervalSinceNow, 0.05), 1)
                try? await Task.sleep(for: .seconds(wait))
            }
            guard !Task.isCancelled else { return }
            self?.finishDue()
        }
    }

    private func finishDue() {
        let now = Date()
        var ended: [String] = []

        withAnimation(Self.motion) {
            for index in items.indices {
                guard items[index].kind == .countdown, items[index].isRunning,
                      items[index].remaining(at: now) <= 0 else { continue }
                items[index].banked = items[index].length
                items[index].startedAt = nil
                items[index].isDone = true
                ended.append(items[index].name)
            }
        }
        scheduleFinish()

        guard !ended.isEmpty else { return }
        lastFinishedName = ended.joined(separator: ", ")
        finished.send()

        soundTask?.cancel()
        soundTask = Task {
            for _ in 0..<3 {
                guard !Task.isCancelled else { return }
                NSSound(named: "Glass")?.play()
                try? await Task.sleep(for: .seconds(1.1))
            }
        }
    }

    // MARK: Formatting

    static func clock(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds))
        if whole >= 3600 {
            return String(format: "%d:%02d:%02d", whole / 3600, (whole % 3600) / 60, whole % 60)
        }
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    static func stopwatchText(_ seconds: TimeInterval) -> String {
        let hundredths = Int((seconds * 100).rounded(.down)) % 100
        return clock(seconds) + String(format: ".%02d", hundredths)
    }
}
