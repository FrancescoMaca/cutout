//
//  FanViews.swift
//  Cutout
//

import SwiftUI
import Combine

/// A row of choices in a capsule, with a highlight that slides to the chosen one.
struct IslandSegmentedSwitch<Option: Hashable>: View {
    private let options: [Option]
    private let selection: Option
    private let segmentWidth: CGFloat
    private let title: (Option) -> String
    private let onSelect: (Option) -> Void
    @Namespace private var highlight

    init(options: [Option], selection: Option, segmentWidth: CGFloat,
         title: @escaping (Option) -> String, onSelect: @escaping (Option) -> Void) {
        self.options = options
        self.selection = selection
        self.segmentWidth = segmentWidth
        self.title = title
        self.onSelect = onSelect
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let isSelected = selection == option

                Button {
                    onSelect(option)
                } label: {
                    Text(title(option))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(isSelected ? 1 : 0.55))
                        .frame(width: segmentWidth, height: 24)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(.white.opacity(0.17))
                                    .matchedGeometryEffect(id: "highlight", in: highlight)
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
        .animation(IslandModel.hoverSpring, value: selection)
    }
}

/// The part of the System page under the live readings: what is being done with the fans.
struct FanControlView: View {
    @ObservedObject var fans: FanController
    let model: IslandModel
    let reading: CoolingReading?

    private var readings: [FanReading] { reading?.fans ?? [] }

    /// Which of the views below is showing. It also changes without a new mode being chosen,
    /// once the fans have been taken over.
    private enum Page: Equatable {
        case automatic, waiting, manual, curve
    }

    private var page: Page {
        switch fans.mode {
        case .auto:
            return .automatic
        case .manual:
            return fans.status == .starting || fans.manualSpeeds.count != readings.count ? .waiting : .manual
        case .curve:
            return fans.status == .starting ? .waiting : .curve
        }
    }

