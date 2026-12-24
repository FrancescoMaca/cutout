//
//  AddonSettingsPage.swift
//  Cutout
//
//  Draws the settings page an add-on describes (see AddonSettingsSchema), with the same rows as the
//  rest of Settings. The page only exists while the add-on is installed.
//

import SwiftUI
import Combine

/// The values an add-on's rows depend on: its own state, the saved settings, and the defaults it named.
@MainActor
final class AddonSettingsStore: ObservableObject {
    private let id: String
    private unowned let addons: AddonManager
    private let defaults: [String: Any]
    private var state: [String: Any] = [:]
    private var observer: AnyCancellable?
    private var poll: AnyCancellable?

    init(addons: AddonManager, id: String, schema: [[String: Any]]) {
        self.addons = addons
        self.id = id
        var defaults: [String: Any] = [:]
        for section in schema {
            for item in (section["items"] as? [[String: Any]]) ?? [] {
                if let key = item["key"] as? String, let value = item["default"] { defaults[key] = value }
            }
        }
        self.defaults = defaults
        refreshState()
        observer = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.changed() }
        // Some of what a page says changes by itself, such as whether a vault is locked.
        poll = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in self?.refreshState() }
    }

    /// Replaces {name} in a text with that value of the add-on's state.
    func text(_ text: String) -> String {
        guard text.contains("{") else { return text }
        var result = text
        for (key, value) in state { result = result.replacingOccurrences(of: "{\(key)}", with: "\(value)") }
        return result
    }

    /// A setting changed, or a button was pressed. The add-on may need a moment to catch up, so it is asked twice.
    func changed() {
        refreshState()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in self?.refreshState() }
    }

    private func refreshState() {
        let fresh = addons.settingsState(for: id)
        // Redrawing every second for nothing would also reset a menu that is open.
        guard NSDictionary(dictionary: fresh) != NSDictionary(dictionary: state) else { return }
        state = fresh
        objectWillChange.send()
    }

    func value(_ key: String) -> Any? {
        state[key] ?? UserDefaults.standard.object(forKey: key) ?? defaults[key]
    }

    func holds(_ conditions: Any?) -> Bool {
        AddonSettingsSchema.holds(conditions) { self.value($0) }
    }

    func bool(_ key: String) -> Binding<Bool> {
        Binding(get: { self.value(key) as? Bool ?? false },
                set: { UserDefaults.standard.set($0, forKey: key) })
    }

    /// A choice. Some are kept as numbers, which the page names as text.
    func string(_ key: String, isInt: Bool = false) -> Binding<String> {
        Binding(get: { "\(self.value(key) ?? "")" },
                set: { isInt ? UserDefaults.standard.set(Int($0) ?? 0, forKey: key)
                             : UserDefaults.standard.set($0, forKey: key) })
    }

    func int(_ key: String) -> Binding<Int> {
        Binding(get: { (self.value(key) as? NSNumber)?.intValue ?? 0 },
                set: { UserDefaults.standard.set($0, forKey: key) })
    }

    func double(_ key: String) -> Binding<Double> {
        Binding(get: { (self.value(key) as? NSNumber)?.doubleValue ?? 0 },
                set: { UserDefaults.standard.set($0, forKey: key) })
    }
}

struct AddonSettingsPage: View {
    @ObservedObject var addons: AddonManager
    let addon: AddonManager.Installed

    @StateObject private var store: AddonSettingsStore
    @State private var armsRemoval = false
    @State private var removalPrompt: String?

    init(addons: AddonManager, addon: AddonManager.Installed) {
        self.addons = addons
        self.addon = addon
        _store = StateObject(wrappedValue: AddonSettingsStore(
            addons: addons, id: addon.id, schema: addons.settingsPage(for: addon.id)))
    }

    private var sections: [[String: Any]] { addons.settingsPage(for: addon.id) }

