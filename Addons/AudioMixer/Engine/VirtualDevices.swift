//
//  VirtualDevices.swift
//  Cutout
//
//  Virtual speakers and microphones the person makes. Each is a loopback device from Cutout's own
//  audio driver: sound sent to it comes back out of its input, so an app can be pointed at a
//  "Virtual Speaker 1" and Cutout takes that sound from there, or an app can record from a
//  "Virtual Microphone 1" that Cutout feeds.
//
//  The driver has to sit in the system's audio plug-in folder, which needs the administrator's
//  password, so it is only put there when the person asks for it, and it can be taken away again
//  from the same place. Until then no virtual device exists and nothing here touches the system.
//

import CoreAudio
import Foundation

struct VirtualSpec: Codable, Identifiable, Equatable {
    var id: String          // also its uid
    var name: String
    var microphone: Bool    // how it is presented; both ends of the loopback always work
}

enum DriverStatus: Equatable {
    case notInstalled
    /// The file is there but the audio system hasn't loaded it yet.
    case notLoaded
    case ready
    case missingFromAddon
}

enum VirtualDriver {
    nonisolated static let bundleID = "com.swondi.cutout.audiodriver"
    nonisolated static let installPath = "/Library/Audio/Plug-Ins/HAL/CutoutAudio.driver"
    nonisolated static let configSelector: AudioObjectPropertySelector = 0x63747863 // 'ctxc'

    nonisolated static var installed: Bool { FileManager.default.fileExists(atPath: installPath) }

    nonisolated static var bundledPath: String? {
        let path = Bundle(for: AudioEngine.self).resourcePath.map { $0 + "/CutoutAudio.driver" }
        return path.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
    }

