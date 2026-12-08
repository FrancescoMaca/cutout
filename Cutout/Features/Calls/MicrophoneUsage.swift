import CoreAudio
import Darwin
import Foundation

/// Asks Core Audio which processes have the microphone open. No sound is read, so no permission is needed.
nonisolated enum MicrophoneUsage {
    nonisolated struct Process: Sendable {
        let bundleID: String
        /// The app the process lives inside. Helper processes often have IDs of their own.
        let hostBundleID: String?
    }

    static func activeProcesses() -> [Process] {
        let ownID = getpid()

        return processObjects().compactMap { object in
            guard read(object, kAudioProcessPropertyIsRunningInput, UInt32(0)) == 1,
                  let pid = read(object, kAudioProcessPropertyPID, pid_t(0)),
                  pid != ownID else { return nil }
            return Process(bundleID: bundleID(of: object) ?? "", hostBundleID: hostBundleID(of: pid))
        }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func processObjects() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var property = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &property, 0, nil, &size) == noErr, size > 0 else { return [] }

        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &property, 0, nil, &size, &objects) == noErr else { return [] }
        return Array(objects.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    private static func read<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                                 _ initial: T) -> T? {
        var property = address(selector)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &property, 0, nil, &size, $0)
        }
        return status == noErr ? value : nil
    }

    private static func bundleID(of object: AudioObjectID) -> String? {
        var property = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    /// The bundle ID of the outermost .app folder in the process's path.
    private static func hostBundleID(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }

        let path = buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        guard let end = path.range(of: ".app/") else { return nil }
        let appPath = String(path[..<end.lowerBound]) + ".app"
        return Bundle(path: appPath)?.bundleIdentifier
    }
}
