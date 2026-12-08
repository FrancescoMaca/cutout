import AppKit
import AVFoundation
import Combine
import SwiftUI

/// AVCaptureSession blocks while starting, so it lives off the main actor on its own serial queue.
nonisolated final class CaptureSessionBox: @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.swondi.cutout.camera")

    func start() {
        queue.async { [self] in
            if session.inputs.isEmpty {
                guard let device = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device),
                      session.canAddInput(input) else { return }
                session.addInput(input)
            }
            if !session.isRunning { session.startRunning() }
            // Behave like a mirror.
            for connection in session.connections where connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = true
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            // Release the device so a different camera can be picked up next time.
            session.inputs.forEach { session.removeInput($0) }
        }
    }
}

/// A live preview only. Nothing is recorded or saved.
@MainActor
final class CameraManager: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var isDenied = false

    private let box = CaptureSessionBox()
    private var wantsCamera = false

    var session: AVCaptureSession { box.session }

    func start() {
        wantsCamera = true
        Task { [weak self] in
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard let self else { return }
            self.isDenied = !allowed
            // The view may have gone away while the permission prompt was up.
            guard allowed, self.wantsCamera else { return }
            self.box.start()
            self.isActive = true
        }
    }

    func stop() {
        wantsCamera = false
        isActive = false
        box.stop()
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        view.layer = preview
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
