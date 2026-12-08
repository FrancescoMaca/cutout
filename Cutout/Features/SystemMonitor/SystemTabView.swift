import SwiftUI
import Combine

struct SystemTabView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var fans: FanController
    let model: IslandModel
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    private static let spacing: CGFloat = 8
    private static let coolingHeight: CGFloat = 52
    private static let networkHeight: CGFloat = 28
    private static let pageSpring = Animation.spring(response: 0.38, dampingFraction: 0.9)

    var body: some View {
        VStack(spacing: 10) {
            topBar
                .frame(height: 30)

            pages
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .onAppear {
            monitor.setSampling(true, for: .tab)
            fans.lookForOtherFanApps()
        }
        .onDisappear { monitor.setSampling(false, for: .tab) }
    }

    /// The two pages lie on top of each other, so neither pushes the other around while one
    /// fades into the next. The cooling card is on both, so it is drawn once, over a gap each
    /// page leaves for it, and glides from one place to the other.
    private var pages: some View {
        ZStack(alignment: .top) {
            if fans.showsFans {
                VStack(spacing: Self.spacing) {
                    coolingGap
                    FanControlView(fans: fans, model: model, reading: monitor.cooling)
                }
                .transition(pageTransition(from: 14))
            } else {
                readings
                    .transition(pageTransition(from: -14))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .top) {
            GeometryReader { geo in
                // On Monitor, only the network row is under it.
                let monitorTop = geo.size.height - Self.coolingHeight - Self.spacing - Self.networkHeight

                CoolingCard(reading: monitor.cooling)
                    .frame(height: Self.coolingHeight)
                    .offset(y: fans.showsFans ? 0 : max(monitorTop, 0))
            }
            .allowsHitTesting(false)
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : Self.pageSpring, value: fans.showsFans)
    }

    private var coolingGap: some View {
        Color.clear.frame(height: Self.coolingHeight)
    }

    /// The old page is gone quickly, and the new one follows it in from its own side.
    private func pageTransition(from distance: CGFloat) -> AnyTransition {
        let slide: AnyTransition = reduceMotion ? .identity : .offset(x: distance)
        return .asymmetric(
            insertion: .opacity.combined(with: slide)
                .animation(.easeOut(duration: 0.24).delay(0.08)),
            removal: .opacity.animation(.easeOut(duration: 0.1)))
    }

    private var topBar: some View {
        HStack(spacing: 0) {
            IslandSegmentedSwitch(options: [false, true], selection: fans.showsFans, segmentWidth: 68,
                                  title: { $0 ? "Fans" : "Monitor" }) { showsFans in
                fans.lookForOtherFanApps()
                fans.showsFans = showsFans
            }

            Spacer(minLength: 8)

            ZStack(alignment: .trailing) {
                if fans.showsFans {
                    let hasNoFans = monitor.cooling?.fans.isEmpty == true

                    IslandSegmentedSwitch(options: FanController.Mode.allCases, selection: fans.mode,
                                          segmentWidth: 62, title: { $0.title }) { mode in
                        fans.lookForOtherFanApps()
                        fans.select(mode)
                    }
                    .disabled(hasNoFans)
                    .opacity(hasNoFans ? 0.4 : 1)
                    .transition(.opacity)
                } else if fans.mode != .auto {
                    // A reminder that the fans aren't left to macOS.
                    Label("Fans: \(fans.mode.title)", systemImage: "fanblades.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.cyan)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: fans.showsFans)
        }
    }

    private var readings: some View {
        VStack(spacing: Self.spacing) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("CPU").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.5))
                    Text(percent(monitor.cpuUsage))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                .frame(width: 66, alignment: .leading)

                Sparkline(values: monitor.cpuHistory, capacity: 40)
                    .frame(maxHeight: .infinity)
            }
            .padding(10)
            // Takes whatever height the other rows leave, so the page ends where it should.
            .frame(maxHeight: .infinity)
            .panelCard()

            HStack(spacing: 8) {
                gauge("Memory", fraction: Double(monitor.memoryUsed) / Double(max(monitor.memoryTotal, 1)),
                      detail: "\(memory(monitor.memoryUsed)) of \(memory(monitor.memoryTotal))")
                gauge("Disk", fraction: Double(monitor.diskUsed) / Double(max(monitor.diskTotal, 1)),
                      detail: "\(disk(monitor.diskTotal - monitor.diskUsed)) free")
            }
            .fixedSize(horizontal: false, vertical: true)

            coolingGap

            HStack {
                Label(rate(monitor.downloadRate), systemImage: "arrow.down")
                Spacer()
                Label(rate(monitor.uploadRate), systemImage: "arrow.up")
            }
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.75))
            .padding(.horizontal, 12)
            .frame(height: Self.networkHeight)
            .panelCard(cornerRadius: 10)
        }
    }

    private func gauge(_ title: String, fraction: Double, detail: String) -> some View {
        let clamped = min(max(fraction, 0), 1)

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).foregroundStyle(.white.opacity(0.5))
                Spacer()
                Text(percent(clamped)).monospacedDigit()
            }
            .font(.system(size: 11, weight: .semibold))

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule()
                        .fill(clamped > 0.9 ? Color.red : .white.opacity(0.85))
                        .frame(width: max(5, geo.size.width * clamped))
                }
            }
            .frame(height: 5)

            Text(detail)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
        }
        .padding(10)
        .panelCard()
    }

    private func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }

    private func memory(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .memory)
    }

    private func disk(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func rate(_ bytesPerSecond: Double) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytesPerSecond), countStyle: .file) + "/s"
    }
}

/// Temperatures on the left, then each fan with how fast it is going, out of its fastest.
private struct CoolingCard: View {
    let reading: CoolingReading?

    var body: some View {
        HStack(spacing: 14) {
            temperature("CPU temp", reading?.cpuTemperature)
            temperature("GPU temp", reading?.gpuTemperature)

            Rectangle()
                .fill(.white.opacity(0.12))
                .frame(width: 1, height: 28)

            if let fans = reading?.fans, !fans.isEmpty {
                ForEach(fans, id: \.index) { fan in
                    gauge(fan, name: fans.count > 1 ? "Fan \(fan.index + 1)" : "Fan")
                }
            } else {
                Text(reading == nil ? "Reading sensors…" : "No fan readings")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
        .panelCard()
    }

    private func temperature(_ title: String, _ degrees: Double?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.5))
            Text(degrees.map { "\(Int($0.rounded()))°C" } ?? "—")
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle((degrees ?? 0) >= 90 ? Color.orange : .white)
        }
        .fixedSize()
    }

    private func gauge(_ fan: FanReading, name: String) -> some View {
        let fraction = fan.maximum > 0 ? min(max(fan.speed / fan.maximum, 0), 1) : 0

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(name)
                    .foregroundStyle(.white.opacity(0.5))
                Spacer(minLength: 2)
                Text(fan.speed < 1 ? "Off" : "\(Int(fan.speed.rounded())) rpm")
                    .monospacedDigit()
            }
            .font(.system(size: 10.5, weight: .semibold))
            .lineLimit(1)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule()
                        .fill(Color.cyan)
                        .frame(width: fan.speed < 1 ? 0 : max(5, geo.size.width * fraction))
                }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct Sparkline: View {
    let values: [Double]
    let capacity: Int

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 2) {
                Spacer(minLength: 0)
                ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                    Capsule()
                        .fill(value > 0.85 ? Color.orange : .white.opacity(0.7))
                        .frame(width: max(1, geo.size.width / CGFloat(capacity) - 2),
                               height: max(2, geo.size.height * value))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
    }
}