    /// The audio system's object for the driver, once it has loaded it.
    nonisolated static func pluginObject() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyPlugInForBundleID,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var bundle = bundleID as CFString
        var object = AudioObjectID(kAudioObjectUnknown)
        var translation = withUnsafeMutablePointer(to: &bundle) { bundlePointer in
            withUnsafeMutablePointer(to: &object) { objectPointer in
                AudioValueTranslation(mInputData: UnsafeMutableRawPointer(bundlePointer), mInputDataSize: UInt32(MemoryLayout<CFString>.size),
                                      mOutputData: UnsafeMutableRawPointer(objectPointer), mOutputDataSize: UInt32(MemoryLayout<AudioObjectID>.size))
            }
        }
        var size = UInt32(MemoryLayout<AudioValueTranslation>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &translation)
        return status == noErr && object != AudioObjectID(kAudioObjectUnknown) ? object : nil
    }

    /// The uids of the devices the driver currently offers, or nil when it can't be asked.
    nonisolated static func currentUIDs(_ plugin: AudioObjectID) -> Set<String>? {
        var address = AudioObjectPropertyAddress(mSelector: configSelector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var list: Unmanaged<CFArray>?
        var size = UInt32(MemoryLayout<Unmanaged<CFArray>?>.size)
        guard AudioObjectGetPropertyData(plugin, &address, 0, nil, &size, &list) == noErr, let array = list?.takeRetainedValue() as? [[String: String]] else { return nil }
        return Set(array.compactMap { $0["uid"] })
    }

    nonisolated static func push(_ specs: [VirtualSpec], to plugin: AudioObjectID) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: configSelector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var list: CFArray = specs.map { ["uid": $0.id, "name": $0.name] } as CFArray
        let status = withUnsafeMutablePointer(to: &list) {
            AudioObjectSetPropertyData(plugin, &address, 0, nil, UInt32(MemoryLayout<CFArray>.size), $0)
        }
        return status == noErr
    }

    /// Runs shell commands as the administrator; the system asks for the password itself.
    nonisolated static func runAsAdministrator(_ script: String) -> String? {
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "do shell script \"\(escaped)\" with administrator privileges with prompt \"Cutout needs your permission to add or remove its audio driver for virtual devices.\""]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = Pipe()
        do { try process.run() } catch { return "The installer couldn't start." }
        process.waitUntilExit()
        if process.terminationStatus == 0 { return nil }
        let text = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        return text.contains("-128") || text.localizedCaseInsensitiveContains("canceled") ? "Cancelled." : (text.isEmpty ? "The installer failed." : text)
    }

    nonisolated static func quoted(_ path: String) -> String { "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}

extension AudioEngine {
    private static var virtualKey: String { "audioVirtualDevices" }

    func loadVirtualDevices() {
        if let data = UserDefaults.standard.data(forKey: Self.virtualKey), let list = try? JSONDecoder().decode([VirtualSpec].self, from: data) {
            virtualDevices = list
        }
        refreshDriverStatus()
    }

    private func saveVirtualDevices() {
        UserDefaults.standard.set(try? JSONEncoder().encode(virtualDevices), forKey: Self.virtualKey)
    }

    func refreshDriverStatus() {
        let new: DriverStatus
        if VirtualDriver.pluginObject() != nil { new = .ready }
        else if VirtualDriver.installed { new = .notLoaded }
        else if VirtualDriver.bundledPath == nil { new = .missingFromAddon }
        else { new = .notInstalled }
        if new != driverStatus { driverStatus = new }
    }

    /// Keeps the driver's devices the same as the list here: after a restart, a new install or a
    /// driver restart. Called whenever the device list changes.
    func syncVirtualDevices() {
        refreshDriverStatus()
        guard driverStatus == .ready, let plugin = VirtualDriver.pluginObject() else { return }
        let wanted = Set(virtualDevices.map(\.id))
        guard VirtualDriver.currentUIDs(plugin) != wanted, Date().timeIntervalSince(lastVirtualPush) > 1 else { return }
        lastVirtualPush = Date()
        if !VirtualDriver.push(virtualDevices, to: plugin) {
            problems["note.virtual"] = "The driver didn't accept the list of virtual devices."
        }
    }

    // MARK: Making and removing

    @discardableResult
    func createVirtualDevice(name: String, microphone: Bool) -> Bool {
        guard driverStatus == .ready else {
            problems["note.virtual"] = "Install the driver first."
            return false
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? (microphone ? "Virtual Microphone" : "Virtual Speaker") : trimmed
        // A name Cutout hides, or one already taken, would make the device impossible to find.
        let taken = Set(devices.map(\.name) + virtualDevices.map(\.name))
        var final = base.hasPrefix("Cutout ") ? String(base.dropFirst(7)) : base
        if trimmed.isEmpty || taken.contains(final) {
            var n = 1
            while taken.contains("\(trimmed.isEmpty ? base : final) \(n)") { n += 1 }
            final = "\(trimmed.isEmpty ? base : final) \(n)"
        }
        virtualDevices.append(VirtualSpec(id: "audiomixer.virtual." + UUID().uuidString, name: final, microphone: microphone))
        saveVirtualDevices()
        lastVirtualPush = .distantPast
        problems["note.virtual"] = nil
        syncVirtualDevices()
        return true
    }

    func renameVirtualDevice(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = virtualDevices.firstIndex(where: { $0.id == id }), virtualDevices[index].name != trimmed else { return }
        virtualDevices[index].name = trimmed
        saveVirtualDevices()
        lastVirtualPush = .distantPast
        syncVirtualDevices()
    }

    /// Removes the device and every cable that went to or from it, so none is left pointing at nothing.
    func removeVirtualDevice(_ id: String) {
        guard virtualDevices.contains(where: { $0.id == id }) else { return }
        edit { config in
            config.connections.removeAll { $0.from == "in:" + id || $0.to == "dev:" + id }
        }
        virtualDevices.removeAll { $0.id == id }
        saveVirtualDevices()
        lastVirtualPush = .distantPast
        syncVirtualDevices()
    }

    // MARK: Driver

    func installDriver() {
        guard !driverBusy, let source = VirtualDriver.bundledPath else { return }
        driverBusy = true
        problems["note.virtual"] = nil
        let script = [
            "rm -rf \(VirtualDriver.quoted(VirtualDriver.installPath))",
            "mkdir -p /Library/Audio/Plug-Ins/HAL",
            "cp -R \(VirtualDriver.quoted(source)) \(VirtualDriver.quoted(VirtualDriver.installPath))",
            "chown -R root:wheel \(VirtualDriver.quoted(VirtualDriver.installPath))",
            "chmod -R go-w \(VirtualDriver.quoted(VirtualDriver.installPath))",
            "killall coreaudiod || true",
        ].joined(separator: " && ")
        finishDriverJob(script, failure: "The driver couldn't be installed")
    }

    func removeDriver() {
        guard !driverBusy else { return }
        driverBusy = true
        problems["note.virtual"] = nil
        // The devices go with it; the list here is kept so they come back if it is installed again.
        let script = "rm -rf \(VirtualDriver.quoted(VirtualDriver.installPath)) && (killall coreaudiod || true)"
        finishDriverJob(script, failure: "The driver couldn't be removed")
    }

    private func finishDriverJob(_ script: String, failure: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let error = VirtualDriver.runAsAdministrator(script)
            // The audio system takes a moment to start again.
            Thread.sleep(forTimeInterval: 2)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.driverBusy = false
                    if let error, error != "Cancelled." { self.problems["note.virtual"] = "\(failure). \(error)" }
                    self.lastVirtualPush = .distantPast
                    self.devicesChanged()
                    self.scheduleDriverRecheck(tries: 6)
                }
            }
        }
    }

    /// After the audio system restarts, the driver shows up a little later.
    private func scheduleDriverRecheck(tries: Int) {
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            MainActor.assumeIsolated {
                self.lastVirtualPush = .distantPast
                self.syncVirtualDevices()
                if self.driverStatus == .notLoaded { self.scheduleDriverRecheck(tries: tries - 1) }
            }
        }
    }
}
