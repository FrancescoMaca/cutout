import SwiftUI
import Combine

/// The Timer page: a bar for adding, then every countdown and stopwatch with its name.
struct TimerTabView: View {
    @ObservedObject private var model: IslandModel
    @ObservedObject private var timer: TimerManager
    @ObservedObject private var settings: SettingsManager

    /// The name being typed.
    @FocusState private var editing: TimerItem.ID?
    /// Lets the highlight slide between Timer and Stopwatch.
    @Namespace private var kindSelection

    private static let presets = [1, 5, 10, 15, 30, 60]

    init(model: IslandModel, timer: TimerManager, settings: SettingsManager) {
        self.model = model
        self.timer = timer
        self.settings = settings
    }

    var body: some View {
        VStack(spacing: TimerPageMetrics.spacing) {
            kindSwitch

            addControls
                .frame(height: TimerPageMetrics.addHeight)
                .disabled(!timer.canAdd)
                .opacity(timer.canAdd ? 1 : 0.4)

            list
        }
        .padding(.horizontal, 18)
        .padding(.top, TimerPageMetrics.topPadding)
        .padding(.bottom, TimerPageMetrics.bottomPadding)
        // Typing a name must not let the island close.
        .onChange(of: editing) { _, id in model.holdOpen = id != nil }
        // The island changes height with the number of rows.
        .onChange(of: timer.items.count) { _, _ in model.noteResize() }
        .onDisappear { model.holdOpen = false }
    }

    private var kindSwitch: some View {
        HStack(spacing: 0) {
            ForEach(TimerKind.allCases) { kind in
                let isSelected = timer.kind == kind

                Button {
                    withAnimation(IslandModel.hoverSpring) { timer.kind = kind }
                } label: {
                    Text(kind.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(isSelected ? 1 : 0.55))
                        .frame(width: 98, height: TimerPageMetrics.switchHeight - 6)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(.white.opacity(0.17))
                                    .matchedGeometryEffect(id: "kind", in: kindSelection)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandControlButtonStyle(pressedScale: 0.95, hoverScale: 1, hoverBackgroundOpacity: 0))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(.white.opacity(0.07), in: Capsule())
    }

    @ViewBuilder
    private var addControls: some View {
        switch timer.kind {
        case .countdown:
            VStack(spacing: TimerPageMetrics.presetSpacing) {
                HStack(spacing: 0) {
                    ForEach(Self.presets, id: \.self) { minutes in
                        TimerPresetButton(minutes: minutes) { timer.startCountdown(minutes: minutes) }
                        if minutes != Self.presets.last {
                            Spacer(minLength: 4)
                        }
                    }
                }
                .padding(.horizontal, 8)

                customRow
            }
            .transition(.opacity)
        case .stopwatch:
            Button { timer.startStopwatch() } label: {
                VStack(spacing: 8) {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.orange)
                        .frame(width: 58, height: 58)
                        .background(.orange.opacity(0.2), in: Circle())
                        .overlay(Circle().strokeBorder(.orange.opacity(0.55), lineWidth: 1.5))
                    Text("New stopwatch")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.7))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(IslandControlButtonStyle(pressedScale: 0.9, hoverScale: 1.05, hoverBackgroundOpacity: 0))
            .transition(.opacity)
        }
    }

    /// Any number of minutes: set it on the left, start it on the right.
    private var customRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                stepButton(symbolName: "minus", label: "One minute less", change: -1)
                Text("\(settings.customTimerMinutes) min")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .frame(width: 64)
                stepButton(symbolName: "plus", label: "One minute more", change: 1)
            }
            .padding(.horizontal, 4)
            .frame(height: TimerPageMetrics.customHeight)
            .background(.white.opacity(0.07), in: Capsule())

