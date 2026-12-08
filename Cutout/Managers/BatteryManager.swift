//
//  BatteryManager.swift
//  Cutout
//
//  Adapted from Notchly (MIT License). See NOTICE.md.
//

import Foundation
import IOKit
import IOKit.ps
import Combine

final class BatteryManager: ObservableObject {
    @Published var batteryLevel: Int = 0
    @Published var isCharging: Bool = false
    @Published var isBatteryAvailable: Bool = true
    @Published var powerSource: String = "Unknown"

    private var timer: Timer?
    private var powerSourceChanges: CFRunLoopSource?
    /// True while a reading from the Testing page is standing in for the real one.
    private(set) var isShowingTest = false

    init() {
        updateBatteryInfo()
        startMonitoring()
    }

    deinit {
        timer?.invalidate()
        if let powerSourceChanges { CFRunLoopSourceInvalidate(powerSourceChanges) }
    }

    /// Plugging in is announced at once. Checking now and then alone would be late, and would miss
    /// a cable taken out and put back between two checks.
    private func listenForPowerChanges() {
        guard powerSourceChanges == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<BatteryManager>.fromOpaque(context).takeUnretainedValue().updateBatteryInfo()
        }, context)?.takeRetainedValue() else { return }
        powerSourceChanges = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    func startMonitoring() {
        listenForPowerChanges()
        timer?.invalidate()

        let timer = Timer(timeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.updateBatteryInfo()
        }

        timer.tolerance = 1.0
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func showTest(level: Int, isCharging: Bool) {
        isShowingTest = true
        batteryLevel = level
        self.isCharging = isCharging
        isBatteryAvailable = true
    }

    func endTest() {
        isShowingTest = false
        updateBatteryInfo()
    }

    func updateBatteryInfo() {
        guard !isShowingTest else { return }
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              let source = sources.first,
              let description = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any] else {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isShowingTest else { return }
                if self.isBatteryAvailable {
                    self.isBatteryAvailable = false
                }
                if self.powerSource != "Unknown" {
                    self.powerSource = "Unknown"
                }
            }
            return
        }

        let current = description[kIOPSCurrentCapacityKey as String] as? Int ?? 0
        let max = description[kIOPSMaxCapacityKey as String] as? Int ?? 100
        let charging = description[kIOPSIsChargingKey as String] as? Bool ?? false
        let powerSourceState = description[kIOPSPowerSourceStateKey as String] as? String ?? ""
        let percent = max > 0 ? Int((Double(current) / Double(max)) * 100.0) : 0

        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isShowingTest else { return }
            let nextIsCharging = charging || powerSourceState == kIOPSACPowerValue

            if self.batteryLevel != percent {
                self.batteryLevel = percent
            }
            if self.isCharging != nextIsCharging {
                self.isCharging = nextIsCharging
            }
            if !self.isBatteryAvailable {
                self.isBatteryAvailable = true
            }
            if self.powerSource != powerSourceState {
                self.powerSource = powerSourceState
            }
        }
    }
}
