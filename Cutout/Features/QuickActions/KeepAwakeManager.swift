import Foundation
import Combine
import IOKit
import IOKit.pwr_mgt

/// Stops the display and system from idle sleeping, like `caffeinate -d`.
@MainActor
final class KeepAwakeManager: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var endDate: Date?
    @Published private(set) var errorMessage: String?

    private var assertionID = IOPMAssertionID(0)
    private var expiryTask: Task<Void, Never>?

    /// Pass nil to stay awake until switched off.
    func activate(minutes: Int? = nil) {
        deactivate()

        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Cutout Keep Awake" as CFString,
            &assertionID
        )
        guard result == kIOReturnSuccess else {
            errorMessage = "macOS refused the request."
            return
        }

        errorMessage = nil
        isActive = true

        guard let minutes else { return }
        let end = Date().addingTimeInterval(Double(minutes) * 60)
        endDate = end
        expiryTask = Task { [weak self] in
            // Compare against the clock so time spent asleep (lid closed) still counts.
            while !Task.isCancelled && Date() < end {
                try? await Task.sleep(for: .seconds(5))
            }
            guard !Task.isCancelled else { return }
            self?.deactivate()
        }
    }

    func deactivate() {
        expiryTask?.cancel()
        expiryTask = nil
        endDate = nil
        guard isActive else { return }
        IOPMAssertionRelease(assertionID)
        assertionID = IOPMAssertionID(0)
        isActive = false
    }
}
