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
    @State private var armedRemoval: String?
    @State private var removalPrompt: String?
    @State private var removalTarget: AddonManager.Installed?

    var body: some View {
        SettingsPage(SettingsCategory.addons.title) {
            if addons.restartNeeded {
                SettingsSection {
                    SettingsNoticeRow(message: "An add-on was updated. It runs its old version until Cutout is opened again.")
                    SettingsRow("Restart Cutout", detail: "Opens it again with the new version.") {
                        Button("Restart Now") { addons.relaunch() }
                    }
                }
            }
            if let message = addons.message {
                SettingsSection { SettingsNoticeRow(message: message, isError: true) }
            }

            SettingsSection("Installed") {
                if addons.installed.isEmpty {
                    SettingsRow("Nothing installed", detail: "Cutout only has what you add. Pick what you want below.") {
                        EmptyView()
                    }
                }
                ForEach(addons.installed) { addon in
                    row(symbol: addon.symbol, color: addon.color, name: addon.name, beta: addon.isBeta,
                        detail: "\(addon.version) · \(addon.summary)") {
                        installedControls(addon)
                    }
                }
            }

            SettingsSection("Available") {
                let available = addons.catalog.filter { !addons.isInstalled($0.id) }
                switch addons.catalogState {
                case .loading where addons.catalog.isEmpty:
                    SettingsRow("Looking for add-ons…") { ProgressView().controlSize(.small) }
                case .failed(let text):
                    SettingsNoticeRow(message: text, isError: true)
                    SettingsRow("Try again") { Button("Retry") { addons.refreshCatalog() } }
                default:
                    if available.isEmpty {
                        SettingsRow("Nothing else to add", detail: "Everything on the list is installed.") { EmptyView() }
                    }
                }
                ForEach(available) { entry in
                    row(symbol: entry.symbol ?? "puzzlepiece.extension.fill", color: .gray, name: entry.name, beta: entry.beta ?? false,
                        detail: "\(entry.version) · \(entry.summary)") {
                        if addons.busy.contains(entry.id) {
                            ProgressView().controlSize(.small)
                        } else {
                            Button("Install") { addons.install(entry) }
                        }
                    }
                }
            } footer: {
                SettingsFooter("Add-ons are code that runs inside Cutout. Cutout only loads ones signed by the same developer, and checks every download against the checksum on the list.")
            }

            SettingsSection {
                SettingsRow("Refresh List", detail: "Looks for add-ons that were published since this page opened.") {
                    if addons.catalogState == .loading {
                        ProgressView().controlSize(.small)
                    } else {
                        Button("Refresh") { addons.refreshCatalog() }
                    }
                }
                SettingsRow("Install From File", detail: "A zip with an add-on in it.") {
                    Button("Choose…") { chooseFile() }
                }
            }
        }
        .onAppear { addons.refreshCatalog() }
        .task(id: armedRemoval) {
            // Armed for three seconds, then back to "Remove".
            guard armedRemoval != nil else { return }
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { armedRemoval = nil }
        }
        .addonRemovalSheet($removalPrompt, name: removalTarget?.name ?? "Add-on") { erase in
            if let target = removalTarget { addons.remove(target.id, eraseData: erase) }
            removalTarget = nil
        }
    }

    @ViewBuilder
    private func installedControls(_ addon: AddonManager.Installed) -> some View {
        HStack(spacing: 8) {
            if let entry = addons.catalog.first(where: { $0.id == addon.id }), addons.hasUpdate(entry) {
                if addons.busy.contains(addon.id) {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Update to \(entry.version)") { addons.install(entry) }
                }
            }
            Button(armedRemoval == addon.id ? "Tap again to remove" : "Remove") {
                if let prompt = addons.removalPrompt(for: addon.id) {
                    removalTarget = addon
                    removalPrompt = prompt
                } else if armedRemoval == addon.id {
                    armedRemoval = nil
                    addons.remove(addon.id)
                } else {
                    armedRemoval = addon.id
                }
            }
            .foregroundStyle(armedRemoval == addon.id ? Color.red : Color.primary)
        }
    }

    private func row<Controls: View>(symbol: String, color: Color, name: String, beta: Bool = false, detail: String,
                                     @ViewBuilder controls: () -> Controls) -> some View {
        SettingsRowContainer {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(name).font(SettingsMetrics.labelFont)
                        if beta {
                            Text("BETA")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(Color.orange.opacity(0.15), in: Capsule())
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
