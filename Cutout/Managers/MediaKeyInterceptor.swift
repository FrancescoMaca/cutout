//
//  MediaKeyInterceptor.swift
//  Cutout
//
//  Takes the volume, mute and brightness keys before macOS does, changes the level itself, and
//  never passes the key on. With no key pressed as far as macOS can tell, it has no pop-up to show,
//  and the island's own indicator is the only one.
//
//  A key press has to feel instant, and macOS switches a keyboard tap off if it is slow. So the
//  tap has a thread of its own at the highest priority, does almost nothing in the callback
//  (read the key, decide, hand it on) and changes the level on a second high-priority queue.
//  Nothing in here waits for the main thread.
//

import AppKit
import AudioToolbox
import CoreAudio
import CoreGraphics
import os

nonisolated final class MediaKeyInterceptor: @unchecked Sendable {
    private enum Action {
        case volumeUp, volumeDown, mute, brightnessUp, brightnessDown

        var isBrightness: Bool { self == .brightnessUp || self == .brightnessDown }
    }

    private struct Switches {
        var volume = false
        var brightness = false
    }

    private let switches = OSAllocatedUnfairLock(initialState: Switches())
    private let worker = DispatchQueue(label: "com.swondi.cutout.media-keys.work", qos: .userInteractive)
    private let volume = SystemVolume()
    private var thread: Thread?
    private var tap: CFMachPort?
    private var runLoop: CFRunLoop?
    private var isRetrying = false

    /// Said on the main thread when a key was handled, so that the island can show it.
    var onHandled: (@Sendable (_ isBrightness: Bool) -> Void)?

    // MARK: - Switching it on and off (main thread)

    /// Takes over the keys that are asked for, and lets go of the others. With none asked for,
    /// the tap is taken down altogether.
    func configure(volume: Bool, brightness: Bool) {
        switches.withLock { $0 = Switches(volume: volume, brightness: brightness) }
        if volume || brightness {
            if thread == nil { start() }
        } else {
            stop()
        }
    }

    private func start() {
        guard AXIsProcessTrusted() else {
            retryLater()
            return
        }

        let ready = DispatchSemaphore(value: 0)
        let created = OSAllocatedUnfairLock(initialState: false)
        let thread = Thread { [self] in
            let mask = CGEventMask(1 << 14) // NX_SYSDEFINED, which is what the media keys are
            guard let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: mask, callback: mediaKeyCallback,
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else {
                ready.signal()
                return
            }
            tap = port
            let loop = CFRunLoopGetCurrent()
            runLoop = loop
            if let source = CFMachPortCreateRunLoopSource(nil, port, 0) {
                CFRunLoopAddSource(loop, source, .commonModes)
            }
            CGEvent.tapEnable(tap: port, enable: true)
            created.withLock { $0 = true }
            ready.signal()

            CFRunLoopRun()

            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        thread.name = "Cutout media keys"
        thread.qualityOfService = .userInteractive
        thread.start()
        _ = ready.wait(timeout: .now() + 1)

        if created.withLock({ $0 }) {
            self.thread = thread
        } else {
            thread.cancel()
            retryLater()
        }
    }

    private func stop() {
        if let runLoop { CFRunLoopStop(runLoop) }
        thread = nil
        runLoop = nil
        tap = nil
    }

    /// Accessibility may be granted a moment from now, so it is tried again until it works or
    /// the keys are no longer wanted.
    private func retryLater() {
        guard !isRetrying else { return }
        isRetrying = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self else { return }
            self.isRetrying = false
            let wanted = self.switches.withLock { $0.volume || $0.brightness }
            if wanted, self.thread == nil { self.start() }
        }
    }

    deinit { stop() }

    // MARK: - On the tap's thread

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let passed = Unmanaged.passUnretained(event)

        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return passed
        }
        guard type.rawValue == 14, let key = NSEvent(cgEvent: event), key.subtype.rawValue == 8 else { return passed }

        let data = UInt32(truncatingIfNeeded: key.data1)
        let code = Int((data & 0xFFFF0000) >> 16)
        let state = Int((data & 0x0000FF00) >> 8)

        let action: Action
        switch code {
        case 0: action = .volumeUp
        case 1: action = .volumeDown
        case 7: action = .mute
        case 2: action = .brightnessUp
        case 3: action = .brightnessDown
        default: return passed
        }

        let wanted = switches.withLock { action.isBrightness ? $0.brightness : $0.volume }
        guard wanted else { return passed }

        // Option alone opens Sound or Display settings, and Command and Control are for other
        // things. Those are left to macOS.
        let modifiers = event.flags
        let fine = modifiers.contains(.maskAlternate) && modifiers.contains(.maskShift)
        if modifiers.contains(.maskAlternate) && !fine { return passed }
        if modifiers.contains(.maskCommand) || modifiers.contains(.maskControl) { return passed }

        // A key it can't act on, such as volume on an output that has none, is left to macOS.
        guard action.isBrightness ? SystemBrightness.isAvailable : volume.canControl() else { return passed }

        // Key up is swallowed too, so macOS never sees half of a key press. State 0xA is a press,
        // and a held key sends one after another.
        if state == 0xA {
            worker.async { [self] in
                perform(action, fine: fine)
                onHandled?(action.isBrightness)
            }
        }
        return nil
    }

    // MARK: - On the work queue

    private func perform(_ action: Action, fine: Bool) {
        // macOS moves in sixteenths, or in sixty-fourths with Option and Shift held.
        let step = fine ? 1.0 / 64 : 1.0 / 16
        func moved(_ current: Double, up: Bool) -> Double {
            let next = ((current / step).rounded() + (up ? 1 : -1)) * step
            return min(max(next, 0), 1)
        }

        switch action {
        case .volumeUp, .volumeDown:
            guard let current = volume.level() else { return }
            if volume.isMuted() == true { volume.setMuted(false) }
            volume.setLevel(moved(current, up: action == .volumeUp))
        case .mute:
            volume.setMuted(!(volume.isMuted() ?? false))
        case .brightnessUp, .brightnessDown:
            guard let current = SystemBrightness.level() else { return }
            SystemBrightness.setLevel(moved(current, up: action == .brightnessUp))
        }
    }
}

