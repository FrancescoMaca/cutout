//
//  Devices.swift
//  Cutout
//
//  The Mac's audio devices as Core Audio describes them: which exist, what they can do, which is
//  the default, and making and removing aggregate and multi-output devices.
//

import CoreAudio
import Foundation

nonisolated struct AudioDeviceInfo: Identifiable, Equatable {
    enum Transport: String {
        case builtIn = "Built-in", usb = "USB", bluetooth = "Bluetooth", hdmi = "HDMI", displayPort = "DisplayPort"
        case airPlay = "AirPlay", thunderbolt = "Thunderbolt", firewire = "FireWire", pci = "PCI"
        case virtual = "Virtual", aggregate = "Aggregate", other = "Other"
    }

    let id: AudioDeviceID
    let uid: String
    var name: String
    var manufacturer: String
    var inputChannels: Int
    var outputChannels: Int
    var sampleRate: Double
    var transport: Transport
    var hasHardwareVolume: Bool
    var bufferFrames: Int
    var latencyFrames: Int
    var isPrivate: Bool
    /// Made by Cutout for its own use: a tap's device. Never listed for the person to pick.
    var isCutoutInternal: Bool

    var isOutput: Bool { outputChannels > 0 }
    var isInput: Bool { inputChannels > 0 }
    /// HDMI and DisplayPort outputs have no volume control of their own.
    var needsSoftwareVolume: Bool { isOutput && !hasHardwareVolume }
}

