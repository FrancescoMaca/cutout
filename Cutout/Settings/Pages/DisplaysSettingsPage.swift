//
//  DisplaysSettingsPage.swift
//  Cutout
//
//  Where the island shows when several displays are connected, and how it looks and behaves on each.
//

import SwiftUI

struct DisplaysSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var displays: DisplayStore

    var body: some View {
        SettingsPage(SettingsCategory.displays.title) {
            SettingsSection("Islands") {
                SettingsPicker(.otherDisplays, selection: $settings.otherDisplays) {
                    ForEach(OtherDisplays.allCases) { Text($0.title).tag($0) }
                }
                SettingsPicker(.activityRouting, selection: $settings.activityRouting) {
                    ForEach(ActivityRouting.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                SettingsFooter(settings.activityRouting.detail)
            }

            ForEach(displays.displays) { display in
                DisplaySection(settings: settings, displays: displays, display: display)
            }
        }
        .onAppear { displays.refresh() }
    }
}

private struct DisplaySection: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var displays: DisplayStore
    let display: DisplayInfo

    private var prefs: DisplayPrefs { displays.prefs(for: display.uuid) }
    /// The display with the notch-style island. The others, when they have one, get a floating pill.
    private var isAttached: Bool { display.id == displays.islandDisplay }
    private var hasIsland: Bool { isAttached || settings.otherDisplays == .pill }

    private func binding<T>(_ path: WritableKeyPath<DisplayPrefs, T>) -> Binding<T> {
        Binding(get: { prefs[keyPath: path] },
                set: { value in displays.update(display.uuid) { $0[keyPath: path] = value } })
    }

    private var badges: String {
        var parts: [String] = []
        if display.isMain { parts.append("Main") }
        if display.isBuiltIn { parts.append("Built-in") }
        parts.append(display.hasNotch ? "Has a notch" : "No notch")
        return parts.joined(separator: " · ")
    }

    var body: some View {
        SettingsSection(display.name) {
            SettingsRow(badges, detail: isAttached ? "The island on this display hangs from the notch."
                                                    : hasIsland ? "A floating pill." : "No island here. Turn on Every Display above.") {
                EmptyView()
            }

            if hasIsland {
                if !isAttached {
                    SettingsRowContainer {
                        DisplayPreview(prefs: prefs)
                            .frame(maxWidth: .infinity)
                    }
                    resting
                    size
                }
                activities
                interaction
                SettingsRow("Settings for This Display") {
                    HStack(spacing: 8) {
                        Button("Reset") { displays.reset(display.uuid) }
                        Button("Apply to All Displays") { displays.applyToAll(from: display.uuid) }
                    }
                }
            }
        } footer: {
            if hasIsland, !isAttached {
                SettingsFooter("Sizes are in points. On a display without a notch the pill can be as small as you like, or hidden until something happens.")
            }
        }
    }

    // MARK: Resting

    @ViewBuilder
    private var resting: some View {
        SettingsRow("Resting Look", detail: "What shows when nothing is going on.") {
            Picker("Resting Look", selection: binding(\.idle)) {
                ForEach(DisplayIdle.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden().pickerStyle(.menu).fixedSize()
        }
        if prefs.idle == .widget {
            SettingsRow("Widget") {
                Picker("Widget", selection: binding(\.idleWidget)) {
                    ForEach(IdleItem.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .labelsHidden().pickerStyle(.menu).fixedSize()
            }
        }
    }

    // MARK: Size

    @ViewBuilder
    private var size: some View {
        slider("Dot Size", binding(\.dotSize), 6...20, 1, "\(Int(prefs.dotSize)) pt")
        slider("Pill Height", binding(\.pillHeight), 22...44, 1, "\(Int(prefs.pillHeight)) pt")
        slider("Widest Pill", binding(\.maxPillWidth), 120...360, 10, "\(Int(prefs.maxPillWidth)) pt")
        slider("Corner Radius", binding(\.cornerRadius), 0...24, 1,
               prefs.cornerRadius < 1 ? "Round" : "\(Int(prefs.cornerRadius)) pt")
        slider("Content Padding", binding(\.padding), 4...24, 1, "\(Int(prefs.padding)) pt")
        slider("Distance From Top", binding(\.topOffset), 0...40, 1, "\(Int(prefs.topOffset)) pt")
    }

    // MARK: Activities

    @ViewBuilder
    private var activities: some View {
        SettingsRow("Live Activities", detail: settings.activityRouting == .all
                    ? "Every display shows them now, whatever this says. Your choice is kept."
                    : "Calls, timers and music on this display.") {
            Toggle("Live Activities", isOn: binding(\.showsActivities)).labelsHidden().toggleStyle(.switch)
        }
        if prefs.showsActivities || settings.activityRouting == .all {
            ForEach(Array(orderedActivities.enumerated()), id: \.element.id) { index, activity in
                SettingsRow(activity.title, detail: index == 0 ? "Highest priority" : nil) {
                    HStack(spacing: 8) {
                        Button { move(activity.id, by: -1) } label: { Image(systemName: "chevron.up") }
                            .disabled(index == 0).buttonStyle(.borderless)
                        Button { move(activity.id, by: 1) } label: { Image(systemName: "chevron.down") }
                            .disabled(index == orderedActivities.count - 1).buttonStyle(.borderless)
                        Toggle(activity.title, isOn: allows(activity.id)).labelsHidden().toggleStyle(.switch)
                    }
                }
            }
        }
        SettingsRow("Hover Preview", detail: "A small preview when the pointer rests on the island.") {
            Toggle("Hover Preview", isOn: binding(\.hoverPreview)).labelsHidden().toggleStyle(.switch)
        }
    }

    private struct Activity: Identifiable { let id: String; let title: String; let isAllowed: Bool }

    /// Every activity, the allowed ones first in their order of priority.
    private var orderedActivities: [Activity] {
        let known = DisplayPrefs.activityNames
        let allowed = prefs.activities.compactMap { id in known.first { $0.id == id } }
        let rest = known.filter { item in !prefs.activities.contains(item.id) }
        return allowed.map { Activity(id: $0.id, title: $0.title, isAllowed: true) }
            + rest.map { Activity(id: $0.id, title: $0.title, isAllowed: false) }
    }

    private func allows(_ id: String) -> Binding<Bool> {
        Binding(get: { prefs.activities.contains(id) },
                set: { on in
                    displays.update(display.uuid) {
                        $0.activities.removeAll { $0 == id }
                        if on { $0.activities.append(id) }
                    }
                })
    }

    private func move(_ id: String, by offset: Int) {
        displays.update(display.uuid) {
            guard let index = $0.activities.firstIndex(of: id) else { return }
            let target = min(max(index + offset, 0), $0.activities.count - 1)
            $0.activities.swapAt(index, target)
        }
    }

    // MARK: Interaction

    @ViewBuilder
    private var interaction: some View {
        SettingsRow("Open When Hovering", detail: "Opens the island instead of only previewing it.") {
            Toggle("Open When Hovering", isOn: binding(\.expandOnHover)).labelsHidden().toggleStyle(.switch)
        }
        SettingsRow("Open When Clicking") {
            Toggle("Open When Clicking", isOn: binding(\.expandOnClick)).labelsHidden().toggleStyle(.switch)
        }
        slider("Hover Delay", binding(\.hoverDelay), 0.05...1.0, 0.05, String(format: "%.2f s", prefs.hoverDelay))
        slider("Close Delay", binding(\.collapseDelay), 0...3, 0.1, String(format: "%.1f s", prefs.collapseDelay))
        slider("Animation Speed", binding(\.animationSpeed), 0.5...2, 0.1, String(format: "%.1f×", prefs.animationSpeed))
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                        _ step: Double, _ text: String) -> some View {
        SettingsRow(title) {
            HStack(spacing: 8) {
                SteppedSlider(value: value, range: range, step: step, label: title, valueText: text)
                    .frame(width: SettingsMetrics.sliderWidth)
                Text(text)
                    .font(SettingsMetrics.labelFont)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: SettingsMetrics.sliderValueWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// The pill as chosen, at rest and with something going on, drawn to scale.
private struct DisplayPreview: View {
    let prefs: DisplayPrefs

    var body: some View {
        HStack(alignment: .top, spacing: 36) {
            column("Resting") { resting }
            column("Live activity") { activity }
        }
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(white: 0.16)))
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: prefs)
    }

    private func column<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            ZStack(alignment: .top) {
                Color.clear.frame(width: 1, height: prefs.pillHeight + 14)
                content().padding(.top, prefs.topOffset * 0.5)
            }
        }
    }

    private var radius: CGFloat? { prefs.cornerRadius < 1 ? nil : CGFloat(prefs.cornerRadius) }

    private func shape(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius ?? height / 2, style: .continuous)
            .fill(.black)
            .overlay(RoundedRectangle(cornerRadius: radius ?? height / 2, style: .continuous)
                .strokeBorder(.white.opacity(0.1), lineWidth: 1))
            .frame(width: width, height: height)
    }

    @ViewBuilder
    private var resting: some View {
        let dot = CGFloat(prefs.dotSize)
        switch prefs.idle {
        case .hidden:
            Text("Hidden").font(.system(size: 10)).foregroundStyle(.tertiary).padding(.top, 6)
        case .dot:
            shape(width: dot, height: dot)
        case .pill:
            shape(width: dot * 5, height: dot * 1.4)
        case .clock:
            shape(width: 58, height: CGFloat(prefs.pillHeight) * 0.8)
                .overlay(Text("9:41").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).padding(.top, 0))
        case .widget:
            shape(width: 70, height: CGFloat(prefs.pillHeight) * 0.8)
                .overlay(Text(IdleItem(rawValue: prefs.idleWidget)?.title ?? "").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white))
        }
    }

    private var activity: some View {
        let width = min(CGFloat(prefs.maxPillWidth), 2 * (36 + CGFloat(prefs.padding)) + 24)
        return shape(width: width, height: CGFloat(prefs.pillHeight))
            .overlay {
                HStack {
                    RoundedRectangle(cornerRadius: 3).fill(Color.pink).frame(width: 16, height: 16)
                    Spacer(minLength: 4)
                    HStack(spacing: 2) {
                        ForEach(0..<4, id: \.self) { index in
                            Capsule().fill(Color.green).frame(width: 2, height: CGFloat(5 + (index % 3) * 3))
                        }
                    }
                }
                .padding(.horizontal, CGFloat(prefs.padding))
            }
    }
}