nonisolated private func mediaKeyCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent,
                                          _ info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let info else { return Unmanaged.passUnretained(event) }
    return Unmanaged<MediaKeyInterceptor>.fromOpaque(info).takeUnretainedValue().handle(type, event)
}

// MARK: - The levels

/// The volume of the default output, without anything cached that another thread could be writing.
nonisolated private final class SystemVolume: @unchecked Sendable {
    private static let virtualMain = AudioObjectPropertySelector(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
    private static let main = AudioObjectPropertyElement(kAudioObjectPropertyElementMain)

    /// What the last look found, for a moment, so that holding a key doesn't ask every time.
    private struct Capability { var device = AudioDeviceID(0); var canControl = false; var time = Date.distantPast }
    private let capability = OSAllocatedUnfairLock(initialState: Capability())

    private func device() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: Self.main)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              id != AudioDeviceID(kAudioObjectUnknown) else { return nil }
        return id
    }

    private func address(_ selector: AudioObjectPropertySelector, _ element: AudioObjectPropertyElement,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private func isSettable(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector,
                            _ element: AudioObjectPropertyElement) -> Bool {
        var address = address(selector, element)
        guard AudioObjectHasProperty(id, &address) else { return false }
        var settable: DarwinBoolean = false
        return AudioObjectIsPropertySettable(id, &address, &settable) == noErr && settable.boolValue
    }

    /// The ways to move the volume, best first. The virtual one is what the system's slider moves.
    private var volumeElements: [(AudioObjectPropertySelector, AudioObjectPropertyElement)] {
        [(Self.virtualMain, Self.main), (kAudioDevicePropertyVolumeScalar, Self.main),
         (kAudioDevicePropertyVolumeScalar, 1), (kAudioDevicePropertyVolumeScalar, 2)]
    }

    func canControl() -> Bool {
        guard let id = device() else { return false }
        let known = capability.withLock { $0.device == id && Date().timeIntervalSince($0.time) < 2 ? $0.canControl : nil }
        if let known { return known }
        let result = volumeElements.contains { isSettable(id, $0.0, $0.1) }
        capability.withLock { $0 = Capability(device: id, canControl: result, time: Date()) }
        return result
    }

    private func float(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector,
                       _ element: AudioObjectPropertyElement) -> Float32? {
        var address = address(selector, element)
        guard AudioObjectHasProperty(id, &address) else { return nil }
        var value = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    func level() -> Double? {
        guard let id = device() else { return nil }
        if let value = float(id, Self.virtualMain, Self.main) ?? float(id, kAudioDevicePropertyVolumeScalar, Self.main) {
            return Double(value)
        }
        let channels = [AudioObjectPropertyElement(1), 2].compactMap { float(id, kAudioDevicePropertyVolumeScalar, $0) }
        guard !channels.isEmpty else { return nil }
        return Double(channels.reduce(0, +) / Float32(channels.count))
    }

    func setLevel(_ level: Double) {
        guard let id = device() else { return }
        var value = Float32(min(max(level, 0), 1))
        for (selector, element) in volumeElements where isSettable(id, selector, element) {
            var address = address(selector, element)
            let status = AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
            // The virtual and the main volume move everything. A single channel needs its partner.
            if status == noErr, element == Self.main { return }
        }
    }

    func isMuted() -> Bool? {
        guard let id = device() else { return nil }
        var address = address(kAudioDevicePropertyMute, Self.main)
        guard AudioObjectHasProperty(id, &address) else { return nil }
        var value = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value != 0 : nil
    }

    func setMuted(_ muted: Bool) {
        guard let id = device() else { return }
        var value: UInt32 = muted ? 1 : 0
        for element in [Self.main, 1, 2] where isSettable(id, kAudioDevicePropertyMute, element) {
            var address = address(kAudioDevicePropertyMute, element)
            AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
            if element == Self.main { return }
        }
    }
}

/// The built-in display's brightness, through the private service the system uses for it.
nonisolated private enum SystemBrightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let functions: (get: Get, set: Set)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let get = dlsym(handle, "DisplayServicesGetBrightness"),
              let set = dlsym(handle, "DisplayServicesSetBrightness") else { return nil }
        return (unsafeBitCast(get, to: Get.self), unsafeBitCast(set, to: Set.self))
    }()

    private static var builtIn: CGDirectDisplayID? {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        guard CGGetActiveDisplayList(8, &ids, &count) == .success else { return nil }
        return ids.prefix(Int(count)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    /// An external display isn't moved this way, so its keys stay with macOS.
    static var isAvailable: Bool { functions != nil && builtIn != nil }

    static func level() -> Double? {
        guard let functions, let id = builtIn else { return nil }
        var value: Float = 0
        return functions.get(id, &value) == 0 ? Double(value) : nil
    }

    static func setLevel(_ level: Double) {
        guard let functions, let id = builtIn else { return }
        _ = functions.set(id, Float(min(max(level, 0), 1)))
    }
}
