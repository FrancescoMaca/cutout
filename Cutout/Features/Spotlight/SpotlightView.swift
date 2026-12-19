//
//  SpotlightView.swift
//  Cutout
//
//  The search box, in the middle of the screen. Its background is the island's: solid black or glass,
//  whichever the user picked.
//

import SwiftUI
import AppKit
import Combine

@MainActor
final class SpotlightState: ObservableObject {
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            selected = 0
            search.update(query)
        }
    }
    @Published var focusToken = 0
    /// 1 once the box is on screen, which is what lets a click away put it away.
    @Published var content: CGFloat = 0
    @Published private(set) var selected = 0
    /// Goes up when the selection moves by key, so that the list scrolls to follow it.
    @Published private(set) var scrollToken = 0

    let search = SpotlightSearch()
    private var cancellables = Set<AnyCancellable>()
    private var icons: [String: NSImage] = [:]

    private(set) var theme = IslandTheme.smoked
    private(set) var clarity = 0.6
    /// Apple's clear glass, which bends what is behind it. Needs macOS 26.
    var liquid = false
    var onClose: () -> Void = {}
    var onOpen: (SpotlightResult, Bool) -> Void = { _, _ in }

    init() {
        // The view watches this object, so what the search finds has to pass through it.
        search.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    func prepare(theme: IslandTheme, clarity: Double, searchesPhoneApps: Bool, webEngine: WebSearchEngine) {
        self.theme = theme
        self.clarity = clarity
        search.searchesPhoneApps = searchesPhoneApps
        search.webEngine = webEngine
        content = 0
        query = ""
        selected = 0
        search.loadRecents()
        objectWillChange.send()
    }

    /// Writes the answer after the "=" that was typed.
    @discardableResult
    func acceptGhost() -> Bool {
        guard let ghost = search.ghost else { return false }
        query += ghost
        return true
    }

    var results: [SpotlightResult] { search.results }

    func move(by step: Int) {
        let count = results.count
        guard count > 0 else { return }
        selected = (selected + step + count) % count
        scrollToken += 1
    }

    func openSelected(reveal: Bool) {
        guard results.indices.contains(selected) else { return }
        onOpen(results[selected], reveal)
    }

    func select(_ result: SpotlightResult) {
        if let index = results.firstIndex(of: result) { selected = index }
    }

    /// The icon macOS shows for the item, kept so that it isn't looked up again on every redraw.
    func icon(for result: SpotlightResult) -> NSImage {
        if let cached = icons[result.id] { return cached }
        let image = NSWorkspace.shared.icon(forFile: result.url.path)
        image.size = NSSize(width: 34, height: 34)
        icons[result.id] = image
        return image
    }
}

struct SpotlightView: View {
    @ObservedObject var state: SpotlightState
    @FocusState private var focused: Bool

    static let boxSize = CGSize(width: 600, height: 60)
    private static let rowHeight: CGFloat = 48
    private static let headerHeight: CGFloat = 26
    private static let listLimit: CGFloat = 430

    var body: some View {
        ZStack(alignment: .top) {
            // A click anywhere in the window outside the box puts it away.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { state.onClose() }

            VStack(spacing: 8) {
                searchBox
                    .frame(width: Self.boxSize.width, height: Self.boxSize.height)
                resultsCard
                    .frame(width: Self.boxSize.width)
            }
            .padding(.top, SpotlightController.boxTopInset)
        }
        .frame(width: SpotlightController.panelSize.width, height: SpotlightController.panelSize.height, alignment: .top)
        .onChange(of: state.focusToken) { _ in focused = true }
    }

    // MARK: - The box

