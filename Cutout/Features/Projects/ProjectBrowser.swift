//
//  ProjectBrowser.swift
//  Cutout
//
//  The folders of Documents exactly as they are on disk, a little like Finder, with every project
//  marked where it sits, and the suggestions above them. A folder that was left out stays in view,
//  and a folder that was freed to save space stays as a ghost, so nothing can go missing unseen.
//
//  The rows are worked out once, when something changes, and a row is only drawn again when its
//  own values change. Folders are read off the main thread.
//

import SwiftUI
import AppKit
import Combine

@MainActor
final class ProjectBrowserModel: ObservableObject {
    nonisolated struct Entry: Hashable, Sendable {
        let name: String
        let path: String
        let isDirectory: Bool
    }

    enum Mark: Equatable {
        case plain
        case group(missing: Int)
        case tracked(role: String, state: TrackedState)
        case suggested(role: String)
        case dismissed
        case ghost
    }

    enum TrackedState: Equatable { case idle, busy(String), offloaded }

    struct Row: Identifiable, Equatable {
        let path: String
        let name: String
        let depth: Int
        let isDirectory: Bool
        let canOpen: Bool
        let isExpanded: Bool
        let mark: Mark
        let symbol: String
        let tint: Color?
        let isGroup: Bool
        let status: String?
        let statusIsProblem: Bool
        let isSelected: Bool
        let canAdd: Bool
        /// A suggestion at the top, which says where it is.
        let showsPath: Bool

        var id: String { (showsPath ? "suggested:" : "tree:") + path }
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var suggestionRows: [Row] = []
    @Published private(set) var hiddenSuggestions = 0
    @Published private(set) var isScanning = false
    @Published var showsFiles = false { didSet { rebuild() } }
    @Published var showsAllSuggestions = false { didSet { rebuild() } }

    let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].path
    private let projects: ProjectManager
    private var expanded: Set<String> = []
    private var cache: [String: [Entry]] = [:]
    private var selected: String?
    private var cancellables = Set<AnyCancellable>()

    init(projects: ProjectManager) {
        self.projects = projects
        let changes: [AnyPublisher<Void, Never>] = [
            projects.$tracked.map { _ in }.eraseToAnyPublisher(),
            projects.$suggestions.map { _ in }.eraseToAnyPublisher(),
            projects.$dismissed.map { _ in }.eraseToAnyPublisher(),
            projects.$offloaded.map { _ in }.eraseToAnyPublisher(),
            projects.$busy.map { _ in }.eraseToAnyPublisher(),
            projects.$problems.map { _ in }.eraseToAnyPublisher(),
            projects.$lastTouched.map { _ in }.eraseToAnyPublisher(),
            projects.$inUse.map { _ in }.eraseToAnyPublisher(),
            projects.$isScanning.map { _ in }.eraseToAnyPublisher(),
            projects.settings.$groupColorHex.map { _ in }.eraseToAnyPublisher(),
            projects.settings.$projectColorHex.map { _ in }.eraseToAnyPublisher()
        ]
        Publishers.MergeMany(changes)
            .debounce(for: .milliseconds(60), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.rebuild() }
            .store(in: &cancellables)
        isScanning = projects.isScanning
    }

    func start() {
        load(root)
        projects.refreshActivity()
        projects.findProjects()
    }

    // MARK: - Reading folders

