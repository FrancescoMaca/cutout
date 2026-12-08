//
//  FanController.swift
//  Cutout
//

import AppKit
import Combine

/// Decides what the fans should do and keeps telling the fan helper, which does it.
///
/// The helper is installed with the administrator password the first time you take over. After
/// that, Cutout goes back to the last mode that worked as soon as it opens, without asking.
@MainActor
final class FanController: ObservableObject {
    nonisolated enum Mode: String, CaseIterable, Sendable {
        case auto
        case manual
        case curve

        var title: String {
            switch self {
            case .auto: return "Auto"
            case .manual: return "Manual"
            case .curve: return "Curve"
            }
        }
    }

    nonisolated enum Status: Sendable {
        case idle
        /// Waiting for the password, or for macOS to let go of the fans.
        case starting
        case active
        /// The helper has the fans at full speed until the processor cools down.
        case tooHot
    }

    /// Whether the System page is showing the fans.
    @Published var showsFans = false
    @Published private(set) var mode: Mode = .auto {
        didSet { stayAwake(mode != .auto) }
    }
    @Published private(set) var status: Status = .idle
    /// Why Cutout gave the fans back, when it wasn't asked to.
    @Published private(set) var message: String?
    /// The speed asked for per fan in manual mode, in rpm. Empty until the fans have been read.
    @Published private(set) var manualSpeeds: [Double] = []
    /// What the curve's sensor read last.
    @Published private(set) var curveTemperature: Double?
    @Published private(set) var curve: FanCurve
    @Published private(set) var sensor: FanSensor
    /// Whether moving one fan's slider moves them all.
    @Published private(set) var isLinked: Bool
    /// Another fan app that is running, which would fight with this one.
    @Published private(set) var otherFanApp: String?
    @Published private(set) var isHelperInstalled = FanHelperLink.isInstalled

    private let link = FanHelperLink()
    private let sensors = CoolingSensors()
    private var loop: Task<Void, Never>?
    private var fans: [FanReading] = []
    /// The temperature the curve acts on. It follows a rise at once and a fall only once it's
    /// clear, so the fans don't keep changing pitch.
    private var heldTemperature: Double?
    private var needsApply = false
    /// Set by a choice you make, so that a password prompt never appears on its own.
    private var mayAskForPassword = false
    private var isAsleep = false
    private var activity: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    private static let fallMargin = 3.0
    private static let attempts = 3

    private enum Key {
        static let curve = "fanCurve"
        static let sensor = "fanSensor"
        static let linked = "fansLinked"
        static let mode = "fanMode"
        static let manualSpeeds = "fanManualSpeeds"
    }