    private static let swap = AnyTransition.asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.98))
            .animation(.easeOut(duration: 0.22).delay(0.07)),
        removal: .opacity.animation(.easeOut(duration: 0.1)))

    var body: some View {
        // A ZStack, so the view going and the view coming share one space as they fade.
        ZStack {
            switch page {
            case .automatic:
                automatic.transition(Self.swap)
            case .waiting:
                WaitingForFans().transition(Self.swap)
            case .manual:
                manual.transition(Self.swap)
            case .curve:
                curve.transition(Self.swap)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.22), value: page)
    }

    /// Something that matters more than the usual line of help while controlling the fans.
    private var warning: String? {
        if fans.status == .tooHot { return "Too hot: full speed until it cools down" }
        if let other = fans.otherFanApp { return "Quit \(other), or they'll fight over the fans" }
        return nil
    }

    private var automatic: some View {
        Group {
            if reading != nil && readings.isEmpty {
                PanelEmptyState(symbolName: "fanblades", title: "No fans to control",
                                detail: "This Mac doesn't report any.")
            } else if let message = fans.message {
                PanelEmptyState(symbolName: "exclamationmark.triangle.fill",
                                title: "macOS is in charge of the fans", detail: message)
            } else if let other = fans.otherFanApp {
                PanelEmptyState(symbolName: "exclamationmark.triangle.fill", title: "\(other) is running",
                                detail: "Quit it before using Manual or Curve, or they'll fight.")
            } else {
                PanelEmptyState(symbolName: "fanblades.fill", title: "macOS is in charge of the fans",
                                detail: fans.isHelperInstalled
                                    ? "Manual or Curve comes back by itself when Cutout opens."
                                    : "The first time, Manual or Curve asks for your password to install a helper.")
            }
        }
        .panelCard()
        .overlay(alignment: .bottomTrailing) {
            if fans.isHelperInstalled {
                PanelChip(title: "Remove helper", isSelected: false) { fans.removeHelper() }
                    .help("Uninstall the fan helper. Asks for your password.")
                    .padding(8)
            }
        }
    }

    // MARK: - Manual

    private var manual: some View {
        VStack(spacing: 6) {
            Spacer(minLength: 0)

            ForEach(Array(readings.indices.prefix(3)), id: \.self) { position in
                if position < fans.manualSpeeds.count {
                    sliderRow(position, fan: readings[position])
                }
            }

            Spacer(minLength: 0)

            Text(warning ?? slowNote)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(warning == nil ? .white.opacity(0.45) : Color.orange)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            HStack(spacing: 6) {
                PanelChip(title: "Off", isSelected: allAt(0)) { fans.setAllManual(0) }
                ForEach([25, 50, 75], id: \.self) { percent in
                    PanelChip(title: "\(percent)%", isSelected: allAt(Double(percent) / 100)) {
                        fans.setAllManual(Double(percent) / 100)
                    }
                }
                PanelChip(title: "Max", isSelected: allAt(1)) { fans.setAllManual(1) }

                if readings.count > 1 {
                    Spacer(minLength: 4)
                    PanelChip(title: fans.isLinked ? "Linked" : "Separate", isSelected: fans.isLinked) {
                        fans.toggleLinked()
                    }
                    .help("Move the fans together or one at a time")
                }
            }
        }
        .padding(10)
        .panelCard()
    }

    private func sliderRow(_ position: Int, fan: FanReading) -> some View {
        let speed = fans.manualSpeeds[position]

        return HStack(spacing: 10) {
            Text(readings.count > 1 ? "Fan \(position + 1)" : "Fan")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 40, alignment: .leading)

            FanSlider(fraction: fan.maximum > 0 ? speed / fan.maximum : 0, model: model) { fraction in
                fans.setManual(fraction, fan: position)
            }
            .accessibilityLabel("Fan \(position + 1) speed")

            Text(speed < 1 ? "Off" : "\(Int(speed.rounded())) rpm")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .frame(width: 68, alignment: .trailing)
        }
        .frame(height: 30)
    }

    private func allAt(_ fraction: Double) -> Bool {
        fans.manualSpeeds.count == readings.count && zip(fans.manualSpeeds, readings).allSatisfy { speed, fan in
            abs(speed - FanController.speed(fraction, of: fan)) < 1
        }
    }

    /// Speeds under the Mac's own minimum are allowed, but not every Mac follows them.
    private var slowNote: String {
        let isSlow = zip(fans.manualSpeeds, readings).contains { speed, fan in speed < fan.minimum }
        guard isSlow, let minimum = readings.first?.minimum else {
            return "The readings above show what the fans are really doing."
        }
        return "Under your Mac's \(Int(minimum)) rpm minimum. Check the real speed above."
    }

    // MARK: - Curve

    private var curve: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(FanSensor.allCases) { sensor in
                    let isAvailable = reading.map { sensor.temperature(in: $0) != nil } ?? true
                    PanelChip(title: sensor.title, isSelected: fans.sensor == sensor) {
                        fans.selectSensor(sensor)
                    }
                    .disabled(!isAvailable)
                    .opacity(isAvailable ? 1 : 0.35)
                }
            }

            FanCurveGraph(fans: fans, model: model, maximum: readings.first?.maximum ?? 0, warning: warning)
                .panelCard()
        }
    }
}

/// Shown while the fans are being taken over. Going between Manual and Curve takes only a
/// moment, so the spinner holds back rather than flashing up and away.
private struct WaitingForFans: View {
    @State private var isShown = false

    var body: some View {
        VStack(spacing: 10) {
            ProgressView()
                .controlSize(.small)
            Text("Taking over the fans. This can take a few seconds.")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
        }
        .opacity(isShown ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .panelCard()
        .onAppear {
            withAnimation(.easeIn(duration: 0.2).delay(0.45)) { isShown = true }
        }
    }
}

/// A slider from stopped to full speed. The island stays open while it's dragged.
private struct FanSlider: View {
    let fraction: Double
    let model: IslandModel
    let onChange: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let clamped = min(max(fraction, 0), 1)
            let travel = max(geo.size.width - 16, 1)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.12))
                    .frame(height: 6)
                Capsule()
                    .fill(Color.cyan)
                    .frame(width: 8 + travel * clamped, height: 6)
                Circle()
                    .fill(.white)
                    .frame(width: 16, height: 16)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .offset(x: travel * clamped)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        model.holdOpen = true
                        onChange(min(max((value.location.x - 8) / travel, 0), 1))
                    }
                    .onEnded { _ in model.releaseKeyboardHold() }
            )
        }
        .frame(height: 22)
    }
}

