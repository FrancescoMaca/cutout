import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

struct ShelfTabView: View {
    @ObservedObject var shelf: ShelfManager
    @ObservedObject var model: IslandModel
    @ObservedObject var jobs: FileJobCenter
    @ObservedObject var settings: SettingsManager

    @State private var airDropTargeted = false
    @State private var keyMonitor: Any?

    init(shelf: ShelfManager, model: IslandModel) {
        self.shelf = shelf
        self.model = model
        self.jobs = model.environment.fileJobs
        self.settings = model.environment.settings
    }

    var body: some View {
        VStack(spacing: 8) {
            Group {
                if let report = jobs.report {
                    FileReportView(report: report, jobs: jobs)
                } else {
                    files
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .panelCard()
            .overlay {
                let showing = model.isFileDragActive || model.isDropTargeted
                dropZone
                    .opacity(showing ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: showing)
            }

            actions
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .onAppear { shelf.prune(); startKeys() }
        .onDisappear { stopKeys() }
    }

    /// The dashed area files are let go in. It covers the files while a drag is under way.
    private var dropZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.black.opacity(shelf.items.isEmpty ? 0 : 0.55))
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(model.isDropTargeted ? 1 : 0.7),
                              style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                .padding(6)
            VStack(spacing: 6) {
                Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 26))
                Text(model.isDropTargeted ? "Let go to add" : "Drop files here")
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(model.isDropTargeted ? Color.accentColor : .white.opacity(0.85))
        }
        .allowsHitTesting(false)
    }

    /// ⌘A, ⌘C, ⌘V, Esc and ⌫ while the shelf is open.
    private func startKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [shelf] event in
            guard event.window is NotchPanel else { return event }
            let command = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
            switch (event.charactersIgnoringModifiers?.lowercased(), event.keyCode) {
            case ("a", _) where command: shelf.selectAll()
            case ("c", _) where command: shelf.copySelection()
            case ("v", _) where command: shelf.pasteFiles()
            case (_, 53) where !shelf.selection.isEmpty: shelf.clearSelection()
            case (_, 51) where !shelf.selection.isEmpty, (_, 117) where !shelf.selection.isEmpty: shelf.removeSelected()
            default: return event
            }
            return nil
        }
    }

    private func stopKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    @ViewBuilder
    private var files: some View {
        if shelf.items.isEmpty {
            PanelEmptyState(symbolName: "tray", title: "Your shelf is empty",
                            detail: "Drag files onto the notch to keep them here for later.")
                .opacity(model.isFileDragActive || model.isDropTargeted ? 0 : 1)
                .animation(nil, value: model.isFileDragActive || model.isDropTargeted)
        } else {
            ShelfGrid(shelf: shelf, actions: FileActions(jobs: jobs, shelf: shelf),
                      rows: settings.shelfRows)
                .frame(maxHeight: .infinity)
                .panelScrollClip()
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            PanelChip(title: "Add files…", isSelected: false) {
                model.close()
                shelf.chooseFiles()
            }

            Spacer()

            if let notice = shelf.notice {
                Text(notice).font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.7))
            }

            if !shelf.selection.isEmpty {
                Menu {
                    FileActionsMenu(urls: shelf.selectedURLs,
                                    actions: FileActions(jobs: jobs, shelf: shelf), shelf: shelf)
                    Divider()
                    Button("Clear selection") { shelf.clearSelection() }
                } label: {
                    Text("\(shelf.selection.count) selected")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(Color.accentColor.opacity(0.85), in: Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            if !shelf.items.isEmpty {
                PanelChip(title: "Clear", isSelected: false) { shelf.clear() }
            }

            Button {
                let urls = shelf.items.map(\.url)
                model.close()
                shelf.airDrop(urls)
            } label: {
                Label(shelf.items.isEmpty ? "Drop here to AirDrop" : "AirDrop all",
                      systemImage: "dot.radiowaves.up.forward")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 26)
                    .background(airDropTargeted ? Color.accentColor : .white.opacity(0.1), in: Capsule())
            }
            .buttonStyle(IslandControlButtonStyle(hoverScale: 1.04))
            .onDrop(of: [.fileURL], isTargeted: $airDropTargeted) { providers in
                AirDropBatch.send(providers, using: shelf)
            }
        }
    }
}

/// Files arrive one at a time, so they are gathered briefly and sent together.
@MainActor
private final class AirDropBatch {
    private var urls: [URL] = []

    static func send(_ providers: [NSItemProvider], using shelf: ShelfManager) -> Bool {
        let batch = AirDropBatch()
        let accepted = shelf.loadURLs(providers) { url in batch.urls.append(url) }
        if accepted {
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                shelf.airDrop(batch.urls)
            }
        }
        return accepted
    }
}
