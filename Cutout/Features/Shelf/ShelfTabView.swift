import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

struct ShelfTabView: View {
    @ObservedObject var shelf: ShelfManager
    @ObservedObject var model: IslandModel

    @State private var airDropTargeted = false

    init(shelf: ShelfManager, model: IslandModel) {
        self.shelf = shelf
        self.model = model
    }

    var body: some View {
        VStack(spacing: 8) {
            files
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .panelCard()
                .overlay {
                    if model.isDropTargeted {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    }
                }

            actions
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .onAppear { shelf.prune() }
    }

    @ViewBuilder
    private var files: some View {
        if shelf.items.isEmpty {
            PanelEmptyState(symbolName: "tray", title: "Your shelf is empty",
                            detail: "Drag files onto the notch to keep them here for later.")
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(shelf.items) { item in
                        ShelfFileView(item: item, shelf: shelf)
                    }
                }
                .padding(.horizontal, 8)
                .frame(maxHeight: .infinity)
            }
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

private struct ShelfFileView: View {
    let item: ShelfItem
    let shelf: ShelfManager
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 44, height: 44)
            Text(item.name)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(2)
                .truncationMode(.middle)
                .multilineTextAlignment(.center)
                .frame(height: 26, alignment: .top)
        }
        .frame(width: 76)
        .padding(.vertical, 6)
        .background(.white.opacity(isHovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if isHovered {
                Button { shelf.remove(item) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Remove from shelf (keeps the file)")
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) { shelf.open(item) }
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .contextMenu {
            Button("Open") { shelf.open(item) }
            Button("Show in Finder") { shelf.reveal(item) }
            Button("AirDrop") { shelf.airDrop([item.url]) }
            Divider()
            Button("Remove from shelf") { shelf.remove(item) }
        }
        .help("\(item.name). Double-click to open, drag to move it into an app.")
    }
}