            Button {
                timer.startCountdown(minutes: settings.customTimerMinutes)
            } label: {
                Label("Start", systemImage: "play.fill")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity)
                    .frame(height: TimerPageMetrics.customHeight)
                    .background(.orange.opacity(0.22), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(SubtleHoverButtonStyle(pressedScale: 0.97, hoverScale: 1.012,
                                                cornerRadius: TimerPageMetrics.customHeight / 2))
        }
    }

    /// Holding it down keeps counting.
    private func stepButton(symbolName: String, label: String, change: Int) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.18)) {
                settings.customTimerMinutes = min(240, max(1, settings.customTimerMinutes + change))
            }
        } label: {
            Image(systemName: symbolName)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 26, height: 26)
                .background(.white.opacity(0.1), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(IslandControlButtonStyle(pressedScale: 0.85))
        .buttonRepeatBehavior(.enabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private var list: some View {
        ZStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: IslandLayout.timerRowSpacing) {
                    ForEach(timer.items) { item in
                        TimerRowView(timer: timer, item: item, editing: $editing)
                            .frame(height: IslandLayout.timerRowHeight)
                            // Drops in from the add bar, and leaves towards its remove button.
                            .transition(.asymmetric(
                                insertion: .scale(scale: 0.7, anchor: .top)
                                    .combined(with: .opacity)
                                    .combined(with: .offset(y: -24)),
                                removal: .scale(scale: 0.5, anchor: .trailing)
                                    .combined(with: .opacity)
                                    .combined(with: .offset(x: 60))
                            ))
                    }
                }
            }
            // Cut off along the same curve as the ends of the rows.
            .clipShape(RoundedRectangle(cornerRadius: IslandLayout.timerRowHeight / 2, style: .continuous))

            if timer.items.isEmpty {
                Text("Add as many as you like, then name them.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A circle that starts a countdown of its length. It lights up in the timer's color.
private struct TimerPresetButton: View {
    let minutes: Int
    let action: () -> Void
    /// Not private, so that the page can still create one.
    @State var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: -1) {
                Text("\(minutes)")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("min")
                    .font(.system(size: 8.5, weight: .semibold))
                    .opacity(0.55)
            }
            .foregroundStyle(isHovered ? Color.orange : .white)
            .frame(width: TimerPageMetrics.presetSize, height: TimerPageMetrics.presetSize)
            .background(isHovered ? Color.orange.opacity(0.2) : .white.opacity(0.08), in: Circle())
            .overlay(Circle().strokeBorder(isHovered ? Color.orange.opacity(0.7) : .white.opacity(0.1),
                                           lineWidth: 1.5))
            .contentShape(Circle())
        }
        .buttonStyle(IslandControlButtonStyle(pressedScale: 0.85, hoverScale: 1.07, hoverBackgroundOpacity: 0))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) { isHovered = hovering }
        }
        .help("Start a \(minutes) minute timer")
        .accessibilityLabel("\(minutes) minute timer")
    }
}

private struct TimerRowView: View {
    private let timer: TimerManager
    private let item: TimerItem
    private let editing: FocusState<TimerItem.ID?>.Binding

    init(timer: TimerManager, item: TimerItem, editing: FocusState<TimerItem.ID?>.Binding) {
        self.timer = timer
        self.item = item
        self.editing = editing
    }

    private var tint: Color { item.isDone ? .green : .orange }

    private var status: String {
        if item.isDone { return "Time's up" }
        if item.isRunning { return item.kind == .countdown ? "Counting down" : "Running" }
        return "Paused"
    }

