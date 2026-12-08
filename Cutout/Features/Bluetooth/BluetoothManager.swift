import Foundation
import Combine
import IOBluetooth
import IOKit

struct BluetoothDeviceInfo: Identifiable, Equatable {
    struct Level: Equatable {
        let label: String
        let percent: Int
    }

    let id: String
    let name: String
    let isConnected: Bool
    let symbolName: String
    let levels: [Level]

    var batteryText: String {
        levels.map { $0.label.isEmpty ? "\($0.percent)%" : "\($0.label) \($0.percent)%" }
            .joined(separator: "  ")
    }
}

/// Lists paired devices and announces new connections.
/// macOS has no public API for accessory battery levels, so those are best effort.
@MainActor
final class BluetoothManager: NSObject, ObservableObject {
    @Published private(set) var devices: [BluetoothDeviceInfo] = []

    let connected = PassthroughSubject<BluetoothDeviceInfo, Never>()

    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]
    private var startDate = Date()

    func start() {
        guard connectNotification == nil else { return }
        startDate = Date()
        // Registration immediately reports devices that are already connected.
        connectNotification = IOBluetoothDevice.register(
            forConnectNotifications: self, selector: #selector(deviceConnected(_:device:))
        )
        refresh()
    }

    func stop() {
        connectNotification?.unregister()
        connectNotification = nil
        disconnectNotifications.values.forEach { $0.unregister() }
        disconnectNotifications.removeAll()
        devices = []
    }

    func refresh() {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        let accessoryLevels = hidBatteryLevels()

        devices = paired
            .map { info(for: $0, accessoryLevels: accessoryLevels) }
            .sorted {
                if $0.isConnected != $1.isConnected { return $0.isConnected }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
    }

    @objc private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        let address = device.addressString ?? ""

        disconnectNotifications[address]?.unregister()
        disconnectNotifications[address] = device.register(
            forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:))
        )
        refresh()

        guard Date().timeIntervalSince(startDate) > 3 else { return }

        Task { [weak self] in
            // Battery levels arrive a moment after the connection does.
            try? await Task.sleep(for: .milliseconds(1400))
            guard let self, self.connectNotification != nil else { return }
            self.refresh()
            if let device = self.devices.first(where: { $0.id == address && $0.isConnected }) {
                self.connected.send(device)
            }
        }
    }

    @objc private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        notification.unregister()
        disconnectNotifications[device.addressString ?? ""] = nil

        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, self.connectNotification != nil else { return }
            self.refresh()
        }
    }

    private func info(for device: IOBluetoothDevice, accessoryLevels: [String: Int]) -> BluetoothDeviceInfo {
        let name = device.nameOrAddress ?? "Unknown device"
        let address = device.addressString ?? name
        let isConnected = device.isConnected()

        var levels: [BluetoothDeviceInfo.Level] = []
        if isConnected {
            // Private properties, read only when the running macOS version still exposes them.
            for (key, label) in [("batteryPercentLeft", "L"), ("batteryPercentRight", "R"),
                                 ("batteryPercentCase", "Case"), ("batteryPercentSingle", "")] {
                if let percent = privateLevel(key, of: device) {
                    levels.append(.init(label: label, percent: percent))
                }
            }
            if levels.isEmpty, let percent = privateLevel("batteryPercentCombined", of: device) {
                levels.append(.init(label: "", percent: percent))
            }
            if levels.isEmpty, let percent = accessoryLevels[normalized(address)] ?? accessoryLevels[name] {
                levels.append(.init(label: "", percent: percent))
            }
        }

        return BluetoothDeviceInfo(
            id: address, name: name, isConnected: isConnected,
            symbolName: symbol(for: device, name: name), levels: levels
        )
    }

    private func privateLevel(_ key: String, of device: IOBluetoothDevice) -> Int? {
        guard device.responds(to: NSSelectorFromString(key)),
              let value = ObjCRuntimeSafety.value(forKey: key, from: device) as? NSNumber,
              (1...100).contains(value.intValue) else { return nil }
        return value.intValue
    }

    private func normalized(_ address: String) -> String {
        address.lowercased().replacingOccurrences(of: ":", with: "-")
    }

    /// Battery levels for Apple keyboards, mice and trackpads from the IORegistry.
    private func hidBatteryLevels() -> [String: Int] {
        var iterator: io_iterator_t = 0
        guard let matching = IOServiceMatching("AppleDeviceManagementHIDEventService"),
              IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }

        var result: [String: Int] = [:]
        var service = IOIteratorNext(iterator)
        while service != 0 {
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            if let percent = property("BatteryPercent") as? Int {
                if let address = property("DeviceAddress") as? String { result[normalized(address)] = percent }
                if let product = property("Product") as? String { result[product] = percent }
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return result
    }

    private func symbol(for device: IOBluetoothDevice, name: String) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("keyboard") { return "keyboard" }
        if lower.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
        if lower.contains("mouse") { return "computermouse" }
        if lower.contains("controller") { return "gamecontroller" }

        switch Int(device.deviceClassMajor) {
        case 0x01: return "laptopcomputer"
        case 0x02: return "iphone"
        case 0x04: return "headphones"
        case 0x05: return "keyboard"
        default: return "dot.radiowaves.left.and.right"
        }
    }
}
