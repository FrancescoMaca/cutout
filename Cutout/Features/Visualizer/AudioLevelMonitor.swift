import Combine
import CoreAudio
import Foundation

/// Publishes live bar levels while music plays. Shared by every set of bars in the island.
@MainActor
final class AudioLevelMonitor: ObservableObject {
    static let shared = AudioLevelMonitor()

    /// Deliberately not @Published. Levels change about 30 times a second, and anything observing
    /// this object would redraw that often, which costs far more than the bars themselves.
    let levels = CurrentValueSubject<[CGFloat], Never>(AudioLevelMonitor.silence)
    private static let silence = [CGFloat](repeating: 0, count: SpectrumAnalyzer.bandCount)
    /// False when live levels are off or the tap could not start. The bars then use the stock animation.
    @Published private(set) var isLive = false
    /// True when the last try at starting the tap failed. Settings says so.
    @Published private(set) var failedToStart = false

    private let controlQueue = DispatchQueue(label: "com.swondi.cutout.audio-tap-control")
    private var tap: SystemAudioTap?
    private var wantsAudio = false
    private var stopTask: Task<Void, Never>?
    private var outputListener: AudioObjectPropertyListenerBlock?
    private var recorderObservers: [NSObjectProtocol] = []

    private func watchRecorders() {
        guard recorderObservers.isEmpty else { return }
        recorderObservers = RecorderGuard.observe { [weak self] in
            guard let self else { return }
            self.setActive(self.wantsAudio)
        }
    }

    func setActive(_ active: Bool) {
        stopTask?.cancel()
        wantsAudio = active
        watchRecorders()

        if active && RecorderGuard.isActive {
            // A recorder is open, so the Mac's sound is left alone and the bars use the stock animation.
            stopTap()
        } else if active {
            if tap == nil { startTap() }
        } else if tap != nil {
            // Short gaps between songs should not tear the tap down.
            stopTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                self?.stopTap()
            }
        }
    }

    /// Stops right away, for when the setting is switched off or the app quits.
    func shutDown() {
        stopTask?.cancel()
        wantsAudio = false
        failedToStart = false
        stopTap()
    }

    private func startTap() {
        let newTap = SystemAudioTap { [weak self] values in
            Task { @MainActor [weak self] in
                self?.apply(values)
            }
        }
        tap = newTap
        observeOutputDevice()

        // Starting can block while macOS asks for permission, so it happens off the main thread.
        controlQueue.async { [weak self] in
            let started = newTap.start()
            Task { @MainActor [weak self] in
                guard let self, self.tap === newTap else { return }
                self.isLive = started
                self.failedToStart = !started
            }
        }
    }

    private func stopTap() {
        guard let oldTap = tap else { return }
        tap = nil
        isLive = false
        levels.send(Self.silence)
        controlQueue.async { oldTap.stop() }
    }

    private func apply(_ values: [Float]) {
        guard tap != nil else { return }
        let next = values.map { CGFloat($0) }
        if next != levels.value { levels.send(next) }
    }

    /// The tap is rebuilt when sound moves to another output, such as headphones.
    private func observeOutputDevice() {
        guard outputListener == nil else { return }

        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.wantsAudio, self.tap != nil else { return }
                self.stopTap()
                self.startTap()
            }
        }
        outputListener = listener

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
    }
}
