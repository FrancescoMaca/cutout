import SwiftUI

/// Shown below the notch when copied text looked private and wasn't kept. Clicking it opens the
/// setting that decides this.
struct ClipboardWarningToastView: View {
    let size: CGSize

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 38, height: 38)
                .background(Color.orange.opacity(0.18), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("Not saved to clipboard history")
                    .font(.system(size: 13, weight: .bold))
                    .lineLimit(1)
                Text("Possible sensitive information was found. To change this, open Settings.")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            Text("Settings")
                .font(.system(size: 11.5, weight: .semibold))
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(.white.opacity(0.16), in: Capsule())
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 8)
        .frame(width: size.width, height: max(0, size.height))
        .foregroundStyle(.white)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Not saved to clipboard history. Possible sensitive information was found. Open Settings to change this.")
    }
}