    var body: some View {
        SettingsPage(addon.name) {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                sectionView(section)
            }
            SettingsSection {
                SettingsRow("Version \(addon.version)", detail: addon.summary) {
                    Button(armsRemoval ? "Tap again to remove" : "Remove Add-on") {
                        if let prompt = addons.removalPrompt(for: addon.id) {
                            removalPrompt = prompt
                        } else if armsRemoval {
                            addons.remove(addon.id)
                        } else {
                            armsRemoval = true
                        }
                    }
                    .foregroundStyle(armsRemoval ? Color.red : Color.primary)
                    .task(id: armsRemoval) {
                        // Armed for three seconds, then back to "Remove Add-on".
                        guard armsRemoval else { return }
                        try? await Task.sleep(nanoseconds: 3_000_000_000)
                        if !Task.isCancelled { armsRemoval = false }
                    }
                    .addonRemovalSheet($removalPrompt, name: addon.name) { erase in
                        addons.remove(addon.id, eraseData: erase)
                    }
                }
            } footer: {
                SettingsFooter("Removing it takes its page out of Settings and puts back anything it changed. Its code leaves memory the next time Cutout opens.")
            }
        }
    }

    private func sectionView(_ section: [String: Any]) -> some View {
        let items = ((section["items"] as? [[String: Any]]) ?? []).filter { store.holds($0["visibleWhen"]) }
        let footers = (section["footer"] as? [Any]) ?? []
        return SettingsSection(section["title"] as? String) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                itemView(item)
                    .disabled(!store.holds(item["enabledWhen"]))
            }
        } footer: {
            if !footers.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(footers.enumerated()), id: \.offset) { _, footer in
                        if let text = footer as? String {
                            SettingsFooter(text)
                        } else if let about = footer as? [String: Any], let title = about["about"] as? String {
                            SettingsAboutLink(title, points: (about["points"] as? [String]) ?? [])
                        }
                    }
                }
            }
        }
        .disabled(!store.holds(section["enabledWhen"]))
    }

    @ViewBuilder
    private func itemView(_ item: [String: Any]) -> some View {
        let title = store.text(item["title"] as? String ?? "")
        let detail = (item["detail"] as? String).map(store.text)
        let key = item["key"] as? String ?? ""

        switch item["type"] as? String {
        case "toggle":
            SettingsRow(title, detail: detail) {
                Toggle(title, isOn: store.bool(key))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(SettingsMetrics.switchSize)
            }
        case "choice":
            let options = (item["options"] as? [[String: String]]) ?? []
            let isInt = (item["valueType"] as? String) == "int"
            SettingsRow(title, detail: detail) {
                if (item["style"] as? String) == "menu" {
                    Picker(title, selection: store.string(key, isInt: isInt)) {
                        ForEach(options, id: \.self) { Text($0["title"] ?? "").tag($0["value"] ?? "") }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                } else {
                    Picker(title, selection: store.string(key, isInt: isInt)) {
                        ForEach(options, id: \.self) { Text($0["title"] ?? "").tag($0["value"] ?? "") }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
            }
        case "stepper":
            let value = store.int(key)
            let text = "\(value.wrappedValue) \(item["unit"] as? String ?? "")".trimmingCharacters(in: .whitespaces)
            SettingsRow(title, detail: detail) {
                HStack(spacing: 8) {
                    Text(text)
                        .font(SettingsMetrics.labelFont)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Stepper(title, value: value,
                            in: ((item["min"] as? Int) ?? 0)...((item["max"] as? Int) ?? 100),
                            step: (item["step"] as? Int) ?? 1)
                        .labelsHidden()
                        .accessibilityValue(text)
                }
            }
        case "slider":
            let range = ((item["min"] as? Double) ?? 0)...((item["max"] as? Double) ?? 1)
            let value = store.double(key)
            let text = (item["format"] as? String) == "percent"
                ? "\(Int((value.wrappedValue * 100).rounded()))%" : String(format: "%.2f", value.wrappedValue)
            SettingsRow(title, detail: detail) {
                HStack(spacing: 8) {
                    SteppedSlider(value: value, range: range, step: (item["step"] as? Double) ?? 0.01,
                                  label: title, valueText: text)
                        .frame(width: SettingsMetrics.sliderWidth)
                    Text(text)
                        .font(SettingsMetrics.labelFont)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: SettingsMetrics.sliderValueWidth, alignment: .trailing)
                        .accessibilityHidden(true)
                }
            }
        case "button":
            SettingsRow(title, detail: detail) {
                AddonActionButton(spec: item, addons: addons, addonID: addon.id, store: store)
            }
        case "info":
            SettingsRow(title, detail: detail, symbol: item["symbol"] as? String) {
                HStack(spacing: 8) {
                    ForEach(Array(((item["buttons"] as? [[String: Any]]) ?? []).enumerated()), id: \.offset) { _, spec in
                        if store.holds(spec["visibleWhen"]) {
                            AddonActionButton(spec: spec, addons: addons, addonID: addon.id, store: store)
                        }
                    }
                }
            }
        case "notice":
            SettingsNoticeRow(message: store.text(item["text"] as? String ?? ""),
                              isError: item["isError"] as? Bool ?? false)
        default:
            EmptyView()
        }
    }
}

/// A button an add-on's page names an action for. With a confirm label it has to be pressed twice.
private struct AddonActionButton: View {
    let spec: [String: Any]
    let addons: AddonManager
    let addonID: String
    let store: AddonSettingsStore
    @State private var armed = false

    var body: some View {
        let label = spec["label"] as? String ?? ""
        let confirm = spec["confirmLabel"] as? String
        let destructive = spec["destructive"] as? Bool ?? false

        Button(armed ? (confirm ?? label) : label, role: destructive ? .destructive : nil) {
            if let confirm, !armed {
                armed = true
                Task {
                    try? await Task.sleep(for: .seconds(4))
                    armed = false
                }
                _ = confirm
                return
            }
            armed = false
            addons.perform(spec["action"] as? String ?? "", on: addonID)
            store.changed()
        }
    }
}


// MARK: - Removal question

/// Asked when an add-on being removed holds data that would otherwise stay behind unreadable.
private struct AddonRemovalSheet: ViewModifier {
    @Binding var prompt: String?
    let name: String
    let remove: (_ eraseData: Bool) -> Void

    func body(content: Content) -> some View {
        content.sheet(isPresented: Binding(get: { prompt != nil }, set: { if !$0 { prompt = nil } })) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Remove \(name)?").font(.headline)
                Text(prompt ?? "")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Cancel") { prompt = nil }
                        .keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Keep File") { prompt = nil; remove(false) }
                        .keyboardShortcut(.defaultAction)
                    Button("Delete Everything") { prompt = nil; remove(true) }
                        .foregroundStyle(Color.red)
                }
            }
            .padding(20)
            .frame(width: 420)
        }
    }
}

extension View {
    func addonRemovalSheet(_ prompt: Binding<String?>, name: String,
                           remove: @escaping (_ eraseData: Bool) -> Void) -> some View {
        modifier(AddonRemovalSheet(prompt: prompt, name: name, remove: remove))
    }
}
