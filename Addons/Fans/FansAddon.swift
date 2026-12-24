//
//  FansAddon.swift
//  Cutout
//
//  The fan control add-on. It adds a Fans page to the System page, with what the fans are doing
//  beside the temperatures and a note while they aren't left to macOS.
//

import AppKit
import SwiftUI
import Combine

/// Fan speeds, read a second at a time while anything of this add-on is on screen.
@MainActor
final class FanReadings: ObservableObject {
    @Published private(set) var reading: CoolingReading?

    private let sensors = CoolingSensors()
    private var watchers = 0
    private var loop: Task<Void, Never>?

    func attach() {
        watchers += 1
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let reading = await self.sensors.read()
                self.reading = reading
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func detach() {
        watchers = max(watchers - 1, 0)
        guard watchers == 0 else { return }
        loop?.cancel()
        loop = nil
    }
}

/// The Fans page.
private struct FansPage: View {
    @ObservedObject var fans: FanController
    @ObservedObject var readings: FanReadings
    let host: CutoutAddonHost

    var body: some View {
        FanControlView(fans: fans, host: host, reading: readings.reading)
            .onAppear {
                readings.attach()
                fans.lookForOtherFanApps()
            }
            .onDisappear { readings.detach() }
    }
}

/// Auto, Manual and Curve, at the top right of the Fans page.
private struct FansControls: View {
    @ObservedObject var fans: FanController
    @ObservedObject var readings: FanReadings

    var body: some View {
        let hasNoFans = readings.reading?.fans.isEmpty == true

        IslandSegmentedSwitch(options: FanController.Mode.allCases, selection: fans.mode,
                              segmentWidth: 62, title: { $0.title }) { mode in
            fans.lookForOtherFanApps()
            fans.select(mode)
        }
        .disabled(hasNoFans)
        .opacity(hasNoFans ? 0.4 : 1)
        .transition(.opacity)
        .onAppear { readings.attach() }
        .onDisappear { readings.detach() }
    }
}

/// A reminder, while Monitor shows, that the fans aren't left to macOS.
private struct FansStatus: View {
    @ObservedObject var fans: FanController

    var body: some View {
        if fans.mode != .auto {
            Label("Fans: \(fans.mode.title)", systemImage: "fanblades.fill")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.cyan)
                .transition(.opacity)
        }
    }
}

/// Each fan with how fast it is going, out of its fastest, in the cooling card.
private struct FansGauges: View {
    @ObservedObject var readings: FanReadings

    var body: some View {
        HStack(spacing: 14) {
            if let fans = readings.reading?.fans, !fans.isEmpty {
                ForEach(fans, id: \.index) { fan in
                    gauge(fan, name: fans.count > 1 ? "Fan \(fan.index + 1)" : "Fan")
                }
            } else {
                Text(readings.reading == nil ? "Reading sensors…" : "No fan readings")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { readings.attach() }
        .onDisappear { readings.detach() }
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

@objc(CutoutFansAddon)
final class FansAddon: NSObject, CutoutAddon {
    private var host: CutoutAddonHost?
    private let fans = FanController()
    private let readings = FanReadings()

    func start(host: CutoutAddonHost) {
        self.host = host
        // Back to the manual speeds or the curve that were in use. It never asks for a password.
        fans.restore()
    }

    func stop() {
        // Gives the fans back to macOS.
        fans.shutDown()
    }

    func settingsPage() -> [[String: Any]] { [] }

    func settingsState() -> [String: Any] { [:] }

    func perform(action: String) {}

    func contributions() -> [[String: Any]] {
        [
            ["slot": AddonContribution.systemPage, "id": "page", "title": "Fans"],
            ["slot": AddonContribution.systemControls, "id": "controls", "page": "\(Self.addonID)/page"],
            ["slot": AddonContribution.systemStatus, "id": "status"],
            ["slot": AddonContribution.systemCooling, "id": "gauges"]
        ]
    }

    /// The id of this add-on, which Cutout puts before a contribution's own to name it.
    private static let addonID = "com.swondi.cutout.addon.fans"

    func view(for id: String) -> Any? {
        guard let host else { return nil }
        switch id {
        case "page": return AnyView(FansPage(fans: fans, readings: readings, host: host))
        case "controls": return AnyView(FansControls(fans: fans, readings: readings))
        case "status": return AnyView(FansStatus(fans: fans))
        case "gauges": return AnyView(FansGauges(readings: readings))
        default: return nil
        }
    }
}
