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
        let open = expanded.contains(category.id) || searching
        let changed = category.extensions.filter { ext in settings.defaultAppRules.contains { $0.ext == ext } }.count
        return HStack(spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    if expanded.contains(category.id) { expanded.remove(category.id) } else { expanded.insert(category.id) }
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
                    Text(changed > 0 ? "\(changed) modified" : "\(category.extensions.count) types")
                        .font(SettingsMetrics.detailFont)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .frame(width: 12)
                }
                .padding(.leading, SettingsMetrics.rowPadding)
                .frame(height: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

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

    // MARK: Rows

    /// The columns every row shares, so the selectors line up down the whole page.
    private enum Column {
        static let marker: CGFloat = 8
        static let type: CGFloat = 56
        static let selector: CGFloat = 230
        static let reset: CGFloat = 24
    }

    private func row(for ext: String, removable: Bool) -> some View {
        _ = refresh
        let rule = settings.defaultAppRules.first { $0.ext == ext }
        let system = DefaultApps.current(for: ext)
        let known = DefaultApps.type(for: ext) != nil
        let inEffect = rule.map(DefaultApps.isInEffect) ?? true
        let candidates = DefaultApps.candidates(for: ext)
        let siblings = DefaultApps.siblings(of: ext)

        var tip = ""
        if !known {
            tip = "macOS doesn't know this extension."
        } else if let rule, !inEffect {
            tip = "macOS is using \(system.map(DefaultApps.name(of:)) ?? "another app") for this right now. \(rule.appName) is set here."
        } else if rule != nil {
            tip = "Set by Cutout. Left alone, macOS would use \(rule?.previousPath.map { DefaultApps.name(of: URL(fileURLWithPath: $0)) } ?? "its own choice")."
        } else if system != nil, candidates.count == 1 {
            tip = "\(system.map(DefaultApps.name(of:)) ?? "This app") is the only app on this Mac registered for this type."
        } else if system == nil {
            tip = "No installed app is registered to open this type."
        }
        if !siblings.isEmpty { tip += (tip.isEmpty ? "" : " ") + "Also changes \(siblings.map { ".\($0)" }.joined(separator: ", "))." }

        return FileTypeRow(
            ext: ext, rule: rule, system: system, known: known, inEffect: inEffect,
            busy: busy.contains(ext), candidates: candidates, tip: tip,
            reset: { reset(rule, ext: ext) },
            choose: { choose($0, for: ext) },
            other: { if let app = DefaultApps.chooseApp() { choose(app, for: ext) } },
            remove: removable ? { reset(rule, ext: ext); settings.defaultAppListed.removeAll { $0 == ext } } : nil
        )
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


/// One file type: its extension, the app that opens it, and a way back to the macOS choice.
private struct FileTypeRow: View {
    let ext: String
    let rule: DefaultAppRule?
    let system: URL?
    let known: Bool
    let inEffect: Bool
    let busy: Bool
    let candidates: [URL]
    let tip: String
    let reset: () -> Void
    let choose: (URL) -> Void
    let other: () -> Void
    let remove: (() -> Void)?

    @State private var hovered = false
    @State private var menuHovered = false

    /// The app that opens the type now: the one Cutout set, or the one macOS picked.
    private var appURL: URL? { rule.map { URL(fileURLWithPath: $0.appPath) } ?? system }
    private var appName: String { rule?.appName ?? system.map(DefaultApps.name(of:)) ?? "No default application" }

    var body: some View {
        VStack(spacing: 0) {
            Color(nsColor: .separatorColor).opacity(0.5).frame(height: 1)
                .padding(.leading, SettingsMetrics.rowPadding + 18).padding(.trailing, SettingsMetrics.rowPadding)
            HStack(spacing: 10) {
                // A blue dot marks a choice Cutout made. Orange means macOS undid it.
                Circle()
                    .fill(rule == nil ? Color.clear : (inEffect ? Color.accentColor : Color.orange))
                    .frame(width: 6, height: 6)
                    .frame(width: 8)
                    .accessibilityHidden(true)
                Text(".\(ext)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .leading)
                Spacer(minLength: 8)
                selector
                Group {
                    if rule != nil {
                        Button(action: reset) { Image(systemName: "arrow.counterclockwise") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .help("Go back to the app macOS picks")
                            .accessibilityLabel("Reset .\(ext) to the macOS default")
                    } else if let remove {
                        Button(action: remove) { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).foregroundStyle(.tertiary)
                            .help("Remove from the list")
                            .accessibilityLabel("Remove .\(ext) from the list")
                    } else {
                        Color.clear
                    }
                }
                .frame(width: 24)
            }
            .padding(.horizontal, SettingsMetrics.rowPadding)
            .frame(height: 40)
            .background(Color.primary.opacity(hovered ? 0.035 : 0))
            .onHover { hovered = $0 }
        }
        .help(tip)
    }

    private var selector: some View {
        Menu {
            if rule != nil {
                Button("Use the macOS Default", action: reset)
                Divider()
            }
            if !candidates.isEmpty {
                Section("Apps That Can Open .\(ext)") {
                    ForEach(candidates, id: \.path) { app in
                        Button { choose(app) } label: {
                            Text(DefaultApps.name(of: app) + (appURL?.path == app.path ? "  ✓" : ""))
                        }
                    }
                }
            }
            Divider()
            Button("Other…", action: other)
        } label: {
            HStack(spacing: 8) {
                if let appURL {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path)).resizable().frame(width: 24, height: 24)
                } else {
                    Image(systemName: "questionmark.app.dashed").font(.system(size: 18)).foregroundStyle(.tertiary).frame(width: 24, height: 24)
                }
                Text(appName)
                    .font(.system(size: 12))
                    .foregroundStyle(appURL == nil ? .secondary : .primary)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(width: 230, height: 32)
            .background(Color.primary.opacity(menuHovered ? 0.11 : 0.07), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .onHover { menuHovered = $0 }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(busy || !known)
        .opacity(busy ? 0.5 : 1)
        .accessibilityLabel("App that opens .\(ext) files")
        .accessibilityValue(appName)
    }
}
