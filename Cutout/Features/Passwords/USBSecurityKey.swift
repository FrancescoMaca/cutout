import Foundation
import IOKit
import IOKit.hid

/// Lets the interface cancel a request that's waiting for a touch.
nonisolated final class SecurityKeyCancel: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        cancelled = true
    }
}

/// A FIDO2 security key plugged in over USB. Only the FIDO interface is opened, never the
/// key's keyboard interface. One instance is used from one thread, from `connect` to `close`.
nonisolated final class USBSecurityKey: CTAPTransport {
    private static let usagePage = 0xF1D0
    private static let usage = 0x01
    /// `kIOReturnNotPermitted`, which Swift doesn't import.
    private static let notPermitted = IOReturn(bitPattern: 0xE000_02E2)

    private let manager: IOHIDManager
    private let device: IOHIDDevice
    private let inputSize: Int
    private let outputSize: Int
    private let inputBuffer: UnsafeMutablePointer<UInt8>
    private let cancel: SecurityKeyCancel
    private let onTouchNeeded: @Sendable () -> Void
    private var channel = CTAPHID.broadcastChannel
    private var inbox: [[UInt8]] = []
    private var isOpen = false

    private static func connectedDevices() -> (IOHIDManager, [IOHIDDevice]) {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [String: Any] = [
            kIOHIDDeviceUsagePageKey as String: usagePage,
            kIOHIDDeviceUsageKey as String: usage
        ]
        IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
        let found = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> ?? []
        return (manager, Array(found))
    }

    /// How many security keys are plugged in. Doesn't open or talk to any of them.
    static func connectedCount() -> Int {
        connectedDevices().1.count
    }

    /// The product names of the plugged-in security keys, as USB reports them.
    /// Doesn't open or talk to any of them.
    static func connectedNames() -> [String] {
        let (manager, devices) = connectedDevices()
        return withExtendedLifetime(manager) {
            devices.map { IOHIDDeviceGetProperty($0, kIOHIDProductKey as CFString) as? String ?? "" }.sorted()
        }
    }

    static func connect(cancel: SecurityKeyCancel,
                        onTouchNeeded: @escaping @Sendable () -> Void) throws -> USBSecurityKey {
        let (manager, devices) = connectedDevices()
        guard let device = devices.first else { throw SecurityKeyError.noKey }
        guard devices.count == 1 else { throw SecurityKeyError.severalKeys }
        let key = USBSecurityKey(manager: manager, device: device, cancel: cancel, onTouchNeeded: onTouchNeeded)
        do {
            try key.openChannel()
        } catch {
            key.close()
            throw error
        }
        return key
    }

    private init(manager: IOHIDManager, device: IOHIDDevice, cancel: SecurityKeyCancel,
                 onTouchNeeded: @escaping @Sendable () -> Void) {
        self.manager = manager
        self.device = device
        self.cancel = cancel
        self.onTouchNeeded = onTouchNeeded
        let input = IOHIDDeviceGetProperty(device, kIOHIDMaxInputReportSizeKey as CFString) as? Int
        let output = IOHIDDeviceGetProperty(device, kIOHIDMaxOutputReportSizeKey as CFString) as? Int
        inputSize = max(input ?? 64, 64)
        outputSize = max(output ?? 64, 64)
        inputBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: inputSize)
        inputBuffer.initialize(repeating: 0, count: inputSize)
    }

    deinit {
        inputBuffer.deallocate()
    }

    private func openChannel() throws {
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard result == kIOReturnSuccess else {
            if result == Self.notPermitted {
                throw SecurityKeyError.cannotOpen("Allow Cutout under System Settings › Privacy & Security › Input Monitoring, then reopen it.")
            }
            throw SecurityKeyError.cannotOpen("Unplug it, plug it back in, and try again.")
        }
        isOpen = true

        let received: IOHIDReportCallback = { context, result, _, _, _, report, length in
            guard let context, result == kIOReturnSuccess, length > 0 else { return }
            let key = Unmanaged<USBSecurityKey>.fromOpaque(context).takeUnretainedValue()
            key.inbox.append(Array(UnsafeBufferPointer(start: report, count: length)))
        }
        IOHIDDeviceRegisterInputReportCallback(device, inputBuffer, inputSize, received,
                                               Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)

        // Ask the key for a channel of our own, so other apps' traffic can't mix with ours.
        let nonce = [UInt8](CTAPClient.randomBytes(8))
        let reply = try exchange(command: CTAPHID.initCommand, payload: nonce, timeout: 3) { payload in
            payload.count >= 17 && Array(payload[0..<8]) == nonce
        }
        channel = CTAPHID.channel(from: Array(reply[8..<12]))
        guard reply[16] & CTAPHID.capabilityCBOR != 0 else {
            throw SecurityKeyError.unsupported("It doesn't speak FIDO2.")
        }
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetCurrent(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        inbox.removeAll()
    }

    func send(_ request: [UInt8]) throws -> [UInt8] {
        guard !cancel.isCancelled else { throw SecurityKeyError.cancelled }
        // Keys give up on a touch after about 30 seconds. This is only a backstop.
        let reply = try exchange(command: CTAPHID.cborCommand, payload: request, timeout: 60) { _ in true }
        guard !cancel.isCancelled else { throw SecurityKeyError.cancelled }
        return reply
    }

    private func write(_ packet: [UInt8]) throws {
        let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, 0, packet, packet.count)
        guard result == kIOReturnSuccess else { throw SecurityKeyError.disconnected }
    }

    private func exchange(command: UInt8, payload: [UInt8], timeout: TimeInterval,
                          accept: ([UInt8]) -> Bool) throws -> [UInt8] {
        inbox.removeAll()
        guard let packets = CTAPHID.packets(channel: channel, command: command, payload: payload,
                                            reportSize: outputSize) else { throw SecurityKeyError.badReply }
        for packet in packets { try write(packet) }

        var assembler = CTAPHID.Assembler(channel: channel)
        let deadline = Date().addingTimeInterval(timeout)
        var lastHeard = Date()
        var sentCancel = false
        var toldTouch = false

        while Date() < deadline {
            while !inbox.isEmpty {
                let report = inbox.removeFirst()
                let message: CTAPHID.Message?
                do {
                    message = try assembler.add(report)
                } catch {
                    throw SecurityKeyError.badReply
                }
                if report.count >= 4, CTAPHID.channel(from: report) == channel { lastHeard = Date() }
                guard let message else { continue }

                switch message.command {
                case CTAPHID.keepAliveCommand:
                    if message.payload.first == CTAPHID.statusTouchNeeded, !toldTouch {
                        toldTouch = true
                        onTouchNeeded()
                    }
                case CTAPHID.errorCommand:
                    // Another program opening a channel answers on the shared one. Skip that.
                    if channel == CTAPHID.broadcastChannel { continue }
                    throw SecurityKeyError.cannotOpen("It's busy or refused the request. Close other apps using it and try again.")
                case command:
                    if accept(message.payload) { return message.payload }
                default:
                    continue
                }
            }

            if cancel.isCancelled, !sentCancel, command == CTAPHID.cborCommand {
                sentCancel = true
                if let stop = CTAPHID.packets(channel: channel, command: CTAPHID.cancelCommand,
                                              payload: [], reportSize: outputSize)?.first {
                    try write(stop)
                }
            }
            if Date().timeIntervalSince(lastHeard) > 5 { break }
            _ = CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.05, true)
        }

        if cancel.isCancelled { throw SecurityKeyError.cancelled }
        if Self.connectedCount() == 0 { throw SecurityKeyError.disconnected }
        throw SecurityKeyError.timedOut
    }
}

/// Runs a conversation with the security key off the main thread, one at a time.
nonisolated enum SecurityKeySession {
    private static let queue = DispatchQueue(label: "com.swondi.cutout.security-key", qos: .userInitiated)

    static func run<Value: Sendable>(cancel: SecurityKeyCancel,
                                     onTouchNeeded: @escaping @Sendable () -> Void = {},
                                     _ body: @escaping @Sendable (CTAPClient) throws -> Value) async throws -> Value {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    let key = try USBSecurityKey.connect(cancel: cancel, onTouchNeeded: onTouchNeeded)
                    defer { key.close() }
                    continuation.resume(returning: try body(CTAPClient(transport: key)))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