    init() {
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: Key.curve)
            .flatMap { try? JSONDecoder().decode(FanCurve.self, from: $0) }
        curve = saved.flatMap { $0.isValid ? $0 : nil } ?? .standard
        sensor = defaults.string(forKey: Key.sensor).flatMap(FanSensor.init(rawValue:)) ?? .processor
        isLinked = defaults.object(forKey: Key.linked) as? Bool ?? true

        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.willSleepNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.isAsleep = true
                self?.needsApply = true
            }
            .store(in: &cancellables)
        center.publisher(for: NSWorkspace.didWakeNotification)
            .delay(for: .seconds(3), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.isAsleep = false
                self?.needsApply = true
            }
            .store(in: &cancellables)
    }

    /// Goes back to the manual speeds or the curve that were in use. It never asks for a
    /// password: without a working helper, macOS keeps the fans.
    func restore() {
        let defaults = UserDefaults.standard
        guard mode == .auto,
              let saved = defaults.string(forKey: Key.mode).flatMap(Mode.init(rawValue:)),
              saved != .auto else { return }
        manualSpeeds = saved == .manual
            ? defaults.array(forKey: Key.manualSpeeds) as? [Double] ?? []
            : []
        status = .starting
        mode = saved
        needsApply = true
        run()
    }

    func shutDown() {
        loop?.cancel()
        loop = nil
        Task { [link] in await link.stop() }
    }

    func removeHelper() {
        select(.auto)
        Task {
            do {
                try await link.uninstall()
                message = nil
            } catch {
                message = (error as? FanLinkError)?.message
            }
            isHelperInstalled = FanHelperLink.isInstalled
        }
    }

    // MARK: - Choices

    func select(_ newMode: Mode) {
        // Saved even if Cutout already gave the fans back, so choosing Auto sticks.
        if newMode == .auto { remember(.auto) }
        guard newMode != mode else { return }
        message = nil
        // Manual starts from whatever the fans are doing, so taking over changes nothing.
        manualSpeeds = []
        heldTemperature = nil
        curveTemperature = nil

        if newMode == .auto {
            status = .idle
        } else if mode == .auto {
            status = .starting
        }
        mode = newMode
        needsApply = true
        if newMode != .auto {
            mayAskForPassword = true
            run()
        }
    }

    /// `fraction` runs from 0, stopped, to 1, full speed.
    func setManual(_ fraction: Double, fan index: Int) {
        guard fans.count == manualSpeeds.count, manualSpeeds.indices.contains(index) else { return }
        if isLinked {
            setAllManual(fraction)
        } else {
            manualSpeeds[index] = Self.speed(fraction, of: fans[index])
            needsApply = true
        }
    }

    func setAllManual(_ fraction: Double) {
        guard fans.count == manualSpeeds.count else { return }
        manualSpeeds = fans.map { Self.speed(fraction, of: $0) }
        needsApply = true
    }

    func toggleLinked() {
        isLinked.toggle()
        UserDefaults.standard.set(isLinked, forKey: Key.linked)
    }

    func selectSensor(_ newSensor: FanSensor) {
        sensor = newSensor
        heldTemperature = nil
        curveTemperature = nil
        needsApply = true
        UserDefaults.standard.set(newSensor.rawValue, forKey: Key.sensor)
    }

    /// Changes take effect at once. `saveCurve` keeps them.
    func editCurve(_ edit: (inout FanCurve) -> Void) {
        edit(&curve)
        needsApply = true
    }

    func saveCurve() {
        if let data = try? JSONEncoder().encode(curve) {
            UserDefaults.standard.set(data, forKey: Key.curve)
        }
    }

    /// Also checks that the helper is still there.
    func lookForOtherFanApps() {
        isHelperInstalled = FanHelperLink.isInstalled
        let known = ["macs fan control", "mac fan", "fan speed", "fan control", "tg pro", "smcfancontrol"]
        otherFanApp = NSWorkspace.shared.runningApplications
            .compactMap(\.localizedName)
            .first { name in known.contains { name.lowercased().contains($0) } }
    }

    /// Rounded to 50 rpm, keeping both ends exact.
    static func speed(_ fraction: Double, of fan: FanReading) -> Double {
        if fraction >= 0.99 { return fan.maximum }
        if fraction <= 0.01 { return 0 }
        return min((fraction * fan.maximum / 50).rounded() * 50, fan.maximum)
    }

    // MARK: - Talking to the helper

    private func run() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            await self?.drive()
            guard let self, !Task.isCancelled else { return }
            self.loop = nil
            // You may have taken over again just as it was finishing.
            if self.mode != .auto { self.run() }
        }
    }

    /// Runs while Cutout has the fans, and ends once they are back with macOS.
    private func drive() async {
        var failures = 0

        while !Task.isCancelled {
            do {
                let isConnected = await link.isConnected
                if !isConnected {
                    guard mode != .auto else { return }
                    try await connect()
                }

                needsApply = false
                let line = await command()
                let reply = try await link.send(line)
                if reply.hasPrefix("error ") {
                    throw FanLinkError.failed(String(reply.dropFirst(6)))
                }

                if mode == .auto {
                    status = .idle
                    await link.stop()
                    return
                }
                if line != "auto" {
                    failures = 0
                    // From here on, only a new choice may bring up the password prompt.
                    mayAskForPassword = false
                    status = reply == "boost" ? .tooHot : .active
                    remember(mode)
                }

                // Every two seconds, or sooner after a change.
                for _ in 0..<10 where !needsApply {
                    try await Task.sleep(for: .milliseconds(200))
                }
            } catch is CancellationError {
                return
            } catch {
                await link.stop()
                guard mode != .auto else { return }

                // As the Mac starts, or just after it wakes, a second try can work.
                failures += 1
                if case FanLinkError.failed = error, failures < Self.attempts {
                    status = .starting
                    try? await Task.sleep(for: .seconds(5))
                    continue
                }
                giveUp((error as? FanLinkError)?.message ?? "Fan control stopped working.")
                return
            }
        }
    }

    /// Installs the helper first if it's needed and you have just asked for fan control.
    private func connect() async throws {
        let mayAsk = mayAskForPassword
        mayAskForPassword = false
        defer { isHelperInstalled = FanHelperLink.isInstalled }

        do {
            try await link.connect()
        } catch FanLinkError.needsHelper where mayAsk {
            try await link.install()
            do {
                try await link.connect()
            } catch {
                throw FanLinkError.installFailed(
                    "The helper didn't answer. Allow it in System Settings > General > Login Items.")
            }
        }
    }

    private func remember(_ mode: Mode) {
        let defaults = UserDefaults.standard
        defaults.set(mode.rawValue, forKey: Key.mode)
        if mode == .manual {
            defaults.set(manualSpeeds, forKey: Key.manualSpeeds)
        }
    }

    private func command() async -> String {
        guard mode != .auto, !isAsleep else { return "auto" }
        let reading = await sensors.read()
        // The choice may have changed while the sensors were being read.
        guard mode != .auto, !isAsleep else { return "auto" }
        guard let reading, !reading.fans.isEmpty, reading.fans.allSatisfy({ $0.maximum > 0 }) else {
            giveUp("The fans can't be read, so macOS has them.")
            return "auto"
        }
        fans = reading.fans

        let speeds: [Double]
        if mode == .manual {
            if manualSpeeds.count != fans.count {
                manualSpeeds = fans.map { min(($0.speed / 50).rounded() * 50, $0.maximum) }
            }
            speeds = manualSpeeds
        } else {
            guard let temperature = sensor.temperature(in: reading) else {
                giveUp("The \(sensor.title) sensor can't be read, so macOS has the fans.")
                return "auto"
            }
            let held = max(temperature, min(heldTemperature ?? temperature, temperature + Self.fallMargin))
            heldTemperature = held
            curveTemperature = temperature
            let fraction = curve.speed(at: held)
            speeds = fans.map { Self.speed(fraction, of: $0) }
        }
        return "apply " + speeds.map { String(Int($0.rounded())) }.joined(separator: " ")
    }

    private func giveUp(_ reason: String) {
        mode = .auto
        status = .idle
        message = reason
    }

    /// App Nap could slow Cutout down enough for the helper to think it had stopped.
    private func stayAwake(_ wanted: Bool) {
        if wanted, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Controlling the fans")
        } else if !wanted, let current = activity {
            ProcessInfo.processInfo.endActivity(current)
            activity = nil
        }
    }
}
