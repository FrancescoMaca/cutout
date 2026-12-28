//
//  DisplaysSettingsPage.swift
//  Cutout
//
//  Where the island shows when several displays are connected, and how it looks and behaves on each.
//  The displays are drawn as they sit on the desk. Picking one shows its settings below.
//

import SwiftUI

struct DisplaysSettingsPage: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var displays: DisplayStore
    @AppStorage("settingsSelectedDisplay") private var selectedUUID = ""

    /// Left to right, the way they sit. Identical names are told apart by a number.
    private var ordered: [DisplayInfo] { displays.displays.sorted { $0.frame.minX < $1.frame.minX } }

    private func label(of display: DisplayInfo) -> String {
        // The Mac's own screen has a long system name.
        let name = display.isBuiltIn ? "Built-in Display" : display.name
        let same = ordered.filter { $0.name == display.name }
        guard same.count > 1, let index = same.firstIndex(where: { $0.uuid == display.uuid }) else { return name }
        return "\(name) (\(index + 1))"
    }

    private var selected: DisplayInfo? {
        ordered.first { $0.uuid == selectedUUID } ?? ordered.first { $0.isMain } ?? ordered.first
    }

    var body: some View {
        SettingsPage(SettingsCategory.displays.title) {
            SettingsSection("All Displays") {
                SettingsPicker(.otherDisplays, selection: $settings.otherDisplays) {
                    ForEach(OtherDisplays.allCases) { Text($0.title).tag($0) }
                }
                SettingsPicker(.activityRouting, selection: $settings.activityRouting) {
                    ForEach(ActivityRouting.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                SettingsFooter(settings.activityRouting.detail)
            }

            VStack(alignment: .leading, spacing: SettingsMetrics.captionSpacing) {
                Text("Choose a Display")
                    .font(SettingsMetrics.sectionTitleFont)
                    .padding(.horizontal, SettingsMetrics.rowPadding)
                    .accessibilityAddTraits(.isHeader)
                DisplayArrangement(displays: ordered, label: label(of:), selection: selected?.uuid ?? "",
                                   select: { selectedUUID = $0 }, settings: settings, store: displays)
                SettingsFooter("Settings are kept for each display, including ones that are unplugged now. They come back when it is reconnected.")
            }

            if let display = selected {
                DisplayDetail(settings: settings, displays: displays, display: display, name: label(of: display))
                    .id(display.uuid)
            }
        }
        .onAppear { displays.refresh() }
    }
}

// MARK: - The displays, as they sit

private struct DisplayArrangement: View {
    let displays: [DisplayInfo]
    let label: (DisplayInfo) -> String
    let selection: String
    let select: (String) -> Void
    @ObservedObject var settings: SettingsManager
    @ObservedObject var store: DisplayStore

    private static let height: CGFloat = 150

    var body: some View {
        GeometryReader { proxy in
            let union = displays.reduce(CGRect.null) { $0.union($1.frame) }
            let gap: CGFloat = 8
            let scale = union.isNull ? 1 : min((proxy.size.width - 2 * gap) / union.width,
                                               (proxy.size.height - 2 * gap) / union.height)
            let size = CGSize(width: union.width * scale, height: union.height * scale)
            let origin = CGPoint(x: (proxy.size.width - size.width) / 2, y: (proxy.size.height - size.height) / 2)

            ZStack(alignment: .topLeading) {
                ForEach(displays) { display in
                    let frame = display.frame
                    let width = frame.width * scale, height = frame.height * scale
                    thumbnail(display, scale: scale)
                        .frame(width: width, height: height)
                        // AppKit counts up from the bottom of the desk, this draws down from the top.
                        .offset(x: origin.x + (frame.minX - union.minX) * scale,
                                y: origin.y + (union.maxY - frame.maxY) * scale)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .frame(height: Self.height)
        .background(SettingsMetrics.groupFill, in: RoundedRectangle(cornerRadius: SettingsMetrics.cornerRadius, style: .continuous))
    }

    private func thumbnail(_ display: DisplayInfo, scale: CGFloat) -> some View {
        let isSelected = display.uuid == selection
        let prefs = store.prefs(for: display.uuid)
        let attached = display.id == store.islandDisplay
        let hasIsland = attached || settings.otherDisplays == .pill
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)

        return Button { select(display.uuid) } label: {
            ZStack(alignment: .top) {
                shape.fill(LinearGradient(colors: [Color(red: 0.27, green: 0.33, blue: 0.62), Color(red: 0.58, green: 0.43, blue: 0.68)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                if display.hasNotch {
                    UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4, style: .continuous)
                        .fill(.black).frame(width: max(18, 200 * scale), height: max(6, 32 * scale))
                } else if hasIsland {
                    miniature(prefs, attached: attached).padding(.top, 5)
                }
                VStack(spacing: 1) {
                    Spacer(minLength: 0)
                    Text(label(display)).font(.system(size: 10, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    if display.isMain { Text("Main").font(.system(size: 9)).opacity(0.85) }
                }
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 2)
                .padding(.horizontal, 4).padding(.bottom, 5)
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(isSelected ? Color.accentColor : Color.primary.opacity(0.25), lineWidth: isSelected ? 3 : 1) }
            .opacity(hasIsland ? 1 : 0.7)
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label(display))
        .accessibilityValue(display.isMain ? "Main display" : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// The resting island, as small as the thumbnail, though not to scale.
    @ViewBuilder
    private func miniature(_ prefs: DisplayPrefs, attached: Bool) -> some View {
        switch prefs.idle {
        case .hidden: EmptyView()
        case .dot: Circle().fill(.black).frame(width: 6, height: 6)
        case .pill: Capsule().fill(.black).frame(width: 26, height: 7)
        case .clock, .widget: Capsule().fill(.black).frame(width: 30, height: 9)
        }
    }
}

// MARK: - One display

private struct DisplayDetail: View {
    @ObservedObject var settings: SettingsManager
    @ObservedObject var displays: DisplayStore
    let display: DisplayInfo
    let name: String

    private var prefs: DisplayPrefs { displays.prefs(for: display.uuid) }
    /// The display with the notch-style island. The others, when they have one, get a floating pill.
    private var isAttached: Bool { display.id == displays.islandDisplay }
    private var hasIsland: Bool { isAttached || settings.otherDisplays == .pill }

    private func binding<T>(_ path: WritableKeyPath<DisplayPrefs, T>) -> Binding<T> {
        Binding(get: { prefs[keyPath: path] },
                set: { value in displays.update(display.uuid) { $0[keyPath: path] = value } })
    }

    private var summary: String {
        var parts: [String] = []
        if display.isMain { parts.append("Main display") }
        parts.append(display.isBuiltIn ? "Built-in" : "External")
        parts.append(display.hasNotch ? "Notch" : "No notch")
        return parts.joined(separator: " · ")
    }

    private var islandLine: String {
        if isAttached { return display.hasNotch ? "Its island hangs from the notch." : "Its island hangs from the top edge." }
        if hasIsland { return "Its island is a floating pill." }
        return "No island here. Choose Every Display under All Displays to give it one."
    }

    var body: some View {
        SettingsSection(name) {
            SettingsRow(summary, detail: islandLine) { EmptyView() }
        } footer: {
            if settings.activityRouting != .perDisplay {
                SettingsFooter("Live Activities above is set to \(settings.activityRouting.title), which decides where activities show whatever each display says.")
            }
        }

        if hasIsland {
            if !isAttached {
                SettingsSection("Appearance") {
                    SettingsRowContainer { DisplayPreview(prefs: prefs).frame(maxWidth: .infinity) }
                    resting
                    size
                } footer: {
                    SettingsFooter("A display without a notch can have a small dot or pill, or nothing until something happens.")
                }
            } else {
                SettingsSection("Appearance") {
                    SettingsRow("Idle Look", detail: "Set under Appearance and Idle Display.") {
                        Text(display.hasNotch ? "Native Notch" : "Top Edge").foregroundStyle(.secondary)
                    }
                }
            }
            activities
            interaction
            SettingsSection {
                SettingsRow("Settings for This Display", detail: "Reset puts everything on this page back to how it started.") {
                    HStack(spacing: 8) {
                        Button("Reset") { displays.reset(display.uuid) }
                        Button("Apply to All Displays") { displays.applyToAll(from: display.uuid) }
                    }
                }
            }
        }
    }

    // MARK: Resting

    @ViewBuilder
    private var resting: some View {
        SettingsRow("Idle Look", detail: "What shows when nothing is going on.") {
            Picker("Idle Look", selection: binding(\.idle)) {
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

    @ViewBuilder
    private var size: some View {
        SettingsValueRow(title: "Dot Size", value: binding(\.dotSize), range: 6...20, step: 1, unit: "pt")
        SettingsValueRow(title: "Pill Height", value: binding(\.pillHeight), range: 22...44, step: 1, unit: "pt")
        SettingsValueRow(title: "Widest Pill", value: binding(\.maxPillWidth), range: 120...360, step: 10, unit: "pt")
        SettingsValueRow(title: "Corner Radius", detail: "0 rounds it all the way.", value: binding(\.cornerRadius), range: 0...24, step: 1, unit: "pt")
        SettingsValueRow(title: "Content Padding", value: binding(\.padding), range: 4...24, step: 1, unit: "pt")
        SettingsValueRow(title: "Distance From Top", value: binding(\.topOffset), range: 0...40, step: 1, unit: "pt")
    }

    // MARK: Activities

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

    private func move(from source: IndexSet, to destination: Int) {
        var ids = orderedActivities.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        displays.update(display.uuid) { prefs in
            let allowed = Set(prefs.activities)
            prefs.activities = ids.filter { allowed.contains($0) }
        }
    }

    private func step(_ id: String, by offset: Int) {
        guard let index = orderedActivities.firstIndex(where: { $0.id == id }) else { return }
        let target = index + offset
        guard orderedActivities.indices.contains(target) else { return }
        move(from: IndexSet(integer: index), to: offset > 0 ? target + 1 : target)
    }

    @ViewBuilder
    private var activities: some View {
        let routed = settings.activityRouting
        SettingsSection("Live Activities") {
            SettingsRow("Show Live Activities", detail: routed == .all ? "Every display shows them now, whatever this says. Your choice is kept." : nil) {
                Toggle("Show Live Activities", isOn: binding(\.showsActivities))
                    .labelsHidden().toggleStyle(.switch).controlSize(SettingsMetrics.switchSize)
            }
            if prefs.showsActivities || routed == .all {
                SettingsRowContainer {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Priority").font(SettingsMetrics.detailFont).foregroundStyle(.secondary)
                        ActivityList(items: orderedActivities.map { ($0.id, $0.title, $0.isAllowed) },
                                     allows: allows, move: move, step: step)
                    }
                }
            }
        } footer: {
            SettingsFooter("Drag to set which activity wins when several happen at once. Switch one off to keep it from this display.")
        }
    }

    // MARK: Interaction

    @ViewBuilder
    private var interaction: some View {
        let hover = prefs.expandOnHover, click = prefs.expandOnClick
        SettingsSection("Opening") {
            SettingsRow("Open When Hovering", detail: "Opens the island instead of only previewing it.") {
                Toggle("Open When Hovering", isOn: binding(\.expandOnHover))
                    .labelsHidden().toggleStyle(.switch).controlSize(SettingsMetrics.switchSize)
                    // At least one way to open it stays on.
                    .disabled(hover && !click)
            }
            SettingsRow("Open When Clicking") {
                Toggle("Open When Clicking", isOn: binding(\.expandOnClick))
                    .labelsHidden().toggleStyle(.switch).controlSize(SettingsMetrics.switchSize)
                    .disabled(click && !hover)
            }
            SettingsRow("Hover Preview", detail: hover ? "Not needed while hovering opens the island." : "A small preview when the pointer rests on the island.") {
                Toggle("Hover Preview", isOn: binding(\.hoverPreview))
                    .labelsHidden().toggleStyle(.switch).controlSize(SettingsMetrics.switchSize)
                    .disabled(hover)
            }
        } footer: {
            SettingsFooter("One of hovering and clicking stays on, so the island can always be opened.")
        }

        SettingsSection("Timing") {
            SettingsValueRow(title: "Hover Delay", value: binding(\.hoverDelay), range: 0.05...1.0, step: 0.05, decimals: 2, unit: "s")
            SettingsValueRow(title: "Close Delay", value: binding(\.collapseDelay), range: 0...3, step: 0.1, decimals: 1, unit: "s")
            SettingsValueRow(title: "Animation Speed", value: binding(\.animationSpeed), range: 0.5...2, step: 0.1, decimals: 1, unit: "×")
        }
    }
}

/// The activities, in their order of priority, that can be dragged into another order.
private struct ActivityList: View {
    let items: [(id: String, title: String, isAllowed: Bool)]
    let allows: (String) -> Binding<Bool>
    let move: (IndexSet, Int) -> Void
    let step: (String, Int) -> Void

    private static let rowHeight: CGFloat = 38

    var body: some View {
        List {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                HStack(spacing: 10) {
                    Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).accessibilityHidden(true)
                    Text(item.title).font(SettingsMetrics.labelFont)
                        .foregroundStyle(item.isAllowed ? .primary : .secondary)
                    if index == 0 && item.isAllowed {
                        Text("Highest priority").font(SettingsMetrics.detailFont).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(item.title, isOn: allows(item.id)).labelsHidden().toggleStyle(.switch).controlSize(SettingsMetrics.switchSize)
                }
                .frame(height: Self.rowHeight - 6)
                .listRowInsets(EdgeInsets(top: 3, leading: 8, bottom: 3, trailing: 8))
                .listRowSeparator(.hidden)
                // The same reordering without dragging.
                .accessibilityAction(named: "Move Up") { step(item.id, -1) }
                .accessibilityAction(named: "Move Down") { step(item.id, 1) }
                .contextMenu {
                    Button("Move Up") { step(item.id, -1) }.disabled(index == 0)
                    Button("Move Down") { step(item.id, 1) }.disabled(index == items.count - 1)
                }
            }
            .onMove(perform: move)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .scrollDisabled(true)
        .frame(height: CGFloat(items.count) * Self.rowHeight + 4)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                .overlay(Text("9:41").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white))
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
