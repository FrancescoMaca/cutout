import SwiftUI
import UniformTypeIdentifiers

/// A dashboard of the apps the user picked. Clicking one opens it. The + shows the apps
/// installed on the Mac to pick from, with a way to add one from anywhere else.
struct QuickLaunchTabView: View {
    let model: IslandModel
    @ObservedObject private var settings: SettingsManager
    @ObservedObject private var launcher: AppLauncherManager

    @State private var isPicking = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    init(model: IslandModel) {
        self.model = model
        self.settings = model.environment.settings
        self.launcher = model.environment.launcher
    }

    private var chosen: [LaunchableApp] {
        settings.quickLaunchApps.map { path in
            let url = URL(fileURLWithPath: path)
            return LaunchableApp(url: url, name: url.deletingPathExtension().lastPathComponent)
        }
    }

    private var installed: [LaunchableApp] {
        query.isEmpty ? launcher.apps : launcher.apps.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 6)

    var body: some View {
        Group {
            if isPicking {
                picker
            } else if settings.quickLaunchApps.isEmpty {
                VStack(spacing: 10) {
                    PanelEmptyState(
                        symbolName: "square.grid.3x3.fill",
                        title: "No apps yet",
                        detail: "Add the apps you open most, then open them from here."
                    )
                    PanelChip(title: "Add apps", isSelected: false, action: startPicking)
                }
            } else {
                dashboard
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 12)
        .onAppear { launcher.refresh() }
        .onChange(of: searchFocused) { _, isFocused in
            if isFocused { model.holdOpen = true }
        }
    }

    // MARK: - Dashboard

    private var dashboard: some View {
        ScrollView(showsIndicators: false) {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(chosen) { app in
                    tile(for: app)
                }
                addTile
            }
        }
        .panelScrollClip()
    }

    private func tile(for app: LaunchableApp) -> some View {
        let exists = FileManager.default.fileExists(atPath: app.id)

        return Button {
            guard exists else { return }
            launcher.launch(app)
            model.close()
        } label: {
            VStack(spacing: 4) {
                Image(nsImage: launcher.icon(for: app))
                    .resizable()
                    .frame(width: 36, height: 36)
                    .opacity(exists ? 1 : 0.35)
                Text(app.name)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 66)
        }
        .buttonStyle(SubtleHoverButtonStyle(hoverScale: 1.06))
        .contextMenu {
            Button("Remove from Quick Launch") { remove(app) }
        }
        .help(exists ? "\(app.name). Right-click to remove." : "\(app.name) can't be found. Right-click to remove it.")
        .accessibilityLabel("Open \(app.name)")
    }

    private var addTile: some View {
        Button(action: startPicking) {
            VStack(spacing: 4) {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text("Add")
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.7))
            .frame(maxWidth: .infinity, minHeight: 66)
        }
        .buttonStyle(SubtleHoverButtonStyle(hoverScale: 1.06))
        .help("Add apps")
    }

    // MARK: - Picking

    private var picker: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.white.opacity(0.45))
                    TextField("Search apps", text: $query)
                        .textFieldStyle(.plain)
                        .focused($searchFocused)
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 8)
                .frame(height: 24)
                .panelCard(cornerRadius: 8)

                PanelChip(title: "Other app…", isSelected: false, action: chooseOtherApp)
                    .help("Add an app that isn't in the list")
                PanelChip(title: "Done", isSelected: true, action: stopPicking)
            }

            if installed.isEmpty {
                PanelEmptyState(symbolName: "magnifyingglass", title: "No apps found")
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(installed) { app in
                            pickerTile(for: app)
                        }
                    }
                }
                .panelScrollClip()
            }
        }
    }

    private func pickerTile(for app: LaunchableApp) -> some View {
        let isAdded = settings.quickLaunchApps.contains(app.id)

        return Button { toggle(app) } label: {
            VStack(spacing: 4) {
                Image(nsImage: launcher.icon(for: app))
                    .resizable()
                    .frame(width: 32, height: 32)
                    .overlay(alignment: .bottomTrailing) {
                        if isAdded {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(.white, .green)
                                .offset(x: 4, y: 4)
                        }
                    }
                Text(app.name)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(.white.opacity(isAdded ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(SubtleHoverButtonStyle(hoverScale: 1.04))
        .help(isAdded ? "\(app.name). Click to remove." : "\(app.name). Click to add.")
        .accessibilityLabel(app.name)
        .accessibilityAddTraits(isAdded ? .isSelected : [])
    }

    private func startPicking() {
        launcher.refresh()
        query = ""
        withAnimation(IslandModel.spring) { isPicking = true }
    }

    private func stopPicking() {
        searchFocused = false
        query = ""
        withAnimation(IslandModel.spring) { isPicking = false }
    }

    private func toggle(_ app: LaunchableApp) {
        if settings.quickLaunchApps.contains(app.id) {
            settings.quickLaunchApps.removeAll { $0 == app.id }
        } else {
            settings.quickLaunchApps.append(app.id)
        }
    }

    private func remove(_ app: LaunchableApp) {
        withAnimation(IslandModel.spring) {
            settings.quickLaunchApps.removeAll { $0 == app.id }
        }
    }

    /// For an app that isn't in the list, such as one kept in another folder or on a drive.
    private func chooseOtherApp() {
        // The island steps aside for the file picker, as it does for the shelf.
        model.close()

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add to Quick Launch"
        NSApp.activate(ignoringOtherApps: true)

        if panel.runModal() == .OK {
            var paths = settings.quickLaunchApps
            for url in panel.urls where !paths.contains(url.path) {
                paths.append(url.path)
            }
            settings.quickLaunchApps = paths
        }
        isPicking = false
        model.open(.launch)
    }
}
