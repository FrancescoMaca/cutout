import SwiftUI
import Combine

struct SystemTabView: View {
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var addons: AddonManager
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    /// "monitor", or the key of a page an add-on brought.
    @State private var page = Self.monitorPage

    private static let monitorPage = "monitor"
    private static let spacing: CGFloat = 8
    private static let coolingHeight: CGFloat = 52
    private static let networkHeight: CGFloat = 28
    private static let pageSpring = Animation.spring(response: 0.38, dampingFraction: 0.9)

    /// The pages add-ons put beside Monitor. With none, there is only Monitor and no switch.
    private var extraPages: [AddonManager.Contribution] {
        addons.contributions(to: AddonContribution.systemPage)
    }

    /// The page showing. An add-on's page is gone with the add-on.
    private var currentPage: String {
        extraPages.contains { $0.key == page } ? page : Self.monitorPage
    }

    var body: some View {
        VStack(spacing: 10) {
            if !extraPages.isEmpty {
                topBar
                    .frame(height: 30)
            }

            pages
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 14)
        .onAppear { monitor.setSampling(true, for: .tab) }
        .onDisappear { monitor.setSampling(false, for: .tab) }
    }

    /// The pages lie on top of each other, so neither pushes the other around while one
    /// fades into the next. The cooling card is on all of them, so it is drawn once, over a gap each
    /// page leaves for it, and glides from one place to the other.
    private var pages: some View {
        let showsMonitor = currentPage == Self.monitorPage

        return ZStack(alignment: .top) {
            if !showsMonitor, let extra = extraPages.first(where: { $0.key == currentPage }) {
                VStack(spacing: Self.spacing) {
                    coolingGap
                    addons.view(for: extra)
                }
                .id(extra.key)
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

                CoolingCard(reading: monitor.cooling, addons: addons)
                    .frame(height: Self.coolingHeight)
                    .offset(y: showsMonitor ? max(monitorTop, 0) : 0)
            }
            .allowsHitTesting(false)
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : Self.pageSpring, value: currentPage)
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
        let options = [Self.monitorPage] + extraPages.map(\.key)

        return HStack(spacing: 0) {
            IslandSegmentedSwitch(options: options, selection: currentPage, segmentWidth: 68,
                                  title: { key in extraPages.first { $0.key == key }?.title ?? "Monitor" }) { page = $0 }

            Spacer(minLength: 8)

            // What the add-on of the page showing has to say or to offer.
            ZStack(alignment: .trailing) {
                if currentPage == Self.monitorPage {
                    ForEach(addons.contributions(to: AddonContribution.systemStatus)) { addons.view(for: $0) }
                } else {
                    ForEach(addons.contributions(to: AddonContribution.systemControls, page: currentPage)) {
                        addons.view(for: $0)
                    }
                }
            }
            .animation(.easeInOut(duration: 0.2), value: currentPage)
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

/// Temperatures on the left, then whatever add-ons show beside them, such as each fan and how fast
/// it is going.
private struct CoolingCard: View {
    let reading: CoolingReading?
    @ObservedObject var addons: AddonManager

    var body: some View {
        let extras = addons.contributions(to: AddonContribution.systemCooling)

        HStack(spacing: 14) {
            temperature("CPU temp", reading?.cpuTemperature)
            temperature("GPU temp", reading?.gpuTemperature)

            if extras.isEmpty {
                Spacer(minLength: 0)
            } else {
                Rectangle()
                    .fill(.white.opacity(0.12))
                    .frame(width: 1, height: 28)

                ForEach(extras) { addons.view(for: $0) }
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
