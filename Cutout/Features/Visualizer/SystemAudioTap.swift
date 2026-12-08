import CoreAudio
import Foundation

/// Listens to what the Mac is playing through a Core Audio process tap.
/// Samples are analyzed in memory and thrown away. Nothing is recorded.
nonisolated final class SystemAudioTap: @unchecked Sendable {
    static let deviceName = "Cutout visualizer"

    private let onLevels: @Sendable ([Float]) -> Void
    private let audioQueue = DispatchQueue(label: "com.swondi.cutout.audio-tap", qos: .userInteractive)
    private let analyzer = SpectrumAnalyzer()

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    init(onLevels: @escaping @Sendable ([Float]) -> Void) {
        self.onLevels = onLevels
    }

    /// Call start and stop from the same serial queue.
    func start() -> Bool {
        stop()

        // Cutout is left out, or an app it plays again would be heard twice here.
        let own = AudioProcesses.current().map { [$0] } ?? []
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: own)
        description.uuid = UUID()
        description.name = Self.deviceName
        description.muteBehavior = .unmuted

        guard AudioHardwareCreateProcessTap(description, &tapID) == noErr else {
            stop()
            return false
        }

        var settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: Self.deviceName,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ] as [String: Any]]
        ]

        // The output device is only added when it has no inputs, so a headset mic is never opened.
        if let output = Self.defaultOutputDevice(), !Self.hasInputStreams(output),
           let uid = Self.uid(of: output) {
            settings[kAudioAggregateDeviceMainSubDeviceKey] = uid
            settings[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: uid]]
        }

        guard AudioHardwareCreateAggregateDevice(settings as CFDictionary, &deviceID) == noErr else {
            stop()
            return false
        }

        analyzer.sampleRate = Self.sampleRate(of: tapID) ?? 48_000

        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, audioQueue) { [weak self] _, input, _, _, _ in
            self?.receive(input)
        }

        guard status == noErr, let procID, AudioDeviceStart(deviceID, procID) == noErr else {
            stop()
            return false
        }

        return true
    }

    func stop() {
        if deviceID != AudioObjectID(kAudioObjectUnknown) {
            if let procID {
                AudioDeviceStop(deviceID, procID)
                AudioDeviceDestroyIOProcID(deviceID, procID)
            }
            AudioHardwareDestroyAggregateDevice(deviceID)
            deviceID = AudioObjectID(kAudioObjectUnknown)
        }
        procID = nil

        if tapID != AudioObjectID(kAudioObjectUnknown) {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    private func receive(_ input: UnsafePointer<AudioBufferList>) {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        // Tap streams come after any device streams.
        guard let buffer = buffers.last, let data = buffer.mData else { return }

        let channels = max(Int(buffer.mNumberChannels), 1)
        let total = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
        let frames = total / channels
        guard frames > 0 else { return }

        let samples = data.assumingMemoryBound(to: Float.self)
        var mono = [Float](repeating: 0, count: frames)
        for frame in 0..<frames {
            var sum: Float = 0
            for channel in 0..<channels {
                sum += samples[frame * channels + channel]
            }
            mono[frame] = sum / Float(channels)
        }

        if let levels = analyzer.process(mono) {
            onLevels(levels)
        }
    }

    // MARK: - Core Audio properties

    private static func address(_ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultOutputDevice() -> AudioObjectID? {
        var property = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size, &device)
        return status == noErr && device != AudioObjectID(kAudioObjectUnknown) ? device : nil
    }

    private static func hasInputStreams(_ device: AudioObjectID) -> Bool {
        var property = address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &property, 0, nil, &size) == noErr && size > 0
    }

    private static func uid(of device: AudioObjectID) -> String? {
        var property = address(kAudioDevicePropertyDeviceUID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func sampleRate(of tap: AudioObjectID) -> Double? {
        var property = address(kAudioTapPropertyFormat)
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioObjectGetPropertyData(tap, &property, 0, nil, &size, &format) == noErr,
              format.mSampleRate > 0 else { return nil }
        return format.mSampleRate
    }
}
