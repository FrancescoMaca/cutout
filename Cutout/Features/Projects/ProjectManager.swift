//
//  ProjectManager.swift
//  Cutout
//
//  Keeps the list of the user's development projects, frees the space their rebuildable folders
//  take once a project has sat untouched for a while, and puts them back by running the project's
//  own install command as soon as it is opened again. Nothing is uploaded: the files that are the
//  user's work are never touched.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ProjectManager: ObservableObject {
    @Published private(set) var tracked: [Project] = []
    @Published private(set) var suggestions: [Project] = []
    @Published private(set) var isScanning = false
    @Published private(set) var offloaded: [String: OffloadRecord] = [:]
    /// What each project is doing right now, such as "Restoring…".
    @Published private(set) var busy: [String: String] = [:]
    @Published private(set) var problems: [String: String] = [:]
    @Published private(set) var lastTouched: [String: Date] = [:]
    /// Projects in use at the last look.
    @Published private(set) var inUse: Set<String> = []

    let settings: SettingsManager
    private let defaults = UserDefaults.standard
    private var lastOpened: [String: Date] = [:]
    /// Folders the user said aren't projects. They stay visible in the browser, so none is lost.
    @Published private(set) var dismissed: Set<String> = []
    private var browserWindow: NSWindow?
    private var browserObservers: [NSObjectProtocol] = []
    private var loop: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var ticks = 0

    private enum Key {
        static let tracked = "trackedProjects"
        static let offloaded = "offloadedProjects"
        static let dismissed = "dismissedProjects"
        static let opened = "projectLastOpened"
    }

    init(settings: SettingsManager) {
        self.settings = settings
        tracked = decode([Project].self, Key.tracked) ?? []
        offloaded = decode([String: OffloadRecord].self, Key.offloaded) ?? [:]
        dismissed = Set(defaults.stringArray(forKey: Key.dismissed) ?? [])
        lastOpened = decode([String: Date].self, Key.opened) ?? [:]
    }

    func start() {
        settings.$autoOffloadProjects
            .combineLatest(settings.$restoreProjectsOnOpen)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.updateLoop() }
            .store(in: &cancellables)
        updateLoop()
    }

    func stop() {
        loop?.cancel()
        loop = nil
        cancellables.removeAll()
    }

    // MARK: - The list

    var groups: [(name: String?, projects: [Project])] {
        var order: [String?] = []
        var byGroup: [String?: [Project]] = [:]
        for project in tracked {
            let name = project.groupName
            if byGroup[name] == nil { order.append(name) }
            byGroup[name, default: []].append(project)
        }
        return order.map { ($0, byGroup[$0] ?? []) }
    }

    func findProjects() {
        guard !isScanning else { return }
        isScanning = true
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        Task {
            let found = await Task.detached { ProjectScanner.scan([root]) }.value
            let known = Set(tracked.map(\.path))
            suggestions = found.filter { !known.contains($0.path) && !dismissed.contains($0.path) }
            isScanning = false
        }
    }

    func track(_ projects: [Project]) {
        for project in projects where !tracked.contains(where: { $0.path == project.path }) {
            tracked.append(project)
        }
        let paths = Set(projects.map(\.path))
        suggestions.removeAll { paths.contains($0.path) }
        save()
        updateLoop()
        refreshActivity(projects)
    }

    func untrack(_ project: Project) {
        // Giving the space back first, so that a project isn't left half-removed and forgotten.
        if offloaded[project.path] != nil { restore(project) }
        tracked.removeAll { $0.path == project.path }
        save()
    }

    /// Moves a project, or a group with all its parts, to the Trash, and forgets it. Returns what
    /// went wrong, or nil. It can be put back from the Trash.
    func moveToTrash(_ path: String) async -> String? {
        let inside = { (other: String) in other == path || other.hasPrefix(path + "/") }
        if inUse.contains(where: inside) { return "It's open right now." }
        if busy.keys.contains(where: inside) { return "It's busy right now." }
        guard path.count > 1, path != FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path else {
            return "That folder can't be removed."
        }
        let error: String? = await Task.detached {
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
                return nil
            } catch {
                return error.localizedDescription
            }
        }.value
        if let error { return error }

        tracked.removeAll { inside($0.path) }
        suggestions.removeAll { inside($0.path) }
        for key in offloaded.keys where inside(key) { offloaded[key] = nil }
        for key in problems.keys where inside(key) { problems[key] = nil }
        dismissed = dismissed.filter { !inside($0) }
        save()
        saveOffloaded()
        defaults.set(Array(dismissed), forKey: Key.dismissed)
        return nil
    }

    func dismiss(_ project: Project) {
        dismissed.insert(project.path)
        suggestions.removeAll { $0.path == project.path }
        defaults.set(Array(dismissed), forKey: Key.dismissed)
    }

    func undismiss(_ path: String) {
        dismissed.remove(path)
        defaults.set(Array(dismissed), forKey: Key.dismissed)
        Task {
            let found = await Task.detached { ProjectScanner.project(at: URL(fileURLWithPath: path)) }.value
            let known = Set(tracked.map(\.path) + suggestions.map(\.path))
            suggestions += found.filter { !known.contains($0.path) }
        }
    }

    /// The folders of Documents as they are on disk, with the projects marked in place.
    func showBrowser() {
        if browserWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 680),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            // The browser draws its own title in the header row, next to the window buttons.
            window.title = "Project Browser"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            browserObservers = WindowButtons.keepPlaced(in: window)
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 680, height: 400)
            let controller = NSHostingController(rootView: ProjectBrowserView(projects: self))
            controller.sizingOptions = []
            window.contentViewController = controller
            window.setContentSize(NSSize(width: 760, height: 680))
            // On the screen being used, not necessarily the one with the menu bar.
            let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
            if let area = screen?.visibleFrame {
                window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2, y: area.midY - window.frame.height / 2))
            }
            browserWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        browserWindow?.makeKeyAndOrderFront(nil)
        WindowButtons.place(in: browserWindow)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "Add"
        panel.message = "Choose a project folder, or a folder that holds the parts of one."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let found = await Task.detached { ProjectScanner.project(at: url) }.value
            track(found)
        }
    }

    func rename(_ project: Project, role: String) {
        guard let index = tracked.firstIndex(where: { $0.path == project.path }) else { return }
        tracked[index].role = role
        save()
    }

    // MARK: - What each project has to give

    func plan(for project: Project) async -> OffloadPlan {
        await Task.detached { ProjectEcosystems.plan(for: project) }.value
    }

    func refreshActivity(_ projects: [Project]? = nil) {
        for project in projects ?? tracked {
            Task {
                let date = await Task.detached { ProjectEcosystems.lastTouched(project) }.value
                lastTouched[project.path] = date
            }
        }
    }

    /// The most recent of anything done in the project or any part of its group.
    private func activity(of project: Project) async -> Date {
        let family = tracked.filter { $0.path == project.path || ($0.groupPath != nil && $0.groupPath == project.groupPath) }
        var newest = Date.distantPast
        for part in family {
            let touched = await Task.detached { ProjectEcosystems.lastTouched(part) }.value
            lastTouched[part.path] = touched
            newest = max(newest, touched ?? .distantPast, lastOpened[part.path] ?? .distantPast)
        }
        return newest
    }

    // MARK: - Offloading and restoring

    func offload(_ project: Project) {
        guard busy[project.path] == nil, offloaded[project.path] == nil else { return }
        busy[project.path] = "Freeing space…"
        problems[project.path] = nil
        Task {
            let result: Result<OffloadRecord, OffloadFailure> = await Task.detached {
                // Looked at again just before, in case it was opened since the list was drawn.
                if OpenProjects.isOpen(project, in: OpenProjects.current()) { return .failure(.init("It's open right now.")) }
                let plan = ProjectEcosystems.plan(for: project)
                guard !plan.targets.isEmpty else {
                    return .failure(.init(plan.skipped.first.map { "Nothing was removed: \($0)." } ?? "There's nothing to remove."))
                }
                var bytes: Int64 = 0
                let dir = URL(fileURLWithPath: project.path)
                do {
                    for target in plan.targets {
                        let url = dir.appendingPathComponent(target.folder)
                        bytes += ProjectEcosystems.size(of: url)
                        try FileManager.default.removeItem(at: url)
                    }
                } catch {
                    return .failure(.init(error.localizedDescription))
                }
                return .success(OffloadRecord(date: Date(), targets: plan.targets, bytes: bytes))
            }.value

            busy[project.path] = nil
            switch result {
            case .success(let record):
                offloaded[project.path] = record
                saveOffloaded()
            case .failure(let failure):
                problems[project.path] = failure.message
            }
        }
    }

    func restore(_ project: Project) {
        guard busy[project.path] == nil, let record = offloaded[project.path] else { return }
        busy[project.path] = "Restoring…"
        problems[project.path] = nil
        lastOpened[project.path] = Date()
        Task {
            let failure = await Task.detached { Self.reinstall(record, in: project) }.value
            busy[project.path] = nil
            if let failure {
                problems[project.path] = failure
            } else {
                offloaded[project.path] = nil
                saveOffloaded()
                refreshActivity([project])
            }
        }
    }

    /// Returns what went wrong, or nil.
    nonisolated private static func reinstall(_ record: OffloadRecord, in project: Project) -> String? {
        for target in record.targets {
            guard let command = target.command else { continue }
            if FileManager.default.fileExists(atPath: URL(fileURLWithPath: project.path).appendingPathComponent(target.folder).path) { continue }
            if let tool = target.tool, run("command -v \(tool)", in: project.path).status != 0 {
                return "\(tool) isn't installed, so \(target.folder) couldn't be put back."
            }
            let result = run(command, in: project.path)
            if result.status != 0 {
                let tail = result.output.split(separator: "\n").suffix(3).joined(separator: " ")
                return "\(command) failed. \(tail)"
            }
        }
        return nil
    }

    nonisolated private static func run(_ command: String, in directory: String) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        // A login shell, so that tools installed by Homebrew or a version manager are found.
        process.arguments = ["-lic", "cd '\(directory.replacingOccurrences(of: "'", with: "'\\''"))' && \(command)"]
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return (-1, error.localizedDescription) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    // MARK: - Watching

    private var needsWatching: Bool {
        !tracked.isEmpty && (settings.autoOffloadProjects || !offloaded.isEmpty)
    }

    private func updateLoop() {
        guard needsWatching else {
            loop?.cancel()
            loop = nil
            return
        }
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.tick()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func tick() async {
        let open = await Task.detached { OpenProjects.current() }.value
        let now = Date()
        var current = Set<String>()
        for project in tracked where OpenProjects.isOpen(project, in: open) {
            current.insert(project.path)
            lastOpened[project.path] = now
        }
        if current != inUse { inUse = current }
        if !current.isEmpty { defaults.set(try? JSONEncoder().encode(lastOpened), forKey: Key.opened) }

        if settings.restoreProjectsOnOpen {
            for project in tracked where current.contains(project.path) && offloaded[project.path] != nil
                && busy[project.path] == nil && problems[project.path] == nil {
                restore(project)
            }
        }

        // Looking at every file of every project is slower, so it is done about twice an hour.
        ticks += 1
        if settings.autoOffloadProjects, ticks % 360 == 1 { await offloadIdle(skipping: current) }
    }

    private func offloadIdle(skipping open: Set<String>) async {
        let cutoff = Date().addingTimeInterval(-Double(settings.projectOffloadDays) * 86_400)
        for project in tracked where offloaded[project.path] == nil && busy[project.path] == nil
            && !open.contains(project.path) {
            guard await activity(of: project) < cutoff else { continue }
            let plan = await plan(for: project)
            if !plan.targets.isEmpty { offload(project) }
        }
    }

    // MARK: - Saving

    private func decode<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func save() { defaults.set(try? JSONEncoder().encode(tracked), forKey: Key.tracked) }
    private func saveOffloaded() {
        defaults.set(try? JSONEncoder().encode(offloaded), forKey: Key.offloaded)
        updateLoop()
    }
}

private struct OffloadFailure: Error {
    let message: String
    init(_ message: String) { self.message = message }
}
