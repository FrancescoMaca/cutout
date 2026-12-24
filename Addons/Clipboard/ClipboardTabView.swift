import SwiftUI
import AppKit
import Combine

private enum ClipboardFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case text = "Text"
    case links = "Links"
    case images = "Images"
    case files = "Files"
    case pinned = "Pinned"

    var id: String { rawValue }

    func includes(_ item: ClipboardItem) -> Bool {
        switch self {
        case .all: return true
        case .text: return item.kind == .text
        case .links: return item.kind == .link
        case .images: return item.kind == .image
        case .files: return item.kind == .files
        case .pinned: return item.isPinned
        }
    }
}

struct ClipboardTabView: View {
    @ObservedObject var manager: ClipboardManager
    let host: CutoutAddonHost
    @State private var copiedID: UUID?
    @State private var query = ""
    @State private var filter = ClipboardFilter.all
    @FocusState private var searchFocused: Bool

    init(manager: ClipboardManager, host: CutoutAddonHost) {
        self.manager = manager
        self.host = host
    }

    private var results: [ClipboardItem] {
        manager.sortedItems(matching: query).filter { filter.includes($0) }
    }

    /// The same margin down both sides, which also clears the island's rounded bottom corners.
    private static let margin: CGFloat = 18

    var body: some View {
        VStack(spacing: 10) {
            toolbar
            filters

            if manager.hasSensitiveItems {
                sensitiveNotice
            }

            if manager.items.isEmpty {
                PanelEmptyState(symbolName: "doc.on.clipboard", title: "Nothing copied yet",
                                detail: "Text, links, images and files you copy will appear here.")
            } else if results.isEmpty {
                PanelEmptyState(symbolName: "magnifyingglass", title: "No matches")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 6) {
                        ForEach(results) { item in
                            ClipboardRow(
                                item: item,
                                thumbnail: item.kind == .image ? manager.thumbnail(for: item) : nil,
                                isCopied: copiedID == item.id,
                                masksText: manager.hidesSensitiveText,
                                copy: { copy(item) },
                                togglePin: { manager.togglePin(item) },
                                remove: { manager.remove(item) }
                            )
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: ClipboardRow.cornerRadius, style: .continuous))
            }
        }
        .padding(.horizontal, Self.margin)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .onChange(of: searchFocused) { _, isFocused in
            if isFocused { host.holdIslandOpen() } else { host.releaseIslandHold() }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white.opacity(0.45))
                TextField(manager.isPaused ? "Search (recording paused)" : "Search clipboard", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                if !query.isEmpty {
                    PanelIconButton(symbolName: "xmark.circle.fill", label: "Clear search") { query = "" }
                }
            }
            .font(.system(size: 12.5, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(.white.opacity(0.08), in: Capsule())

            toolbarButton(
                symbolName: manager.isPaused ? "play.fill" : "pause.fill",
                label: manager.isPaused ? "Resume recording" : "Pause recording",
                isActive: manager.isPaused
            ) { manager.isPaused.toggle() }
            toolbarButton(symbolName: "trash", label: "Clear unpinned items") { manager.clearUnpinned() }
        }
    }

    private var sensitiveNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            Text("Possible sensitive information found in this clipboard")
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .background(Color.orange.opacity(0.16), in: Capsule())
        .help("Kept in memory only. It is never written to disk.")
        .accessibilityElement(children: .combine)
    }

    /// A circle as tall as the search field.
    private func toolbarButton(symbolName: String, label: String, isActive: Bool = false,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isActive ? Color.orange : .white.opacity(0.75))
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(SubtleHoverButtonStyle(pressedScale: 0.92, hoverScale: 1.05, cornerRadius: 16))
        .help(label)
        .accessibilityLabel(label)
    }

    private var filters: some View {
        HStack(spacing: 6) {
            ForEach(ClipboardFilter.allCases) { option in
                PanelChip(title: option.rawValue, isSelected: filter == option) { filter = option }
            }
            Spacer(minLength: 0)
        }
    }

    private func copy(_ item: ClipboardItem) {
        manager.copy(item)
        copiedID = item.id
        Task {
            try? await Task.sleep(for: .seconds(1))
            if copiedID == item.id { copiedID = nil }
        }
    }
}

/// One thing that was copied. Clicking it copies it again.
private struct ClipboardRow: View {
    static let cornerRadius: CGFloat = 13

    let item: ClipboardItem
    let thumbnail: NSImage?
    let isCopied: Bool
    let masksText: Bool
    let copy: () -> Void
    let togglePin: () -> Void
    let remove: () -> Void
    /// Not private, so that the list can still create a row.
    @State var isHovered = false

    var body: some View {
        HStack(spacing: 4) {
            Button(action: copy) {
                HStack(spacing: 11) {
                    tile

                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 12.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(item.kind == .files ? .middle : .tail)
                        Text(subtitle)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(isCopied ? Color.green : .white.opacity(0.45))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.leading, 9)
                .frame(height: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(IslandControlButtonStyle(pressedScale: 0.99, hoverScale: 1, hoverBackgroundOpacity: 0))
            .accessibilityLabel("Copy \(title)")

            actions
        }
        .padding(.trailing, 10)
        .background(.white.opacity(isHovered ? 0.12 : 0.065),
                    in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
    }

    /// Shown under the pointer. A pinned item keeps its pin showing. The room is always held, so
    /// the text doesn't move.
    private var actions: some View {
        HStack(spacing: 4) {
            PanelIconButton(symbolName: item.isPinned ? "pin.fill" : "pin",
                            label: item.isPinned ? "Unpin" : "Pin", isActive: item.isPinned,
                            action: togglePin)
                .opacity(isHovered || item.isPinned ? 1 : 0)
            PanelIconButton(symbolName: "xmark", label: "Remove", action: remove)
                .opacity(isHovered ? 1 : 0)
        }
    }

    /// A picture of the copied image, or a symbol in a color for its kind.
    private var tile: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        return ZStack {
            if let thumbnail, !isCopied {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
            } else {
                shape.fill(tint.opacity(0.18))
                Image(systemName: isCopied ? "checkmark" : (item.isSensitive ? "exclamationmark.triangle.fill" : item.symbolName))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: 30, height: 30)
        .clipShape(shape)
    }

    private var tint: Color {
        if isCopied { return .green }
        if item.isSensitive { return .orange }
        switch item.kind {
        case .text: return .white
        case .link: return .cyan
        case .image: return .purple
        case .files: return .orange
        }
    }

    /// Links read better without "https://" in front. Sensitive text stays covered until the
    /// pointer is on it.
    private var title: String {
        if item.isSensitive && masksText && !isHovered { return "••••••••••••" }
        guard item.kind == .link else { return item.preview }
        let text = item.preview
        guard let scheme = text.range(of: "://") else { return text }
        return String(text[scheme.upperBound...])
    }

    private var subtitle: String {
        if isCopied { return "Copied" }
        if let kind = item.sensitiveKinds.first {
            return ["Possible " + kind.title.lowercased(), "memory only"].joined(separator: " · ")
        }
        return [item.sourceApp, Self.age(of: item.date)].compactMap { $0 }.joined(separator: " · ")
    }

    private static func age(of date: Date) -> String {
        let seconds = Date().timeIntervalSince(date)
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if seconds < 86_400 { return "\(Int(seconds / 3600)) hr ago" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}
