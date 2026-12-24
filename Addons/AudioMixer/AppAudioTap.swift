//
//  AppAudioTap.swift
//  Cutout
//
//  Takes one app's sound away from where it was going and plays it again, at another level and,
//  if asked, on another output. It uses a Core Audio process tap that mutes the app only while
//  Cutout is reading it, so the app is heard as normal if Cutout stops or quits. The sound is
//  passed straight through. Nothing is recorded.
//

import CoreAudio
import Foundation
import os

nonisolated final class AppAudioTap: @unchecked Sendable {
    /// Starts every temporary device Cutout makes, so that the list of outputs can leave them out.
    static let deviceNamePrefix = "Cutout "

    /// The level to play at, from 0 to 1. Written on the main thread and read by the audio thread.
    private let targetGain = OSAllocatedUnfairLock<Float>(initialState: 1)
    /// Where the last buffer's level ended, so a change is eased in rather than jumping.
    private var gain: Float = -1
    private let audioQueue = DispatchQueue(label: "com.swondi.cutout.app-audio", qos: .userInteractive)

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    func setVolume(_ volume: Double) {
        // Squared, because hearing isn't linear: halfway on the slider should sound about half as loud.
        let clamped = Float(min(max(volume, 0), 1))
        targetGain.withLock { $0 = clamped * clamped }
    }

    /// Call start and stop from the same serial queue. False leaves the app playing as before.
    func start(processes: [AudioObjectID], outputUID: String, name: String) -> Bool {
        stop()

        let description = CATapDescription(stereoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.name = Self.deviceNamePrefix + name
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped

        guard AudioHardwareCreateProcessTap(description, &tapID) == noErr else {
            stop()
            return false
        }

        let settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: Self.deviceNamePrefix + name,
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true
            ] as [String: Any]]
        ]

        guard AudioHardwareCreateAggregateDevice(settings as CFDictionary, &deviceID) == noErr else {
            stop()
            return false
        }

        gain = -1
        let status = AudioDeviceCreateIOProcIDWithBlock(&procID, deviceID, audioQueue) { [weak self] _, input, _, output, _ in
            self?.play(input, into: output)
        }

        guard status == noErr, let procID else {
            stop()
            return false
        }

        leaveMicrophonesOff(procID)

        guard AudioDeviceStart(deviceID, procID) == noErr else {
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

    /// An output such as a USB headset also has a microphone, which would otherwise be opened with
    /// it. The tap's stream comes after the device's own, so only the last input stays on.
    private func leaveMicrophonesOff(_ procID: AudioDeviceIOProcID) {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyIOProcStreamUsage,
            mScope: kAudioObjectPropertyScopeInput, mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr, size > 0 else { return }

        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioHardwareIOProcStreamUsage>.alignment)
        defer { raw.deallocate() }
        raw.storeBytes(of: unsafeBitCast(procID, to: UnsafeMutableRawPointer.self), as: UnsafeMutableRawPointer.self)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, raw) == noErr else { return }

        let usage = raw.assumingMemoryBound(to: AudioHardwareIOProcStreamUsage.self)
        let count = Int(usage.pointee.mNumberStreams)
        guard count > 1 else { return }
        let offset = MemoryLayout<AudioHardwareIOProcStreamUsage>.offset(of: \.mStreamIsOn)!
        let streams = (raw + offset).assumingMemoryBound(to: UInt32.self)
        for index in 0..<count {
            streams[index] = index == count - 1 ? 1 : 0
        }
        AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, raw)
    }

    /// Runs on the audio thread: copies the tapped stereo sound to the output's first two channels.
    private func play(_ input: UnsafePointer<AudioBufferList>, into output: UnsafeMutablePointer<AudioBufferList>) {
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        for buffer in outputs {
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }

        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        guard let tapped = inputs.last, let data = tapped.mData else { return }
        let inputChannels = max(Int(tapped.mNumberChannels), 1)
        let inputFrames = Int(tapped.mDataByteSize) / MemoryLayout<Float>.size / inputChannels
        guard inputFrames > 0 else { return }
        let samples = data.assumingMemoryBound(to: Float.self)

        let end = targetGain.withLock { $0 }
        let start = gain < 0 ? end : gain
        gain = end
        let step = (end - start) / Float(inputFrames)

        let totalChannels = outputs.reduce(0) { $0 + Int($1.mNumberChannels) }
        var channel = 0
        for buffer in outputs {
            let channels = Int(buffer.mNumberChannels)
            defer { channel += channels }
            guard channels > 0, let target = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let frames = min(inputFrames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / channels)

            for offset in 0..<channels where channel + offset < 2 {
                let side = channel + offset
                for frame in 0..<frames {
                    let level = start + step * Float(frame + 1)
                    let sample: Float
                    if totalChannels == 1, inputChannels > 1 {
                        // A single speaker gets both sides.
                        sample = (samples[frame * inputChannels] + samples[frame * inputChannels + 1]) / 2
                    } else {
                        sample = samples[frame * inputChannels + min(side, inputChannels - 1)]
                    }
                    target[frame * channels + offset] = sample * level
                }
            }
        }
    }
}