    nonisolated private static func read(_ path: String) -> [Entry] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey]
        let items = (try? FileManager.default.contentsOfDirectory(
            at: URL(fileURLWithPath: path), includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )) ?? []
        return items.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return Entry(name: url.lastPathComponent, path: url.path,
                         isDirectory: values?.isDirectory == true && values?.isSymbolicLink != true)
        }
    }

    private func load(_ path: String) {
        Task {
            let entries = await Task.detached { Self.read(path) }.value
            cache[path] = entries
            rebuild()
        }
    }

    func reload() {
        projects.findProjects()
        for path in expanded.union([root]) { load(path) }
    }

    // MARK: - What a click does

    func toggle(_ path: String) {
        selected = path
        if expanded.contains(path) {
            expanded.remove(path)
        } else {
            expanded.insert(path)
            if cache[path] == nil { load(path) }
        }
        rebuild()
    }

    func select(_ path: String) {
        selected = path
        rebuild()
    }

    private func project(_ path: String) -> Project? {
        projects.tracked.first { $0.path == path } ?? projects.suggestions.first { $0.path == path }
    }

    func add(_ path: String) { if let project = project(path) { projects.track([project]) } }
    func notAProject(_ path: String) { if let project = project(path) { projects.dismiss(project) } }
    func undo(_ path: String) { projects.undismiss(path) }
    func offload(_ path: String) { if let project = project(path) { projects.offload(project) } }
    func restore(_ path: String) { if let project = project(path) { projects.restore(project) } }
    func stopTracking(_ path: String) { if let project = project(path) { projects.untrack(project) } }
    func addAll() { projects.track(projects.suggestions) }
    func addFolder() { projects.chooseFolder() }

    func addGroup(_ path: String) {
        projects.track(projects.suggestions.filter { $0.groupPath == path })
    }

    func addAsGroup(_ path: String) {
        let url = URL(fileURLWithPath: path)
        Task {
            let found = await Task.detached { ProjectScanner.group(at: url) }.value
            projects.track(found)
        }
    }

    /// Asks first, and then moves it to the Trash, so that it can still be put back.
    func requestDelete(_ row: Row) {
        let inside = projects.tracked.filter { $0.path.hasPrefix(row.path + "/") }.count
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Move “\(row.name)” to the Trash?"
        alert.informativeText = row.isGroup && inside > 0
            ? "The folder and its \(inside) projects, with everything in them, go to the Trash. You can put them back from there."
            : "The folder and everything in it goes to the Trash. You can put it back from there."
        let trash = alert.addButton(withTitle: "Move to Trash")
        trash.hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        Task {
            if let problem = await projects.moveToTrash(row.path) {
                let failure = NSAlert()
                failure.alertStyle = .warning
                failure.messageText = "“\(row.name)” wasn't moved"
                failure.informativeText = problem
                failure.runModal()
                return
            }
            expanded = expanded.filter { $0 != row.path && !$0.hasPrefix(row.path + "/") }
            reload()
        }
    }

    func addAsProject(_ path: String) {
        let url = URL(fileURLWithPath: path)
        Task {
            let found = await Task.detached { ProjectScanner.project(at: url) }.value
            projects.track(found)
        }
    }

    // MARK: - Working out the rows

    private func rebuild() {
        isScanning = projects.isScanning
        let tracked = Dictionary(projects.tracked.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let suggested = Dictionary(projects.suggestions.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let dismissed = projects.dismissed
        let groups = Set((projects.tracked + projects.suggestions).compactMap(\.groupPath))
        let known = Set(tracked.keys).union(suggested.keys).union(dismissed)

        let groupTint = ProjectTree.color(hex: projects.settings.groupColorHex)
        let projectTint = ProjectTree.color(hex: projects.settings.projectColorHex)
        func tint(_ path: String, isProject: Bool) -> Color? {
            if isProject { return projectTint }
            var current = path
            while current.count > root.count {
                if groups.contains(current) { return groupTint }
                current = (current as NSString).deletingLastPathComponent
            }
            return nil
        }

        func isInsideProject(_ path: String) -> Bool {
            var current = (path as NSString).deletingLastPathComponent
            while current.count > root.count {
                if known.contains(current) { return true }
                current = (current as NSString).deletingLastPathComponent
            }
            return false
        }

        func status(_ project: Project) -> (String, Bool)? {
            if let problem = projects.problems[project.path] { return (problem, true) }
            if let record = projects.offloaded[project.path] {
                return ("Freed \(ByteCountFormatter.string(fromByteCount: record.bytes, countStyle: .file))", false)
            }
            if projects.inUse.contains(project.path) { return ("Open now", false) }
            if let touched = projects.lastTouched[project.path] {
                return ("Changed " + touched.formatted(.relative(presentation: .named)), false)
            }
            return nil
        }

        func row(_ entry: Entry, depth: Int, ghost: Bool, showsPath: Bool) -> Row {
            let path = entry.path
            let mark: Mark
            var symbol = entry.isDirectory ? "folder.fill" : "doc"
            var info: (String, Bool)?
            if ghost {
                mark = .ghost
                symbol = "folder.badge.minus"
            } else if let project = tracked[path] {
                let state: TrackedState = projects.busy[path].map { .busy($0) }
                    ?? (projects.offloaded[path] != nil ? .offloaded : .idle)
                mark = .tracked(role: project.role, state: state)
                symbol = project.symbol
                info = status(project)
            } else if let project = suggested[path] {
                mark = .suggested(role: project.role)
                symbol = project.symbol
            } else if dismissed.contains(path) {
                mark = .dismissed
            } else if groups.contains(path) {
                mark = .group(missing: projects.suggestions.filter { $0.groupPath == path }.count)
                symbol = "square.stack.3d.up.fill"
            } else {
                mark = .plain
            }
            var canAdd = false
            if case .plain = mark { canAdd = entry.isDirectory && !isInsideProject(path) }
            return Row(
                path: path, name: entry.name, depth: depth, isDirectory: entry.isDirectory,
                canOpen: entry.isDirectory && !ghost && !ProjectEcosystems.regenerable.contains(entry.name),
                isExpanded: expanded.contains(path), mark: mark, symbol: symbol,
                tint: showsPath ? nil : tint(path, isProject: tracked[path] != nil || suggested[path] != nil), isGroup: groups.contains(path) && !showsPath,
                status: info?.0, statusIsProblem: info?.1 ?? false,
                isSelected: selected == path && !showsPath, canAdd: canAdd, showsPath: showsPath
            )
        }

        func flatten(_ path: String, depth: Int) -> [Row] {
            var list = cache[path] ?? []
            if !showsFiles { list = list.filter(\.isDirectory) }
            // What was freed from a project is no longer on disk, so it is added back as a ghost.
            var ghosts = Set<String>()
            if let record = projects.offloaded[path] {
                for target in record.targets where !list.contains(where: { $0.name == target.folder }) {
                    list.append(Entry(name: target.folder, path: path + "/" + target.folder, isDirectory: true))
                    ghosts.insert(target.folder)
                }
            }
            list.sort {
                if $0.isDirectory != $1.isDirectory { return $0.isDirectory }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            var result: [Row] = []
            for entry in list {
                let item = row(entry, depth: depth, ghost: ghosts.contains(entry.name), showsPath: false)
                result.append(item)
                if item.canOpen, item.isExpanded { result += flatten(entry.path, depth: depth + 1) }
            }
            return result
        }

        rows = flatten(root, depth: 0)

        let all = projects.suggestions.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        let shown = showsAllSuggestions ? all : Array(all.prefix(4))
        hiddenSuggestions = all.count - shown.count
        suggestionRows = shown.map {
            row(Entry(name: $0.folderName, path: $0.path, isDirectory: true), depth: 0, ghost: false, showsPath: true)
        }
    }
}

// MARK: - Views

struct ProjectBrowserView: View {
    @StateObject private var model: ProjectBrowserModel

    init(projects: ProjectManager) {
        _model = StateObject(wrappedValue: ProjectBrowserModel(projects: projects))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            List {
                if !model.suggestionRows.isEmpty {
                    Section {
                        ForEach(model.suggestionRows) { row in
                            ProjectBrowserRow(row: row, model: model).equatable().listRow()
                        }
                        if model.hiddenSuggestions > 0 || model.showsAllSuggestions {
                            HStack {
                                Button(model.showsAllSuggestions ? "Show Less" : "Show \(model.hiddenSuggestions) More") {
                                    model.showsAllSuggestions.toggle()
                                }
                                Button("Add All") { model.addAll() }
                            }
                            .controlSize(.small)
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .listRow()
                        }
                    } header: {
                        sectionTitle("Suggested", "Folders that look like projects. One you refuse stays below, marked, with an Undo.")
                    }
                }
                Section {
                    ForEach(model.rows) { row in
                        ProjectBrowserRow(row: row, model: model).equatable().listRow()
                    }
                } header: {
                    sectionTitle("Documents", "Every folder as it is on disk.")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .frame(minWidth: 680, minHeight: 400)
        // The header row is the title bar.
        .ignoresSafeArea(.container, edges: .top)
        .onAppear { model.start() }
    }

    private func sectionTitle(_ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.headline)
            Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text("Project Browser").font(.title3.weight(.semibold))
            if model.isScanning { ProgressView().controlSize(.small) }
            Spacer()
            legend("Added", .green)
            legend("Suggested", .orange)
            legend("Not a project", .gray)
            Toggle("Files", isOn: $model.showsFiles).toggleStyle(.checkbox)
            Button("Add Folder…") { model.addFolder() }
            Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }
                .help("Look again")
        }
        // Starts after the window buttons, which are centred in this row.
        .padding(.leading, WindowButtons.trailingEdge)
        .padding(.trailing, 16)
        .frame(height: WindowButtons.barHeight)
        .background(WindowDragArea())
    }

    private func legend(_ text: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
    }
}

private extension View {
    func listRow() -> some View {
        self.listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

private struct ProjectBrowserRow: View, Equatable {
    let row: ProjectBrowserModel.Row
    let model: ProjectBrowserModel

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.row == rhs.row }

    var body: some View {
        HStack(spacing: 8) {
            if row.canOpen {
                Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary).frame(width: 14)
            } else {
                Color.clear.frame(width: 14, height: 1)
            }
            Image(systemName: row.symbol)
                .foregroundStyle(iconStyle)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(row.name)
                        .foregroundStyle(row.mark == .ghost ? .tertiary : .primary)
                        .strikethrough(row.mark == .dismissed, color: .secondary)
                        .lineLimit(1)
                    badge
                }
                if row.showsPath {
                    Text((row.path as NSString).abbreviatingWithTildeInPath)
                        .font(.caption).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let status = row.status {
                Text(status).font(.caption)
                    .foregroundStyle(row.statusIsProblem ? Color.red : Color.secondary)
                    .lineLimit(1)
            }
            controls
        }
        .padding(.leading, 12 + CGFloat(row.depth) * 18)
        .padding(.trailing, 12)
        .frame(height: row.showsPath ? 38 : 28)
        .background((row.tint ?? .clear).opacity(row.isGroup ? 0.2 : 0.09))
        .background(Color.primary.opacity(row.isSelected ? 0.1 : 0))
        .overlay(alignment: .leading) { if let tint = row.tint { tint.frame(width: 3) } }
        .contentShape(Rectangle())
        .onTapGesture {
            if row.canOpen { model.toggle(row.path) } else { model.select(row.path) }
        }
        .contextMenu { menu }
    }

    @ViewBuilder
    private var menu: some View {
        switch row.mark {
        case .plain:
            if row.canAdd {
                Button("Add as Project") { model.addAsProject(row.path) }
                Button("Add as Group") { model.addAsGroup(row.path) }
            }
        case .suggested:
            Button("Add as Project") { model.add(row.path) }
            Button("Not a Project") { model.notAProject(row.path) }
        case .tracked(_, let state):
            switch state {
            case .idle: Button("Free Space") { model.offload(row.path) }
            case .offloaded: Button("Restore") { model.restore(row.path) }
            case .busy: EmptyView()
            }
            Button("Stop Tracking") { model.stopTracking(row.path) }
        case .dismissed:
            Button("Add as Project") { model.addAsProject(row.path) }
            Button("Undo “Not a Project”") { model.undo(row.path) }
        case .group(let missing):
            if missing > 0 { Button("Add Group") { model.addGroup(row.path) } }
        case .ghost:
            EmptyView()
        }
        Divider()
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: row.path)]) }
        if row.mark != .plain && row.mark != .ghost {
            Divider()
            Button("Move to Trash…", role: .destructive) { model.requestDelete(row) }
        }
    }

    private var iconStyle: Color {
        if row.isGroup { return row.tint ?? .secondary }
        if case .tracked = row.mark { return .primary }
        return row.mark == .ghost ? Color(white: 0.5).opacity(0.5) : .secondary
    }

    @ViewBuilder
    private var badge: some View {
        switch row.mark {
        case .ghost: capsule("Removed to save space", .gray)
        case .tracked(let role, _): capsule(role, .green)
        case .suggested(let role): capsule(row.showsPath ? role : "Suggested · \(role)", .orange)
        case .dismissed: capsule("Not a project", .gray)
        case .group: capsule("Group", row.tint ?? .gray)
        case .plain: EmptyView()
        }
    }

    private func capsule(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(color.opacity(0.25), in: Capsule())
    }

    @ViewBuilder
    private var controls: some View {
        switch row.mark {
        case .ghost, .plain:
            EmptyView()
        case .tracked(_, let state):
            switch state {
            case .busy(let text):
                ProgressView().controlSize(.small)
                Text(text).font(.caption).foregroundStyle(.secondary)
            case .offloaded:
                Button("Restore") { model.restore(row.path) }.controlSize(.small)
            case .idle:
                Button("Free Space") { model.offload(row.path) }.controlSize(.small)
            }
            Menu {
                Button("Stop Tracking", role: .destructive) { model.stopTracking(row.path) }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize()
        case .suggested:
            Button("Add") { model.add(row.path) }.controlSize(.small)
            Button("Not a Project") { model.notAProject(row.path) }.controlSize(.small)
        case .dismissed:
            Button("Undo") { model.undo(row.path) }.controlSize(.small)
        case .group(let missing):
            if missing > 0 { Button("Add Group") { model.addGroup(row.path) }.controlSize(.small) }
        }
    }
}