    private var searchBox: some View {
        ZStack {
            background(radius: 22)
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                ZStack(alignment: .leading) {
                    // What Tab would fill in, drawn in grey where the typing ends.
                    if let ghost = state.search.ghost {
                        HStack(spacing: 0) {
                            Text(state.query).opacity(0)
                            Text(ghost).foregroundStyle(.white.opacity(0.35))
                            Text("  ⇥").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.3))
                        }
                        .font(.system(size: 22, weight: .regular))
                        .lineLimit(1)
                        .allowsHitTesting(false)
                    }
                    TextField("Search apps and files", text: $state.query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(.white)
                        .focused($focused)
                        .onExitCommand { state.onClose() }
                }
                if state.search.query.hasPrefix {
                    Text(state.search.query.scope.title)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(Color.accentColor.opacity(0.85), in: Capsule())
                        .foregroundStyle(.white)
                        .transition(.opacity)
                } else if state.search.isSearching {
                    ProgressView().controlSize(.small).colorScheme(.dark)
                }
            }
            .padding(.horizontal, 20)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(.white.opacity(0.1), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.35), radius: 20, y: 8)
    }

    // MARK: - The results

    private var listHeight: CGFloat {
        let sections = state.search.sections
        let rows = CGFloat(sections.reduce(0) { $0 + $1.results.count })
        // Headers only show when there is more than one kind of result.
        let headers = sections.count > 1 || sections.first?.group == .recent ? CGFloat(sections.count) : 0
        return min(Self.listLimit, rows * Self.rowHeight + headers * Self.headerHeight + 12)
    }

    @ViewBuilder
    private var resultsCard: some View {
        let sections = state.search.sections
        if !sections.isEmpty {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(sections) { section in
                            if sections.count > 1 || section.group == .recent {
                                Text(section.group.rawValue)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.45))
                                    .padding(.horizontal, 10)
                                    .frame(height: Self.headerHeight, alignment: .bottom)
                            }
                            ForEach(section.results) { result in
                                SpotlightRow(result: result, state: state,
                                             isSelected: state.results.indices.contains(state.selected)
                                                && state.results[state.selected].id == result.id)
                                    .id(result.id)
                            }
                        }
                    }
                    .padding(6)
                }
                .frame(height: listHeight)
                .onChange(of: state.scrollToken) { _ in
                    if state.results.indices.contains(state.selected) {
                        proxy.scrollTo(state.results[state.selected].id)
                    }
                }
            }
            .background(card)
        } else if !state.search.query.isEmpty, !state.search.isSearching, state.search.query.scope != .web {
            VStack(spacing: 4) {
                Text("No results for “\(state.search.query.text)”")
                    .font(.system(size: 14, weight: .semibold))
                Text("Narrow it with app: file: folder: video: audio: image: doc: pdf: ios: web: calc:")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .foregroundStyle(.white.opacity(0.85))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(card)
        }
    }

    private var card: some View {
        background(radius: 20)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(.white.opacity(0.1), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
    }

    /// Solid black or the island's own glass, whichever is chosen for the island.
    @ViewBuilder
    private func background(radius: CGFloat) -> some View {
        let theme = state.theme
        if state.liquid, #available(macOS 26.0, *) {
            ZStack {
                // A whisper of shade keeps white text readable over bright wallpapers.
                Color.black.opacity(0.1)
                Color.clear.glassEffect(.clear, in: .rect(cornerRadius: radius))
            }
        } else {
        ZStack {
            if theme.isGlass {
                SpotlightGlass(material: theme.material)
            }
            Color.black.opacity(theme.isGlass ? theme.bottomShade(clarity: state.clarity) : 1)
            if theme.isGlass {
                LinearGradient(colors: [.white.opacity(theme.sheen * 0.6), .clear], startPoint: .top, endPoint: .bottom)
            }
        }
        }
    }
}

private struct SpotlightRow: View {
    let result: SpotlightResult
    @ObservedObject var state: SpotlightState
    let isSelected: Bool
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(shownTitle)
                    .font(result.kind == .calc ? .system(size: 17, weight: .semibold, design: .rounded)
                                               : .system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(result.subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if isSelected {
                Text(hint)

                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .frame(height: 48)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.white.opacity(isSelected ? 0.16 : (isHovered ? 0.07 : 0)))
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture {
            state.select(result)
            state.onOpen(result, NSEvent.modifierFlags.contains(.command))
        }
    }

    private var hint: String {
        switch result.kind {
        case .calc: return "↩ Copy"
        case .web: return "↩ Open in browser"
        case .phoneApp: return "↩ App Store"
        default: return "↩ Open   ⌘↩ Show in Finder"
        }
    }

    /// An equation answer has its unknown in the icon, so only the value is written.
    private var shownTitle: String {
        guard result.symbol != nil, let range = result.title.range(of: " = ") else { return result.title }
        return String(result.title[range.upperBound...])
    }

    /// The unknown with its number lowered beside it, centred in a dark tile.
    private func symbolIcon(_ symbol: String) -> some View {
        let digits = symbol.unicodeScalars.filter { (0x2080...0x2089).contains($0.value) }
            .map { String($0.value - 0x2080) }.joined()
        let base = String(symbol.unicodeScalars.filter { !(0x2080...0x2089).contains($0.value) })
        let name = Text(base).font(.system(size: 19, weight: .semibold, design: .serif).italic())
        let label = digits.isEmpty ? name
            : name + Text(digits).font(.system(size: 11, weight: .bold, design: .rounded)).baselineOffset(-3)
        return label
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    @ViewBuilder
    private var icon: some View {
        if let symbol = result.symbol {
            symbolIcon(symbol)
        } else if result.kind == .calc {
            Image(systemName: "equal.square.fill").font(.system(size: 26)).foregroundStyle(Color.accentColor)
        } else if result.kind == .web {
            Image(systemName: "globe").font(.system(size: 24)).foregroundStyle(.white.opacity(0.85))
        } else if let artwork = result.artworkURL {
            AsyncImage(url: artwork) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Color.white.opacity(0.1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else if result.kind == .phoneApp {
            Image(systemName: "iphone").font(.system(size: 20))
        } else {
            Image(nsImage: state.icon(for: result))
        }
    }
}

/// How the search box is painted.
enum SpotlightLook: String, CaseIterable, Identifiable {
    case island, liquid, tinted, frosted, solid

    var id: String { rawValue }

    static var liquidAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    var title: String {
        switch self {
        case .island: return "Like Island"
        case .liquid: return "Liquid"
        case .tinted: return "Glass"
        case .frosted: return "Frosted"
        case .solid: return "Opaque"
        }
    }

    /// Nil follows the island.
    var theme: IslandTheme? {
        switch self {
        case .island, .liquid: return nil
        case .tinted: return .smoked
        case .frosted: return .frosted
        case .solid: return .black
        }
    }
}

/// The blur of what is behind the window, which the glass backgrounds are made of.
private struct SpotlightGlass: NSViewRepresentable {
    let material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}
