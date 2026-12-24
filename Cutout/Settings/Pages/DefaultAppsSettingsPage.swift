import SwiftUI

struct DefaultAppsSettingsPage: View {
    @ObservedObject var settings: SettingsManager

    @State private var typed = ""
    @State private var notice: String?
    @State private var busy = Set<String>()
    /// Bumped after a change, so each row asks macOS again what it uses now.
    @State private var refresh = 0

    @State private var expanded = Set<String>()

    private var added: [String] {
        settings.defaultAppListed.filter { !DefaultApps.categorized.contains($0) }
    }

    private var categories: [DefaultApps.Category] {
        var all = DefaultApps.categories
        if !added.isEmpty {
            all.append(DefaultApps.Category(name: "Added by You", symbol: "plus.square.fill", extensions: added))
        }
        return all
    }

    var body: some View {
        SettingsPage(SettingsCategory.defaultApps.title) {
            ForEach(categories) { category in
                SettingsSection {
                    header(category)
                    if expanded.contains(category.id) {
                        ForEach(category.extensions, id: \.self) { ext in
                            row(for: ext, removable: category.name == "Added by You")
                        }
                    }
                }
            }

            SettingsSection {
                SettingsRow("Add a File Type", detail: "An extension, like toml or tsx.") {
                    HStack(spacing: 6) {
                        TextField("extension", text: $typed)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .frame(width: 130)
                            .onSubmit(add)
                        Button("Add", action: add)
                            .controlSize(.small)
                            .disabled(DefaultApps.extensions(from: typed).isEmpty)
                    }
                }
                if let notice {
                    SettingsRowContainer {
                        Text(notice)
                            .font(SettingsMetrics.detailFont)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } footer: {
                SettingsFooter("Default means macOS decides, and the app it picks is shown beside it. A choice here applies to the whole Mac, like Get Info > Open with > Change All in Finder, and macOS may ask you to confirm. Cutout puts your choices back at launch if an app update takes them over.")
            }
        }
    }

    private func header(_ category: DefaultApps.Category) -> some View {
        let open = expanded.contains(category.id)
        let changed = category.extensions.filter { ext in settings.defaultAppRules.contains { $0.ext == ext } }.count
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                if open { expanded.remove(category.id) } else { expanded.insert(category.id) }
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: category.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(category.name)
                    .font(SettingsMetrics.labelFont)
                Spacer()
                Text(changed > 0 ? "\(changed) changed" : "\(category.extensions.count) types")
                    .font(SettingsMetrics.detailFont)
                    .foregroundStyle(changed > 0 ? Color.accentColor : .secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .padding(.horizontal, SettingsMetrics.rowPadding)
            .frame(height: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
    }

    private func row(for ext: String, removable: Bool) -> some View {
        _ = refresh
        let rule = settings.defaultAppRules.first { $0.ext == ext }
        let system = DefaultApps.current(for: ext)
        let siblings = DefaultApps.siblings(of: ext)
        let known = DefaultApps.type(for: ext) != nil
        let inEffect = rule.map(DefaultApps.isInEffect) ?? true

        var tip = ""
        if !known {
            tip = "macOS doesn't know this extension."
        } else if let rule, !inEffect {
            tip = "macOS is using \(system.map(DefaultApps.name(of:)) ?? "another app") for this right now. \(rule.appName) is set here."
        } else if !siblings.isEmpty {
            tip = "Also changes \(siblings.map { ".\($0)" }.joined(separator: ", "))"
        }

        return VStack(spacing: 0) {
            SettingsSeparator()
            HStack(spacing: 8) {
                Text(".\(ext)")
                    .font(.system(size: 13, design: .monospaced))
                if !inEffect {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                }
                Spacer(minLength: 8)
                menu(for: ext, rule: rule, system: system, known: known)
            }
            .padding(.horizontal, SettingsMetrics.rowPadding)
            .frame(height: 32)
        }
        .help(tip)
        .contextMenu {
            if removable {
                Button("Remove from List") {
                    reset(rule, ext: ext)
                    settings.defaultAppListed.removeAll { $0 == ext }
                }
            }
        }
    }

    private func menu(for ext: String, rule: DefaultAppRule?, system: URL?, known: Bool) -> some View {
        Menu {
            Button {
                reset(rule, ext: ext)
            } label: {
                Text(rule == nil ? "Default" + (system.map { " (\(DefaultApps.name(of: $0)))" } ?? "") : "Default")
            }
            let apps = DefaultApps.candidates(for: ext)
            if !apps.isEmpty { Divider() }
            ForEach(apps, id: \.path) { app in
                Button {
                    choose(app, for: ext)
                } label: {
                    Text(DefaultApps.name(of: app) + (rule?.appPath == app.path ? "  ✓" : ""))
                }
            }
            Divider()
            Button("Other…") {
                if let app = DefaultApps.chooseApp() { choose(app, for: ext) }
            }
        } label: {
            HStack(spacing: 6) {
                if let icon = rule.map({ NSWorkspace.shared.icon(forFile: $0.appPath) }) ?? system.map({ NSWorkspace.shared.icon(forFile: $0.path) }) {
                    Image(nsImage: icon).resizable().frame(width: 15, height: 15)
                }
                Text(rule?.appName ?? (system.map { "Default · \(DefaultApps.name(of: $0))" } ?? "Default"))
                    .font(.system(size: 12))
                    .lineLimit(1)
            }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(busy.contains(ext) || !known)
    }

    private func add() {
        for ext in DefaultApps.extensions(from: typed) where !settings.defaultAppListed.contains(ext) {
            settings.defaultAppListed.append(ext)
        }
        typed = ""
    }

    private func choose(_ app: URL, for ext: String) {
        busy.insert(ext)
        notice = nil
        Task {
            let (made, failed) = await DefaultApps.apply(app: app, to: [ext], existing: settings.defaultAppRules)
            settings.defaultAppRules = settings.defaultAppRules.filter { $0.ext != ext } + made
            if !failed.isEmpty { notice = "macOS wouldn't set .\(ext) to \(DefaultApps.name(of: app))." }
            busy.remove(ext)
            refresh += 1
        }
    }

    /// Back to what macOS decides on its own.
    private func reset(_ rule: DefaultAppRule?, ext: String) {
        guard let rule else { return }
        settings.defaultAppRules.removeAll { $0.ext == ext }
        busy.insert(ext)
        Task {
            await DefaultApps.restore(rule)
            busy.remove(ext)
            refresh += 1
        }
    }
}
