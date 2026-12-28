import AppKit
import Combine
import EventKit
import SwiftUI

struct UpcomingEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let isAllDay: Bool
    let color: Color
}

/// The next few events, read through EventKit. Access is only requested when the user asks for it.
@MainActor
final class CalendarManager: ObservableObject {
    enum Access {
        case notAsked, granted, denied
    }

    @Published private(set) var access = Access.notAsked
    @Published private(set) var events: [UpcomingEvent] = []

    private let store = EKEventStore()
    private var observer: NSObjectProtocol?

    init() {
        updateAccess()
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: store, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func updateAccess() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: access = .granted
        case .notDetermined: access = .notAsked
        default: access = .denied
        }
    }

    func requestAccess() {
        if access == .denied {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(url)
            }
            return
        }

        Task { [weak self] in
            guard let self else { return }
            _ = try? await self.store.requestFullAccessToEvents()
            self.refresh()
        }
    }

    /// Stands in made-up events, for the pictures in the README. Nothing is read from the calendar after this.
    private var isSampled = false
    func useSampleEvents() {
        isSampled = true
        access = .granted
        let day = Calendar.current.startOfDay(for: Date())
        events = [
            UpcomingEvent(id: "sample-1", title: "Design review", start: day.addingTimeInterval(14 * 3600), isAllDay: false, color: .blue),
            UpcomingEvent(id: "sample-2", title: "Dentist", start: day.addingTimeInterval(86400 + 9 * 3600), isAllDay: false, color: .orange)
        ]
    }

    func refresh() {
        guard !isSampled else { return }
        updateAccess()
        guard access == .granted else {
            events = []
            return
        }

        let now = Date()
        let until = now.addingTimeInterval(7 * 24 * 60 * 60)
        let predicate = store.predicateForEvents(withStart: now, end: until, calendars: nil)

        events = store.events(matching: predicate)
            .filter { $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .prefix(3)
            .map { event in
                UpcomingEvent(
                    id: "\(event.eventIdentifier ?? "event")-\(event.startDate.timeIntervalSince1970)",
                    title: event.title ?? "Untitled",
                    start: event.startDate,
                    isAllDay: event.isAllDay,
                    color: Color(nsColor: event.calendar.color)
                )
            }
    }

    func openCalendarApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}
