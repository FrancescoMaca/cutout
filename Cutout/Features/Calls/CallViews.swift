import SwiftUI
import AppKit

/// The calling app's icon, or the person on the other end when Cutout knows who it is.
struct CallIcon: View {
    let icon: NSImage?
    let person: CallPerson?
    let size: CGFloat

    var body: some View {
        if let person {
            portrait(person)
        } else {
            appIcon
        }
    }

    private func portrait(_ person: CallPerson) -> some View {
        Group {
            if let photo = person.photo {
                Image(nsImage: photo)
                    .resizable()
                    .scaledToFill()
            } else {
                // No photo in Contacts, so their initials.
                Text(person.name.split(separator: " ").prefix(2).compactMap(\.first).map { String($0) }.joined())
                    .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.gray.gradient)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Color.green, lineWidth: size < 30 ? 1.5 : 0))
        // The app stays visible in the corner where there's room.
        .overlay(alignment: .bottomTrailing) {
            if size >= 30, let icon {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size * 0.46, height: size * 0.46)
                    .offset(x: size * 0.1, y: size * 0.08)
            }
        }
        .transition(.scale(scale: 0.6).combined(with: .opacity))
        .accessibilityLabel(person.name)
    }

    @ViewBuilder
    private var appIcon: some View {
        if let icon {
            Image(nsImage: icon)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
        } else {
            // Used for meeting sites with no app installed, such as Google Meet.
            Image(systemName: "video.fill")
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Color.green.gradient, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
        }
    }
}

/// How long the call has been going, ticking once a second.
struct CallDuration: View {
    let started: Date
    /// Only the largest unit, for the little room there is beside the notch.
    var isShort = false

    var body: some View {
        TimelineView(.periodic(from: started, by: 1)) { context in
            let elapsed = max(context.date.timeIntervalSince(started), 0)

            Text(isShort ? Self.short(elapsed) : TimerManager.clock(elapsed))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
    }

    /// Seconds for the first minute, then whole minutes, then whole hours.
    private static func short(_ elapsed: TimeInterval) -> String {
        let seconds = Int(elapsed)
        if seconds < 60 { return "\(seconds)s" }
        if seconds < 3600 { return "\(seconds / 60)m" }
        return "\(seconds / 3600)h"
    }
}
