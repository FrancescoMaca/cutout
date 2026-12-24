//
//  AudioOutputMonitor.swift
//  Cutout
//
//  Knows where the Mac's sound is going, such as the speakers, AirPods or a Bluetooth speaker,
//  and switches it when asked. It reads names and device types only. No audio is touched here.
//

import CoreAudio
import Combine
import Foundation

struct AudioOutputDevice: Identifiable, Equatable {
    enum Kind {
        case builtIn, bluetooth, airPlay, display, usb, other
    }

    let id: AudioDeviceID
    /// Stays the same across restarts, unlike the ID, so choices are saved by it.
    let uid: String
    let name: String
    let kind: Kind

    /// A symbol that suits the device, going by its type and, for AirPods and the like, its name.
    /// Never the speaker with waves: that is the volume button's, right next to this one.
    var symbolName: String {
        let lowered = name.lowercased()
        if lowered.contains("airpods max") { return "airpodsmax" }
        if lowered.contains("airpods pro") { return "airpodspro" }
        if lowered.contains("airpods") { return "airpods" }
        if lowered.contains("homepod") { return "homepod.fill" }

        switch kind {
        case .builtIn:
            // The headphone jack counts as built in too.
            if lowered.contains("headphone") { return "headphones" }
            return lowered.contains("macbook") ? "laptopcomputer" : "hifispeaker.fill"
        case .bluetooth:
            let wornOnTheHead = ["beats", "headphone", "headset", "buds", "earbuds", "wh-", "wf-"]
            return wornOnTheHead.contains { lowered.contains($0) } ? "headphones" : "hifispeaker.fill"
        case .airPlay:
            return "airplayaudio"
        case .display:
            return "display"
        case .usb, .other:
            return "hifispeaker.fill"
        }
    }
}

@MainActor
final class AudioOutputMonitor: ObservableObject {
    @Published private(set) var devices: [AudioOutputDevice] = []
    @Published private(set) var currentID: AudioDeviceID?

    /// Called when the Mac starts using a different output.
    var onOutputChange: (() -> Void)?

    var current: AudioOutputDevice? { devices.first { $0.id == currentID } }

    private var isStarted = false
    private var listener: AudioObjectPropertyListenerBlock?

    /// The start of the name of every device Cutout makes, which are not the person's to choose.
    nonisolated static let cutoutDevicePrefix = "Cutout "

    nonisolated static func uid(of device: AudioDeviceID) -> String? {
        var address = AudioProcesses.address(kAudioDevicePropertyDeviceUID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static let system = AudioObjectID(kAudioObjectSystemObject)
    private static let mainElement = AudioObjectPropertyElement(kAudioObjectPropertyElementMain)

    func start() {
        guard !isStarted else { return }
        isStarted = true
        refresh()

        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        self.listener = listener

        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDevices] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: Self.mainElement
            )
            AudioObjectAddPropertyListenerBlock(Self.system, &address, DispatchQueue.main, listener)
        }
    }

    func select(_ device: AudioOutputDevice) {
        var id = device.id
        // Alerts follow the sound, the way the Sound menu in macOS does it.
        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice] {
            var address = AudioObjectPropertyAddress(
                mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: Self.mainElement
            )
            AudioObjectSetPropertyData(Self.system, &address, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &id)
        }
        refresh()
    }

    private func refresh() {
        let all = Self.outputDevices()
        let defaultID = Self.defaultOutputID()

        if all != devices { devices = all }
        if defaultID != currentID {
            currentID = defaultID
            onOutputChange?()
        }
    }

    // MARK: - CoreAudio

    private static func defaultOutputID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: mainElement
        )
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(system, &address, 0, nil, &size, &id)
        return status == noErr && id != AudioDeviceID(kAudioObjectUnknown) ? id : nil
    }

    private static func outputDevices() -> [AudioOutputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: mainElement
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }

        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap(device(for:))
    }

    private static func device(for id: AudioDeviceID) -> AudioOutputDevice? {
        guard hasOutput(id), uint32(id, kAudioDevicePropertyIsHidden) != 1,
              let name = string(id, kAudioObjectPropertyName), !name.isEmpty,
              // Apps that listen to the sound make temporary devices of their own. The visualizer's
              // is private, but Cutout still sees it, being the app that made it.
              name != SystemAudioTap.deviceName,
              !name.hasPrefix(Self.cutoutDevicePrefix),
              let uid = Self.uid(of: id),
              !name.hasPrefix("CADefaultDeviceAggregate") else { return nil }

        let transport = uint32(id, kAudioDevicePropertyTransportType) ?? 0
        let kind: AudioOutputDevice.Kind
        switch transport {
        case UInt32(kAudioDeviceTransportTypeBuiltIn): kind = .builtIn
        case UInt32(kAudioDeviceTransportTypeBluetooth), UInt32(kAudioDeviceTransportTypeBluetoothLE): kind = .bluetooth
        case UInt32(kAudioDeviceTransportTypeAirPlay): kind = .airPlay
        case UInt32(kAudioDeviceTransportTypeHDMI), UInt32(kAudioDeviceTransportTypeDisplayPort): kind = .display
        case UInt32(kAudioDeviceTransportTypeUSB): kind = .usb
        default: kind = .other
        }
        return AudioOutputDevice(id: id, uid: uid, name: name, kind: kind)
    }

    private static func hasOutput(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: AudioObjectPropertyScope(kAudioDevicePropertyScopeOutput), mElement: 0
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return false }

        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return false }

        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }

    private static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: mainElement
        )
        guard AudioObjectHasProperty(id, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func string(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: mainElement
        )
        guard AudioObjectHasProperty(id, &address) else { return nil }
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }
}