/// The fan curve, with points that can be dragged. Temperature runs across and speed runs up.
private struct FanCurveGraph: View {
    @ObservedObject var fans: FanController
    let model: IslandModel
    /// The first fan's fastest speed, for showing speeds in rpm.
    let maximum: Double
    let warning: String?

    /// The point last touched, which the minus button removes.
    @State var selected: Int?
    @State var dragged: Int?
    @State var isPressed = false

    var body: some View {
        GeometryReader { geo in
            let plot = CGRect(x: 12, y: 12, width: max(geo.size.width - 24, 1),
                              height: max(geo.size.height - 30, 1))

            ZStack(alignment: .topLeading) {
                grid(plot)
                line(plot)
                if let temperature = fans.curveTemperature {
                    marker(temperature, plot: plot)
                }
                handles(plot)
            }
            .contentShape(Rectangle())
            .gesture(drag(plot))
        }
        .overlay(alignment: .topLeading) { buttons }
        .overlay(alignment: .bottomTrailing) { caption }
        .onDisappear {
            if isPressed { model.releaseKeyboardHold() }
        }
    }

    private func position(_ temperature: Double, _ speed: Double, in plot: CGRect) -> CGPoint {
        let range = FanCurve.temperatures
        let across = (temperature - range.lowerBound) / (range.upperBound - range.lowerBound)
        return CGPoint(x: plot.minX + plot.width * across, y: plot.maxY - plot.height * speed)
    }

    private func grid(_ plot: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                for speed in [0, 0.5, 1] {
                    path.move(to: position(FanCurve.temperatures.lowerBound, speed, in: plot))
                    path.addLine(to: position(FanCurve.temperatures.upperBound, speed, in: plot))
                }
            }
            .stroke(.white.opacity(0.09), lineWidth: 1)

