import SwiftUI

struct DefaultAppsSettingsPage: View {
    @ObservedObject var settings: SettingsManager

    @State private var typed = ""
    @State private var query = ""
    @State private var adding = false
    @State private var resetting: DefaultApps.Category?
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

    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Whether a file type matches what's typed: by extension, or by the app it opens with.
    private func matches(_ ext: String) -> Bool {
        guard searching else { return true }
        let word = query.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        if ext.contains(word) { return true }
        let rule = settings.defaultAppRules.first { $0.ext == ext }
        let app = rule?.appName ?? DefaultApps.current(for: ext).map(DefaultApps.name(of:)) ?? ""
        return app.lowercased().contains(word)
    }

    var body: some View {
        SettingsPage(SettingsCategory.defaultApps.title) {
            HStack(spacing: 10) {
                SettingsSearchField(prompt: "Search File Types or Apps", text: $query)
                Button { adding = true } label: { Label("Add File Type…", systemImage: "plus") }
            }

            let shown = categories.filter { category in category.extensions.contains(where: matches) }
            ForEach(shown) { category in
                SettingsSection {
                    header(category)
                    if expanded.contains(category.id) || searching {
                        ForEach(category.extensions.filter(matches), id: \.self) { ext in
                            row(for: ext, removable: category.name == "Added by You")
                        }
                    }
                }
            }
            if shown.isEmpty {
                SettingsSection {
                    SettingsRow("No Matches", detail: "No file type or app is called “\(query)”.") { EmptyView() }
                }
            }

            if let notice {
                SettingsSection { SettingsNoticeRow(message: notice) }
            }

            SettingsFooter("Default means macOS decides, and the app it picks is shown beside it. A choice here applies to the whole Mac, and macOS may ask you to confirm.")
            SettingsAboutLink("How this works", points: [
                "A choice works like Get Info > Open with > Change All in Finder.",
                "Cutout puts your choices back at launch if an app update takes them over.",
                "Choosing Default hands the decision back to macOS."
            ])
        }
        .sheet(isPresented: $adding) { AddFileTypeSheet(settings: settings) }
        .confirmationDialog("Reset \(resetting?.name ?? "")?", isPresented: Binding(get: { resetting != nil }, set: { if !$0 { resetting = nil } }),
                            titleVisibility: .visible) {
            Button("Reset to macOS Defaults", role: .destructive) {
                if let category = resetting {
                    for ext in category.extensions { reset(settings.defaultAppRules.first { $0.ext == ext }, ext: ext) }
                }
                resetting = nil
            }
        } message: {
            Text("Every file type in this group goes back to the app macOS picks on its own.")
        }
    }

    private func header(_ category: DefaultApps.Category) -> some View {
        let open = expanded.contains(category.id)
        let changed = category.extensions.filter { ext in settings.defaultAppRules.contains { $0.ext == ext } }.count
        return HStack(spacing: 0) {
            Button {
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
                Text(changed > 0 ? "\(changed) of \(category.extensions.count) changed" : "\(category.extensions.count) types")
                    .font(SettingsMetrics.detailFont)
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(open ? 90 : 0))
            }
            .padding(.leading, SettingsMetrics.rowPadding)
            .frame(height: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
            Menu {
                Button("Reset to macOS Defaults…", role: .destructive) { resetting = category }
                    .disabled(changed == 0)
            } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .padding(.horizontal, SettingsMetrics.rowPadding)
            .accessibilityLabel("More options for \(category.name)")
        }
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


/// Adds file types to the list, with the problems with what was typed said plainly.
private struct AddFileTypeSheet: View {
    @ObservedObject var settings: SettingsManager
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""

    private var parsed: [String] { DefaultApps.extensions(from: typed) }
    private var new: [String] { parsed.filter { !settings.defaultAppListed.contains($0) && !DefaultApps.categorized.contains($0) } }

    private var problem: String? {
        guard !typed.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        if parsed.isEmpty { return "Type the extension, like toml or tsx." }
        if let bad = parsed.first(where: { $0.rangeOfCharacter(from: CharacterSet.alphanumerics.inverted) != nil }) {
            return "“.\(bad)” has characters an extension can't have."
        }
        if new.isEmpty { return "That is already on the list." }
        if let unknown = new.first(where: { DefaultApps.type(for: $0) == nil }) {
            return "macOS doesn't know “.\(unknown)”, so its app can't be changed."
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add File Types").font(.system(size: 17, weight: .semibold))
            Text("Type one or more extensions, separated by spaces or commas.")
                .font(SettingsMetrics.detailFont).foregroundStyle(.secondary)
            TextField("toml, tsx", text: $typed)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
                .onSubmit(add)
            Text(problem ?? (new.isEmpty ? " " : "Adds " + new.map { ".\($0)" }.joined(separator: " ")))
                .font(SettingsMetrics.detailFont)
                .foregroundStyle(problem == nil ? Color.secondary : Color.red)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Add", action: add).keyboardShortcut(.defaultAction)
                    .disabled(new.isEmpty || problem != nil)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private func add() {
        guard problem == nil, !new.isEmpty else { return }
        settings.defaultAppListed.append(contentsOf: new)
        dismiss()
    }
}
