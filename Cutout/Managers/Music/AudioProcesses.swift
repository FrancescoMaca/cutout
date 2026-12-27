//
//  AudioProcesses.swift
//  Cutout
//
//  The programs Core Audio knows about. An app's sound often comes from a helper of its own, as
//  with Chrome and Safari, so each is traced back to the app it belongs to.
//

import AppKit
import CoreAudio
import Darwin

nonisolated enum AudioProcesses {
    private typealias ResponsibleFor = @convention(c) (pid_t) -> pid_t

    /// Private, and the way macOS itself says which app a helper is working for.
    private static let responsibleFor: ResponsibleFor? = dlsym(
        UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid"
    ).map { unsafeBitCast($0, to: ResponsibleFor.self) }

    static func all() -> [AudioObjectID] {
        var address = address(kAudioHardwarePropertyProcessObjectList)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    /// True if this process is the app or is working for it.
    static func belongs(_ process: AudioObjectID, to bundle: String) -> Bool {
        let own = bundleID(of: process)
        if own == bundle || own?.hasPrefix(bundle + ".") == true { return true }
        guard let pid = pid(of: process), pid != getpid(), let responsibleFor else { return false }
        let owner = responsibleFor(pid)
        return owner > 0 && NSRunningApplication(processIdentifier: owner)?.bundleIdentifier == bundle
    }

    /// The app a process is working for, if it has one: the bundle id to give its volume to.
    static func owner(of process: AudioObjectID) -> String? {
        guard let pid = pid(of: process) else { return bundleID(of: process) }
        if pid == getpid() { return nil }
        if let responsibleFor {
            let owner = responsibleFor(pid)
            if owner > 0, let id = NSRunningApplication(processIdentifier: owner)?.bundleIdentifier { return id }
        }
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? bundleID(of: process)
    }

    /// True if this process has an input or an output open, even if it is quiet.
    static func isActive(_ process: AudioObjectID) -> Bool {
        uint32(process, kAudioProcessPropertyIsRunning) == 1
    }

    static func isPlaying(_ process: AudioObjectID) -> Bool {
        uint32(process, kAudioProcessPropertyIsRunningOutput) == 1
    }

    /// Cutout's own, so the visualizer doesn't hear what Cutout plays again. Nil before Core Audio
    /// has heard of it.
    static func current() -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = getpid()
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address,
            UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object
        )
        return status == noErr && object != AudioObjectID(kAudioObjectUnknown) ? object : nil
    }

    private static func pid(of process: AudioObjectID) -> pid_t? {
        var address = address(kAudioProcessPropertyPID)
        var value = pid_t(0)
        var size = UInt32(MemoryLayout<pid_t>.size)
        return AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    private static func bundleID(of process: AudioObjectID) -> String? {
        var address = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &value) == noErr else { return nil }
        let string = value?.takeRetainedValue() as String?
        return string?.isEmpty == false ? string : nil
    }

    private static func uint32(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }
}
