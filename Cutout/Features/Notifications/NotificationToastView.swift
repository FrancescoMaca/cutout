import SwiftUI
import AppKit

/// A mirrored notification, drawn below the notch so the text is never hidden behind it.
struct NotificationToastView: View {
    let notification: IslandNotification
    /// Observed, because an iPhone app's icon can arrive after the popup does.
    @ObservedObject var mirror: NotificationMirror
    let size: CGSize

    private var heading: String {
        notification.title.isEmpty ? notification.appName : notification.title
    }

    /// The small line naming where it came from. iPhone ones always have it, with the device.
    private var source: String? {
        if notification.isFromPhone {
            return heading == notification.appName ? "iPhone" : "\(notification.appName) · iPhone"
        }
        return heading == notification.appName ? nil : notification.appName
    }

    private var message: String {
        [notification.subtitle, notification.body]
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            appIcon

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(heading)
                        .font(.system(size: 13, weight: .bold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let source {
                        HStack(spacing: 3) {
                            if notification.isFromPhone {
                                Image(systemName: "iphone")
                            }
                            Text(source)
                                .lineLimit(1)
                        }
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.4))
                    }
                }

                if !message.isEmpty {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
        .frame(width: size.width, height: max(0, size.height - (notification.actions.contains { !$0.isDismissal } ? 38 : 0)))
        .frame(width: size.width, height: max(0, size.height), alignment: .top)
        .foregroundStyle(.white)
        .allowsHitTesting(false)
        .task(id: notification.id) {
            if notification.isFromPhone { mirror.fetchPhoneAppIcon(for: notification) }
        }
    }

    /// An iPhone notification gets a phone on its icon, like macOS draws. When there is no icon
    /// for the app, the phone takes its place.
    @ViewBuilder
    private var appIcon: some View {
        if let icon = mirror.icon(for: notification.appName) {
            badged(
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 38, height: 38)
            )
        } else if let artwork = mirror.phoneAppIcon(for: notification) {
            // App Store artwork is a full square with no margin, so it is rounded and drawn a bit smaller.
            badged(
                Image(nsImage: artwork)
                    .resizable()
                    .frame(width: 34, height: 34)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .frame(width: 38, height: 38)
            )
        } else {
            Image(systemName: notification.isFromPhone ? "iphone" : "bell.fill")
                .font(.system(size: notification.isFromPhone ? 21 : 17, weight: .semibold))
                .frame(width: 38, height: 38)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private func badged(_ icon: some View) -> some View {
        icon.overlay(alignment: .bottomTrailing) {
            if notification.isFromPhone {
                Image(systemName: "iphone")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 17, height: 17)
                    .background(Color(white: 0.22), in: Circle())
                    .overlay(Circle().strokeBorder(.black, lineWidth: 1))
                    .offset(x: 4, y: 3)
            }
        }
    }
}

/// The notification's own buttons, such as "Later" and "Restart Tonight" on a software update.
struct NotificationActionRow: View {
    let notification: IslandNotification
    let perform: (NotificationAction) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(notification.actions.filter { !$0.isDismissal }.prefix(3)), id: \.self) { action in
                Button { perform(action) } label: {
                    Text(action.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background(.white.opacity(0.16), in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 10)
    }
}