    var body: some View {
        HStack(spacing: 10) {
            TimerPlayButton(item: item) { timer.toggle(item.id) }

            VStack(alignment: .leading, spacing: 2) {
                TextField(item.defaultName, text: Binding(
                    get: { item.label },
                    set: { timer.rename(item.id, to: $0) }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .bold))
                .focused(editing, equals: item.id)
                .onSubmit { editing.wrappedValue = nil }
                .help("Click to name it")

                Text(status)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(item.isRunning || item.isDone ? tint : .white.opacity(0.4))
                    .contentTransition(.opacity)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            TimelineView(.animation(minimumInterval: 0.05, paused: !item.isRunning)) { context in
                Text(item.kind == .countdown
                     ? item.clock(at: context.date)
                     : TimerManager.stopwatchText(item.elapsed(at: context.date)))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            // A paused time sits back.
            .opacity(item.isRunning || item.isDone ? 1 : 0.45)
            .scaleEffect(item.isRunning || item.isDone ? 1 : 0.9, anchor: .trailing)

            // A finished countdown has no extra button, but keeps the space so the times line up.
            ZStack { extraButton }
                .frame(width: 30)

            PanelIconButton(symbolName: "xmark", label: "Remove") {
                if editing.wrappedValue == item.id { editing.wrappedValue = nil }
                timer.remove(item.id)
            }
        }
        // The ring sits the same distance from the rounded end as from the top and bottom.
        .padding(.leading, 7)
        .padding(.trailing, 12)
        .frame(maxHeight: .infinity)
        .background(.white.opacity(0.07), in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(tint.opacity(item.isRunning || item.isDone ? 0.35 : 0), lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    @ViewBuilder
    private var extraButton: some View {
        if item.kind == .stopwatch {
            PanelIconButton(symbolName: "arrow.counterclockwise", label: "Back to zero") {
                timer.reset(item.id)
            }
        } else if !item.isDone {
            Button { timer.addMinute(item.id) } label: {
                Text("+1m")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(width: 30, height: 22)
                    .background(.white.opacity(0.08), in: Capsule())
            }
            .buttonStyle(IslandControlButtonStyle(pressedScale: 0.85))
            .help("Add a minute")
        }
    }
}

/// Play and pause inside a ring. Each press sends a pulse outwards.
private struct TimerPlayButton: View {
    private let item: TimerItem
    private let action: () -> Void

    init(item: TimerItem, action: @escaping () -> Void) {
        self.item = item
        self.action = action
    }

    private nonisolated struct Pulse {
        var scale: CGFloat = 1
        var opacity: Double = 0
    }

    private var tint: Color { item.isDone ? .green : .orange }

    private var symbolName: String {
        if item.isDone { return "arrow.counterclockwise" }
        return item.isRunning ? "pause.fill" : "play.fill"
    }

    private var label: String {
        if item.isDone { return "Start again" }
        return item.isRunning ? "Pause" : "Start"
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(tint.opacity(item.isRunning || item.isDone ? 0.22 : 0.08))
                Circle()
                    .stroke(.white.opacity(0.12), lineWidth: 2.5)
                ring
                Image(systemName: symbolName)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(item.isRunning || item.isDone ? tint : .white)
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(width: 32, height: 32)
        }
        .buttonStyle(IslandControlButtonStyle(pressedScale: 0.78, hoverScale: 1.1, hoverBackgroundOpacity: 0))
        .background(pulse)
        .help(label)
        .accessibilityLabel(label)
    }

    /// Empties as a countdown runs. For a stopwatch it goes round once a minute.
    private var ring: some View {
        TimelineView(.animation(minimumInterval: 0.05, paused: !item.isRunning)) { context in
            Circle()
                .trim(from: 0, to: fraction(at: context.date))
                .stroke(tint.opacity(item.isRunning || item.isDone ? 1 : 0.5),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }

    private func fraction(at date: Date) -> CGFloat {
        if item.isDone { return 1 }
        if item.kind == .stopwatch {
            return CGFloat(item.elapsed(at: date).truncatingRemainder(dividingBy: 60) / 60)
        }
        return item.length > 0 ? CGFloat(item.remaining(at: date) / item.length) : 0
    }

    private var pulse: some View {
        Circle()
            .stroke(item.isRunning ? Color.orange : item.isDone ? .green : .white, lineWidth: 2)
            .frame(width: 32, height: 32)
            .keyframeAnimator(initialValue: Pulse(), trigger: item.isRunning) { content, value in
                content
                    .scaleEffect(value.scale)
                    .opacity(value.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    MoveKeyframe(1)
                    CubicKeyframe(1.85, duration: 0.5)
                }
                KeyframeTrack(\.opacity) {
                    MoveKeyframe(0.9)
                    LinearKeyframe(0, duration: 0.5)
                }
            }
            .allowsHitTesting(false)
    }
}

/// The closed island's timer symbol, with a count when there are several. It bounces when
/// one is added, removed, paused or resumed.
struct TimerGlyph: View {
    @ObservedObject var timer: TimerManager

    private var symbolName: String {
        guard let item = timer.featured else { return "timer" }
        if !item.isRunning { return "pause.fill" }
        return item.kind == .countdown ? "timer" : "stopwatch"
    }

    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: symbolName)
                .font(.system(size: 13, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: "\(timer.activeCount) \(symbolName)")
            if timer.activeCount > 1 {
                Text("\(timer.activeCount)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .foregroundStyle(.orange)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: symbolName)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: timer.activeCount)
    }
}

struct TimerDoneToastView: View {
    let name: String
    let size: CGSize

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Image(systemName: "timer")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.orange)
                    .frame(width: 22, height: 22)
                Spacer()
                Text("0:00")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
            }

            Text("Time's up · \(name)")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height - 10, alignment: .top)
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }
}