            ForEach([40, 60, 80], id: \.self) { temperature in
                Text("\(temperature)°")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.35))
                    .position(x: position(Double(temperature), 0, in: plot).x, y: plot.maxY + 9)
            }
        }
    }

    private func line(_ plot: CGRect) -> some View {
        let points = fans.curve.points
        // Drawn from the same sums the fans follow, in steps too small to see. The points
        // themselves are included, so the line passes exactly through each one.
        let range = FanCurve.temperatures
        let steps = Array(stride(from: range.lowerBound, through: range.upperBound, by: 0.5))
        let corners = (steps + points.map(\.temperature)).sorted()
            .map { position($0, fans.curve.speed(at: $0), in: plot) }

        let stroke = Path { path in path.addLines(corners) }
        let area = Path { path in
            path.addLines(corners)
            path.addLine(to: CGPoint(x: plot.maxX, y: plot.maxY))
            path.addLine(to: CGPoint(x: plot.minX, y: plot.maxY))
            path.closeSubpath()
        }

        return ZStack {
            area.fill(LinearGradient(colors: [.cyan.opacity(0.28), .cyan.opacity(0.02)],
                                     startPoint: .top, endPoint: .bottom))
            stroke.stroke(Color.cyan, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
    }

    /// Where the sensor is right now.
    private func marker(_ temperature: Double, plot: CGRect) -> some View {
        let range = FanCurve.temperatures
        let shown = min(max(temperature, range.lowerBound), range.upperBound)
        let x = position(shown, 0, in: plot).x

        return Path { path in
            path.move(to: CGPoint(x: x, y: plot.minY))
            path.addLine(to: CGPoint(x: x, y: plot.maxY))
        }
        .stroke(.orange.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
    }

    private func handles(_ plot: CGRect) -> some View {
        // Each handle gets its own copy of the point, so removing one can't leave a stale index.
        ForEach(Array(fans.curve.points.enumerated()), id: \.offset) { index, point in
            let isChosen = selected == index

            Circle()
                .fill(isChosen ? Color.cyan : .white)
                .frame(width: 11, height: 11)
                .overlay(Circle().strokeBorder(isChosen ? Color.white : .cyan, lineWidth: 2))
                .scaleEffect(dragged == index ? 1.35 : 1)
                .position(position(point.temperature, point.speed, in: plot))
        }
    }

    private func drag(_ plot: CGRect) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !isPressed {
                    isPressed = true
                    model.holdOpen = true
                    dragged = nearest(value.startLocation, in: plot)
                    if let dragged { selected = dragged }
                }
                guard let dragged else { return }

                let range = FanCurve.temperatures
                let across = (value.location.x - plot.minX) / plot.width
                let temperature = range.lowerBound + across * (range.upperBound - range.lowerBound)
                let speed = (plot.maxY - value.location.y) / plot.height
                fans.editCurve { $0.move(dragged, temperature: temperature, speed: speed) }
            }
            .onEnded { _ in
                isPressed = false
                dragged = nil
                fans.saveCurve()
                model.releaseKeyboardHold()
            }
    }

    /// The point close enough to a press to be the one meant.
    private func nearest(_ press: CGPoint, in plot: CGRect) -> Int? {
        let distances = fans.curve.points.enumerated().map { index, point in
            let spot = position(point.temperature, point.speed, in: plot)
            return (index: index, distance: hypot(spot.x - press.x, spot.y - press.y))
        }
        guard let closest = distances.min(by: { $0.distance < $1.distance }),
              closest.distance <= 22 else { return nil }
        return closest.index
    }

    private var buttons: some View {
        let count = fans.curve.points.count

        return HStack(spacing: 2) {
            PanelIconButton(symbolName: "plus", label: "Add a point") {
                fans.editCurve { selected = $0.addPoint() ?? selected }
                fans.saveCurve()
            }
            .disabled(count >= FanCurve.pointCounts.upperBound)

            PanelIconButton(symbolName: "minus", label: "Remove the highlighted point") {
                guard let index = selected else { return }
                fans.editCurve { $0.removePoint(at: index) }
                fans.saveCurve()
                selected = nil
            }
            .disabled(selected == nil || count <= FanCurve.pointCounts.lowerBound)
            .opacity(selected == nil || count <= FanCurve.pointCounts.lowerBound ? 0.35 : 1)

            PanelIconButton(symbolName: "arrow.counterclockwise", label: "Start the curve over") {
                fans.editCurve { $0 = .standard }
                fans.saveCurve()
                selected = nil
            }
        }
        .padding(4)
    }

    /// The point being dragged, or what the curve is asking for now.
    private var caption: some View {
        let text: String
        if let dragged, fans.curve.points.indices.contains(dragged) {
            let point = fans.curve.points[dragged]
            text = "\(Int(point.temperature))°C → \(speedText(point.speed))"
        } else if let warning {
            text = warning
        } else if let temperature = fans.curveTemperature {
            text = "Now \(Int(temperature.rounded()))°C → \(speedText(fans.curve.speed(at: temperature)))"
        } else {
            text = "Drag the points"
        }

        return Text(text)
            .font(.system(size: 10.5, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(warning != nil && dragged == nil ? Color.orange : .white.opacity(0.85))
            .padding(.horizontal, 8)
            .frame(height: 20)
            .background(.black.opacity(0.45), in: Capsule())
            .padding(.trailing, 10)
            .padding(.bottom, 20)
            .allowsHitTesting(false)
    }

    private func speedText(_ fraction: Double) -> String {
        if fraction <= 0.01 { return "Off" }
        guard maximum > 0 else { return "\(Int((fraction * 100).rounded()))%" }
        let fan = FanReading(index: 0, speed: 0, minimum: 0, maximum: maximum)
        return "\(Int(FanController.speed(fraction, of: fan))) rpm"
    }
}
