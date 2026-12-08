import SwiftUI
import Combine

struct ActionsTabView: View {
    private enum Section: String, CaseIterable {
        case apps = "Apps"
        case shortcuts = "Shortcuts"
    }

    @ObservedObject var keepAwake: KeepAwakeManager
    @ObservedObject var launcher: AppLauncherManager
    @ObservedObject var shortcuts: ShortcutsManager
    @ObservedObject var model: IslandModel

    @State private var section = Section.apps
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    init(keepAwake: KeepAwakeManager, launcher: AppLauncherManager,
         shortcuts: ShortcutsManager, model: IslandModel) {
        self.keepAwake = keepAwake
        self.launcher = launcher
        self.shortcuts = shortcuts
        self.model = model
    }

    var body: some View {
        VStack(spacing: 6) {
            keepAwakeRow
            searchRow
            if section == .apps { appList } else { shortcutList }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .onAppear { launcher.refresh() }
        .onChange(of: searchFocused) { _, isFocused in
            if isFocused { model.holdOpen = true }
        }
        .onChange(of: section) { _, value in
            if value == .shortcuts { shortcuts.refresh() }
        }
    }

    private var keepAwakeRow: some View {
        HStack(spacing: 6) {
            Image(systemName: keepAwake.isActive ? "cup.and.saucer.fill" : "cup.and.saucer")
                .foregroundStyle(keepAwake.isActive ? Color.orange : .white.opacity(0.6))

            if let end = keepAwake.endDate {
                HStack(spacing: 4) {
                    Text("Awake for")
                    Text(end, style: .timer).monospacedDigit()
                }
            } else {
                Text(keepAwake.isActive ? "Staying awake" : (keepAwake.errorMessage ?? "Keep awake"))
            }

            Spacer()

            if keepAwake.isActive {
                chip("Off") { keepAwake.deactivate() }
            } else {
                chip("30 m") { keepAwake.activate(minutes: 30) }
                chip("1 h") { keepAwake.activate(minutes: 60) }
                chip("∞") { keepAwake.activate() }
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 10)
        .frame(height: 32)
        .panelCard(cornerRadius: 10)
    }

    private func chip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .frame(minWidth: 34, minHeight: 20)
                .background(.white.opacity(0.1), in: Capsule())
        }
        .buttonStyle(IslandControlButtonStyle())
    }

    private var searchRow: some View {
        HStack(spacing: 6) {
            ForEach(Section.allCases, id: \.self) { value in
                Button { section = value } label: {
                    Text(value.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(.white.opacity(section == value ? 0.14 : 0), in: Capsule())
                }
                .buttonStyle(IslandControlButtonStyle())
            }

            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.white.opacity(0.45))
                TextField("Search", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit(runFirstResult)
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 8)
            .frame(height: 24)
            .panelCard(cornerRadius: 8)
        }
    }

    private func runFirstResult() {
        if section == .apps {
            if let app = launcher.results(for: query).first { launch(app) }
        } else if let name = filteredShortcuts.first {
            shortcuts.run(name)
        }
    }

    private func launch(_ app: LaunchableApp) {
        launcher.launch(app)
        query = ""
        searchFocused = false
        model.close()
    }

    private var appList: some View {
        ScrollView(showsIndicators: false) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 6), spacing: 4) {
                ForEach(launcher.results(for: query)) { app in
                    Button { launch(app) } label: {
                        VStack(spacing: 3) {
                            Image(nsImage: launcher.icon(for: app))
                                .resizable()
                                .frame(width: 30, height: 30)
                            Text(app.name)
                                .font(.system(size: 9, weight: .medium))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .overlay(alignment: .topTrailing) {
                            if launcher.favorites.contains(app.id) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 7))
                                    .foregroundStyle(.yellow)
                                    .padding(3)
                            }
                        }
                    }
                    .buttonStyle(SubtleHoverButtonStyle(hoverScale: 1.06))
                    .contextMenu {
                        Button(launcher.favorites.contains(app.id) ? "Remove from favorites" : "Add to favorites") {
                            launcher.toggleFavorite(app)
                        }
                    }
                    .help("\(app.name). Right-click to favorite.")
                }
            }
        }
        .panelScrollClip()
    }

    private var filteredShortcuts: [String] {
        query.isEmpty ? shortcuts.names : shortcuts.names.filter { $0.localizedCaseInsensitiveContains(query) }
    }

    @ViewBuilder
    private var shortcutList: some View {
        if shortcuts.isLoading && shortcuts.names.isEmpty {
            ProgressView().controlSize(.small).frame(maxHeight: .infinity)
        } else if filteredShortcuts.isEmpty {
            PanelEmptyState(symbolName: "square.stack.3d.up", title: shortcuts.message ?? "No shortcuts found")
        } else {
            ScrollView(showsIndicators: false) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 2), spacing: 4) {
                    ForEach(filteredShortcuts, id: \.self) { name in
                        Button { shortcuts.run(name) } label: {
                            HStack {
                                if shortcuts.running.contains(name) {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "play.fill").font(.system(size: 9))
                                }
                                Text(name).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 9)
                            .frame(height: 28)
                        }
                        .buttonStyle(SubtleHoverButtonStyle())
                        .panelCard(cornerRadius: 9)
                    }
                }
            }
            .panelScrollClip()
            if let message = shortcuts.message {
                Text(message).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5))
            }
        }
    }
}
