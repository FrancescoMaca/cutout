//
//  AddonsSettingsPage.swift
//  Cutout
//
//  Where add-ons are installed, updated and removed.
//

import SwiftUI
import UniformTypeIdentifiers

struct AddonsSettingsPage: View {
    @ObservedObject var addons: AddonManager
    @State private var removalPrompt: String?
    @State private var removalTarget: AddonManager.Installed?
    @State private var confirmingRemoval: AddonManager.Installed?
    @State private var dropTargeted = false

    /// Installed add-ons that have a newer version on the list.
    private var updatable: [(addon: AddonManager.Installed, entry: AddonManager.CatalogEntry)] {
        addons.installed.compactMap { addon in
            addons.catalog.first(where: { $0.id == addon.id && addons.hasUpdate($0) }).map { (addon, $0) }
        }
    }

    var body: some View {
        SettingsPage(SettingsCategory.addons.title) {
            toolbar

            if addons.restartNeeded {
                SettingsSection {
                    SettingsNoticeRow(message: "An add-on was updated. It runs its old version until Cutout is opened again.")
                    SettingsRow("Restart Cutout", detail: "Opens it again with the new version.") {
                        Button("Restart Now") { addons.relaunch() }.mainSettingsButton()
                    }
                }
            }
            if let message = addons.message {
                SettingsSection { SettingsNoticeRow(message: message, isError: true) }
            }

            if !updatable.isEmpty {
                SettingsSection("Updates Available") {
                    ForEach(updatable, id: \.addon.id) { pair in
                        row(symbol: pair.addon.symbol, color: pair.addon.color, name: pair.addon.name, beta: pair.addon.isBeta,
                            detail: "\(pair.addon.version) → \(pair.entry.version)") {
                            if addons.busy.contains(pair.addon.id) {
                                ProgressView().controlSize(.small)
                            } else {
                                Button("Update") { addons.install(pair.entry) }.mainSettingsButton()
                            }
                        }
                    }
                }
            }

            if !systemInstalled.isEmpty || !systemAvailable.isEmpty {
                SettingsSection("System") {
                    ForEach(systemInstalled) { addon in
                        row(symbol: addon.symbol, color: addon.color, name: addon.name, beta: addon.isBeta,
                            detail: "\(addon.version) · \(addon.summary)") {
                            installedMenu(addon)
                        }
                    }
                    ForEach(systemAvailable) { entry in availableRow(entry) }
                } footer: {
                    SettingsFooter("These take over parts of macOS itself: shortcuts, gestures and search. Each one gives the original back when you turn it off or remove it.")
                }
            }

            SettingsSection("Installed") {
                if others.isEmpty && systemInstalled.isEmpty {
                    SettingsRow("Nothing installed", detail: "Cutout only has what you add. Pick what you want below.") {
                        EmptyView()
                    }
                }
                ForEach(others) { addon in
                    row(symbol: addon.symbol, color: addon.color, name: addon.name, beta: addon.isBeta,
                        detail: "\(addon.version) · \(addon.summary)") {
                        installedMenu(addon)
                    }
                }
            }

            SettingsSection("Available") {
                let available = addons.catalog.filter { !addons.isInstalled($0.id) && $0.group != Self.systemGroup }
                switch addons.catalogState {
                case .loading where addons.catalog.isEmpty:
                    SettingsRow("Looking for add-ons…") { ProgressView().controlSize(.small) }
                case .failed(let text):
                    SettingsNoticeRow(message: text, isError: true)
                    SettingsRow("Couldn't load the list") { Button("Try Again") { addons.refreshCatalog() } }
                default:
                    if available.isEmpty {
                        SettingsRow("You have everything", detail: "Every add-on on the list is installed. New ones show up here.") { EmptyView() }
                    }
                }
                ForEach(available) { entry in availableRow(entry) }
            } footer: {
                SettingsFooter("Add-ons are code that runs inside Cutout. Cutout only loads ones signed by the same developer, and checks every download against the checksum on the list. To install one from a file, choose Install From File, or drop its zip on this page.")
            }
        }
        .onAppear { addons.refreshCatalog() }
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                    .background(Color.accentColor.opacity(0.06))
                    .overlay(Label("Drop to Install", systemImage: "square.and.arrow.down").font(.system(size: 15, weight: .medium)))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self, action: { urls, _ in
            guard let zip = urls.first(where: { $0.pathExtension.lowercased() == "zip" }) else { return false }
            addons.installFile(zip)
            return true
        }, isTargeted: { dropTargeted = $0 })
        .addonRemovalSheet($removalPrompt, name: removalTarget?.name ?? "Add-on") { erase in
            if let target = removalTarget { addons.remove(target.id, eraseData: erase) }
            removalTarget = nil
        }
        .confirmationDialog("Remove \(confirmingRemoval?.name ?? "this add-on")?",
                            isPresented: Binding(get: { confirmingRemoval != nil }, set: { if !$0 { confirmingRemoval = nil } }),
                            titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let target = confirmingRemoval { addons.remove(target.id) }
                confirmingRemoval = nil
            }
        } message: {
            Text("Cutout stops loading it. You can add it again from this page.")
        }
    }

    private static let systemGroup = "System"
    private var systemInstalled: [AddonManager.Installed] { addons.installed.filter { $0.group == Self.systemGroup } }
    private var others: [AddonManager.Installed] { addons.installed.filter { $0.group != Self.systemGroup } }
    private var systemAvailable: [AddonManager.CatalogEntry] {
        addons.catalog.filter { $0.group == Self.systemGroup && !addons.isInstalled($0.id) }
    }

    private func availableRow(_ entry: AddonManager.CatalogEntry) -> some View {
        row(symbol: entry.symbol ?? "puzzlepiece.extension.fill", color: .gray, name: entry.name, beta: entry.beta ?? false,
            detail: "\(entry.version) · \(entry.summary)") {
            if addons.busy.contains(entry.id) {
                ProgressView().controlSize(.small)
            } else {
                Button("Install") { addons.install(entry) }
            }
        }
    }

    /// The things that apply to the whole list, kept out of the rows.
    private var toolbar: some View {
        HStack(spacing: 8) {
            Spacer()
            if addons.catalogState == .loading { ProgressView().controlSize(.small) }
            Button { addons.refreshCatalog() } label: { Label("Check for Updates", systemImage: "arrow.clockwise") }
                .help("Looks for add-ons that were published since this page opened")
                .disabled(addons.catalogState == .loading)
            Button { chooseFile() } label: { Label("Install From File…", systemImage: "square.and.arrow.down") }
                .help("Install an add-on from a zip")
        }
        .controlSize(.regular)
        .padding(.top, -10)
    }

    @ViewBuilder
    private func installedMenu(_ addon: AddonManager.Installed) -> some View {
        Menu {
            Button("Remove…", role: .destructive) {
                if let prompt = addons.removalPrompt(for: addon.id) {
                    removalTarget = addon
                    removalPrompt = prompt
                } else {
                    confirmingRemoval = addon
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 15)).foregroundStyle(.secondary)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("More options for \(addon.name)")
    }

    private func row<Controls: View>(symbol: String, color: Color, name: String, beta: Bool = false, detail: String,
                                     @ViewBuilder controls: () -> Controls) -> some View {
        SettingsRowContainer {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(name).font(SettingsMetrics.labelFont)
                        if beta {
                            Text("Beta")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .overlay(Capsule().strokeBorder(.tertiary, lineWidth: 0.5))
                        }
                    }
                    Text(detail)
                        .font(SettingsMetrics.detailFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                controls()
            }
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addons.installFile(url)
    }
}
