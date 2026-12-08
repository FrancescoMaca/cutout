//
//  SettingsPermissionRow.swift
//  Cutout
//

import SwiftUI
import AppKit
import Combine
import ApplicationServices
import Contacts

/// Where a permission stands. Only say "granted" when macOS can actually be asked.
enum PermissionStatus: Equatable {
    case granted
    case notGranted
    case unavailable
    case requiresRestart

    var title: String {
        switch self {
        case .granted: return "Granted"
        case .notGranted: return "Not Granted"
        case .unavailable: return "Unavailable"
        case .requiresRestart: return "Requires Restart"
        }
    }

    var symbolName: String {
        switch self {
        case .granted: return "checkmark.circle.fill"
        case .notGranted: return "exclamationmark.triangle.fill"
        case .unavailable: return "minus.circle.fill"
        case .requiresRestart: return "arrow.clockwise.circle.fill"
        }
    }

    var color: Color {
        switch self {
        case .granted: return .green
        case .notGranted, .requiresRestart: return .orange
        case .unavailable: return .secondary
        }
    }
}

/// The System Settings pages Cutout sends people to.
enum PrivacyPane: String {
    case accessibility = "Privacy_Accessibility"
    case contacts = "Privacy_Contacts"
    case automation = "Privacy_Automation"
    case calendars = "Privacy_Calendars"
    case audioRecording = "Privacy_ScreenCapture"

    func open() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// A permission that something on the page needs: where it stands, why it matters,
/// and a way to fix it. There is only a button when there's something to do.
struct SettingsPermissionRow: View {
    let name: String
    let status: PermissionStatus
    var message: String? = nil
    var actionTitle = "Open System Settings"
    var action: (() -> Void)? = nil

    var body: some View {
        SettingsRowContainer {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: status.symbolName)
                    .font(.system(size: 13))
                    .foregroundStyle(status.color)
                    .frame(width: 20)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(name): \(status.title)")
                        .font(SettingsMetrics.labelFont)
                    if let message {
                        Text(message)
                            .font(SettingsMetrics.detailFont)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 12)

                if status != .granted, let action {
                    Button(actionTitle, action: action)
                        .controlSize(.small)
                        .fixedSize()
                }
            }
        }
    }
}

/// A short warning or error inside a group.
struct SettingsNoticeRow: View {
    let message: String
    var isError = false

    var body: some View {
        SettingsRowContainer {
            Label {
                Text(message)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: isError ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(isError ? .red : .orange)
            }
            .font(SettingsMetrics.detailFont)
        }
    }
}

/// The permissions that can be read at any time. macOS doesn't say when they change,
/// so a page looks again while it's showing.
@MainActor
final class PermissionWatcher: ObservableObject {
    @Published private(set) var hasAccessibility = AXIsProcessTrusted()
    @Published private(set) var contacts = CallerNames.access

    func refresh() {
        let accessibility = AXIsProcessTrusted()
        if accessibility != hasAccessibility { hasAccessibility = accessibility }
        let access = CallerNames.access
        if access != contacts { contacts = access }
    }
}

extension View {
    /// Runs `check` when the view appears, every couple of seconds after, and when you come
    /// back from System Settings.
    func checkingPermissions(_ check: @escaping @MainActor () -> Void) -> some View {
        self
            .task {
                while !Task.isCancelled {
                    check()
                    try? await Task.sleep(for: .seconds(2))
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                check()
            }
    }
}
