//
//  BrightnessManager.swift
//  Cutout
//
//  Adapted from Notchly (MIT License). See NOTICE.md.
//
import AppKit
import Foundation
import Combine
import CoreGraphics
import Darwin
import IOKit
import IOKit.graphics

@_silgen_name("CGDisplayIOServicePort")
private func CGDisplayIOServicePort(_ display: CGDirectDisplayID) -> io_service_t

private typealias DisplayServicesGetBrightnessFunction =
    @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32

// MARK: - Brightness Manager

@MainActor
final class BrightnessManager: ObservableObject {
    @Published private(set) var brightnessEventID = 0
    @Published private(set) var brightnessLevel: Double = 0

    private var manualInputObserver: NSObjectProtocol?
    private var refreshTask: Task<Void, Never>?
    private var lastPublishedLevel: Double?
    private var handledBrightnessInputGeneration = 0
    private var cachedDisplayIDs: [CGDirectDisplayID] = []
    private var displayListRefreshTime: TimeInterval = 0
    private let displayServicesGetBrightness = BrightnessManager.loadDisplayServicesGetBrightness()

    func start() {
        guard manualInputObserver == nil else { return }

        ManualSystemControlMonitor.shared.start()

        let initialLevel = readBrightness() ?? 0
        if brightnessLevel != initialLevel {
            brightnessLevel = initialLevel
        }
        lastPublishedLevel = initialLevel

        manualInputObserver = NotificationCenter.default.addObserver(
            forName: .cutoutManualBrightnessInput,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleManualBrightnessRefresh()
            }
        }
    }

    func stop() {
        if let manualInputObserver {
            NotificationCenter.default.removeObserver(manualInputObserver)
            self.manualInputObserver = nil
        }
        refreshTask?.cancel()
        refreshTask = nil
    }

    private func scheduleManualBrightnessRefresh() {
        guard refreshTask == nil else { return }

        refreshTask = Task { @MainActor [weak self] in
            // The display service applies a media-key change just after the NSEvent.
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled, let self else { return }
            if let nextLevel = self.readBrightness() {
                self.handleBrightnessLevel(nextLevel)
            }

            // One cheap follow-up catches slower external displays without polling forever.
            try? await Task.sleep(for: .milliseconds(110))
            guard !Task.isCancelled else { return }
            if let nextLevel = self.readBrightness() {
                self.handleBrightnessLevel(nextLevel)
            }
            self.refreshTask = nil
        }
    }

    private func handleBrightnessLevel(_ nextLevel: Double) {
        guard let lastPublishedLevel else {
            brightnessLevel = nextLevel
            self.lastPublishedLevel = nextLevel
            return
        }

        let delta = abs(nextLevel - lastPublishedLevel)
        guard delta >= 0.005 else { return }

        brightnessLevel = nextLevel
        self.lastPublishedLevel = nextLevel

        guard delta >= 0.01,
              let inputGeneration = ManualSystemControlMonitor.shared.recentBrightnessInput(
                after: handledBrightnessInputGeneration
              ) else { return }

        handledBrightnessInputGeneration = inputGeneration
        brightnessEventID += 1
    }

    private func readBrightness() -> Double? {
        for displayID in activeDisplayIDs() {
            if let brightness = readBrightness(for: displayID) {
                return brightness
            }
        }

        return nil
    }

    private func activeDisplayIDs() -> [CGDirectDisplayID] {
        let now = Date.timeIntervalSinceReferenceDate
        if !cachedDisplayIDs.isEmpty,
           now - displayListRefreshTime < 5 {
            return cachedDisplayIDs
        }

        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success,
              displayCount > 0 else {
            cachedDisplayIDs = [CGMainDisplayID()]
            displayListRefreshTime = now
            return cachedDisplayIDs
        }

        var displayIDs = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displayIDs, &displayCount) == .success else {
            cachedDisplayIDs = [CGMainDisplayID()]
            displayListRefreshTime = now
            return cachedDisplayIDs
        }

        let validDisplayIDs = displayIDs
            .prefix(Int(displayCount))
            .filter { $0 != 0 }

        cachedDisplayIDs = Array(validDisplayIDs)
        displayListRefreshTime = now
        return cachedDisplayIDs
    }

    private func readBrightness(for displayID: CGDirectDisplayID) -> Double? {
        if let brightness = readDisplayServicesBrightness(for: displayID) {
            return brightness
        }

        return readIOKitBrightness(for: displayID)
    }

    private func readDisplayServicesBrightness(for displayID: CGDirectDisplayID) -> Double? {
        guard let displayServicesGetBrightness else { return nil }

        var value: Float = 0
        let result = displayServicesGetBrightness(displayID, &value)
        guard result == 0 else { return nil }

        return clampedBrightness(value)
    }

    private func readIOKitBrightness(for displayID: CGDirectDisplayID) -> Double? {
        let service = CGDisplayIOServicePort(displayID)
        guard service != 0 else { return nil }

        var value: Float = 0
        let result = IODisplayGetFloatParameter(
            service,
            0,
            kIODisplayBrightnessKey as CFString,
            &value
        )

        guard result == kIOReturnSuccess else { return nil }
        return clampedBrightness(value)
    }

    private func clampedBrightness(_ value: Float) -> Double {
        min(max(Double(value), 0), 1)
    }

    private static func loadDisplayServicesGetBrightness() -> DisplayServicesGetBrightnessFunction? {
        guard let handle = dlopen(
            "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
            RTLD_LAZY
        ) else {
            return nil
        }

        guard let symbol = dlsym(handle, "DisplayServicesGetBrightness") else {
            return nil
        }

        return unsafeBitCast(symbol, to: DisplayServicesGetBrightnessFunction.self)
    }
}