nonisolated enum AudioDevices {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    // MARK: Reading properties

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> String? {
        var a = address(selector, scope: scope)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &a, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    static func number<T: Numeric>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                   element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> T? {
        var a = address(selector, scope: scope, element: element)
        var value: T = 0
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &a, 0, nil, &size, &value) == noErr ? value : nil
    }

    @discardableResult
    static func set<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ value: T,
                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                       element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> Bool {
        var a = address(selector, scope: scope, element: element)
        var copy = value
        return AudioObjectSetPropertyData(object, &a, 0, nil, UInt32(MemoryLayout<T>.size), &copy) == noErr
    }

    static func channels(_ device: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, raw) == noErr else { return 0 }
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    /// How many streams (buffers) the device has in one direction.
    static func streamCount(_ device: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var a = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &a, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, raw) == noErr else { return 0 }
        return Int(raw.assumingMemoryBound(to: AudioBufferList.self).pointee.mNumberBuffers)
    }

    // MARK: Listing

    static func allIDs() -> [AudioDeviceID] {
        var a = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    static func info(_ id: AudioDeviceID) -> AudioDeviceInfo? {
        guard let uid = string(id, kAudioDevicePropertyDeviceUID) else { return nil }
        let name = string(id, kAudioObjectPropertyName) ?? uid
        let transportType: UInt32 = number(id, kAudioDevicePropertyTransportType) ?? 0
        let transport: AudioDeviceInfo.Transport
        switch transportType {
        case kAudioDeviceTransportTypeBuiltIn: transport = .builtIn
        case kAudioDeviceTransportTypeUSB: transport = .usb
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: transport = .bluetooth
        case kAudioDeviceTransportTypeHDMI: transport = .hdmi
        case kAudioDeviceTransportTypeDisplayPort: transport = .displayPort
        case kAudioDeviceTransportTypeAirPlay: transport = .airPlay
        case kAudioDeviceTransportTypeThunderbolt: transport = .thunderbolt
        case kAudioDeviceTransportTypeFireWire: transport = .firewire
        case kAudioDeviceTransportTypePCI: transport = .pci
        case kAudioDeviceTransportTypeVirtual: transport = .virtual
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate: transport = .aggregate
        default: transport = .other
        }
        let output = channels(id, scope: kAudioObjectPropertyScopeOutput)
        let input = channels(id, scope: kAudioObjectPropertyScopeInput)
        let rate: Double = number(id, kAudioDevicePropertyNominalSampleRate) ?? 48000
        let buffer: UInt32 = number(id, kAudioDevicePropertyBufferFrameSize) ?? 0
        let latency: UInt32 = number(id, kAudioDevicePropertyLatency, scope: kAudioObjectPropertyScopeOutput) ?? 0
        return AudioDeviceInfo(
            id: id, uid: uid, name: name,
            manufacturer: string(id, kAudioObjectPropertyManufacturer) ?? "",
            inputChannels: input, outputChannels: output, sampleRate: rate, transport: transport,
            hasHardwareVolume: hasVolume(id), bufferFrames: Int(buffer), latencyFrames: Int(latency),
            isPrivate: false, isCutoutInternal: name.hasPrefix("Cutout ") || uid.hasPrefix("com.swondi.cutout.")
        )
    }

    static func all() -> [AudioDeviceInfo] { allIDs().compactMap(info) }

    static func device(uid: String) -> AudioDeviceID? {
        var a = address(kAudioHardwarePropertyTranslateUIDToDevice)
        var name = uid as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &name) {
            AudioObjectGetPropertyData(system, &a, UInt32(MemoryLayout<CFString>.size), $0, &size, &device)
        }
        return status == noErr && device != AudioDeviceID(kAudioObjectUnknown) ? device : nil
    }

    static func uid(of device: AudioDeviceID) -> String? { string(device, kAudioDevicePropertyDeviceUID) }

    // MARK: Defaults

    static func defaultDevice(output: Bool) -> AudioDeviceID? {
        let selector = output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
        let device: AudioDeviceID? = number(system, selector)
        return device == AudioDeviceID(kAudioObjectUnknown) ? nil : device
    }

    static func defaultUID(output: Bool) -> String? { defaultDevice(output: output).flatMap(uid(of:)) }

    @discardableResult
    static func setDefault(uid: String, output: Bool) -> Bool {
        guard let device = device(uid: uid) else { return false }
        return set(system, output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice, device)
    }

    // MARK: Hardware volume

    private static func volumeElements(_ device: AudioDeviceID, scope: AudioObjectPropertyScope) -> [AudioObjectPropertyElement] {
        var a = address(kAudioDevicePropertyVolumeScalar, scope: scope)
        if AudioObjectHasProperty(device, &a) { return [kAudioObjectPropertyElementMain] }
        var found: [AudioObjectPropertyElement] = []
        for element in 1...2 {
            var b = address(kAudioDevicePropertyVolumeScalar, scope: scope, element: AudioObjectPropertyElement(element))
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(device, &b), AudioObjectIsPropertySettable(device, &b, &settable) == noErr, settable.boolValue {
                found.append(AudioObjectPropertyElement(element))
            }
        }
        return found
    }

    static func hasVolume(_ device: AudioDeviceID, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> Bool {
        !volumeElements(device, scope: scope).isEmpty
    }

    static func hardwareVolume(_ device: AudioDeviceID, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> Float? {
        let elements = volumeElements(device, scope: scope)
        guard !elements.isEmpty else { return nil }
        let values = elements.compactMap { element -> Float? in number(device, kAudioDevicePropertyVolumeScalar, scope: scope, element: element) }
        return values.isEmpty ? nil : values.reduce(0, +) / Float(values.count)
    }

    @discardableResult
    static func setHardwareVolume(_ device: AudioDeviceID, _ volume: Float, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput) -> Bool {
        let elements = volumeElements(device, scope: scope)
        guard !elements.isEmpty else { return false }
        return elements.map { set(device, kAudioDevicePropertyVolumeScalar, min(max(volume, 0), 1), scope: scope, element: $0) }.allSatisfy { $0 }
    }

    // MARK: Data source (speakers or headphones on the built-in output)

    /// The built-in output's current source, as a four-character code ("ispk" speakers, "hdpn" headphones).
    static func dataSource(_ device: AudioDeviceID, output: Bool) -> UInt32? {
        number(device, kAudioDevicePropertyDataSource, scope: output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput)
    }

    static let speakerSource: UInt32 = 0x6973706B // 'ispk'

    // MARK: Aggregate devices

    /// A device made of other devices. `stacked` makes it a multi-output device: everything played
    /// to it goes to all of them. Otherwise it merges their channels.
    static func createAggregate(name: String, uid: String, members: [String], main: String?, stacked: Bool,
                                driftCompensation: Bool = true, isPrivate: Bool = false) -> AudioDeviceID? {
        guard !members.isEmpty else { return nil }
        let main = main ?? members[0]
        var list: [[String: Any]] = []
        for member in members {
            list.append([kAudioSubDeviceUIDKey: member,
                         kAudioSubDeviceDriftCompensationKey: driftCompensation && member != main ? 1 : 0])
        }
        let description: [String: Any] = [
            kAudioAggregateDeviceNameKey: name,
            kAudioAggregateDeviceUIDKey: uid,
            kAudioAggregateDeviceMainSubDeviceKey: main,
            kAudioAggregateDeviceSubDeviceListKey: list,
            kAudioAggregateDeviceIsPrivateKey: isPrivate ? 1 : 0,
            kAudioAggregateDeviceIsStackedKey: stacked ? 1 : 0
        ]
        var device = AudioDeviceID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(description as CFDictionary, &device) == noErr else { return nil }
        return device
    }

    @discardableResult
    static func destroyAggregate(_ device: AudioDeviceID) -> Bool { AudioHardwareDestroyAggregateDevice(device) == noErr }

    /// The uids of the devices inside an aggregate.
    static func members(of device: AudioDeviceID) -> [String] {
        var a = address(kAudioAggregateDevicePropertyFullSubDeviceList)
        var size = UInt32(MemoryLayout<Unmanaged<CFArray>?>.size)
        var value: Unmanaged<CFArray>?
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr,
              let array = value?.takeRetainedValue() as? [String] else { return [] }
        return array
    }

    @discardableResult
    static func setSampleRate(_ device: AudioDeviceID, _ rate: Double) -> Bool {
        set(device, kAudioDevicePropertyNominalSampleRate, rate)
    }

    static func supportedSampleRates(_ device: AudioDeviceID) -> [Double] {
        var a = address(kAudioDevicePropertyAvailableNominalSampleRates)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &a, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(device, &a, 0, nil, &size, &ranges) == noErr else { return [] }
        let common: [Double] = [8000, 11025, 16000, 22050, 32000, 44100, 48000, 88200, 96000, 176400, 192000]
        return common.filter { rate in ranges.contains { rate >= $0.mMinimum && rate <= $0.mMaximum } }
    }

    // MARK: Watching

    /// Calls `change` on the main queue whenever devices come or go or a default changes.
    static func observe(_ change: @escaping @Sendable () -> Void) -> AudioObjectPropertyListenerBlock {
        let block: AudioObjectPropertyListenerBlock = { _, _ in change() }
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice] {
            var a = address(selector)
            AudioObjectAddPropertyListenerBlock(system, &a, .main, block)
        }
        return block
    }

    static func stopObserving(_ block: @escaping AudioObjectPropertyListenerBlock) {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice] {
            var a = address(selector)
            AudioObjectRemovePropertyListenerBlock(system, &a, .main, block)
        }
    }
}
