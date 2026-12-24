import SwiftUI
import AppKit

struct MusicVolumeControl: View {
    let volume: Double
    let isMuted: Bool
    let waveformColor: Color
    /// An app's icon in place of the speaker, for that app's own level.
    var icon: NSImage?
    let name: String
    let onVolumeChange: (Double) -> Void
    let onToggleMute: () -> Void

    private var displayVolume: Double {
        isMuted ? 0 : min(max(volume, 0), 1)
    }

    private var volumeIconName: String {
        switch displayVolume {
        case ...0.01:
            return "speaker.slash.fill"
        case ..<0.34:
            return "speaker.wave.1.fill"
        case ..<0.67:
            return "speaker.wave.2.fill"
        default:
            return "speaker.wave.3.fill"
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggleMute) {
                Group {
                    if let icon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 16, height: 16)
                            .opacity(isMuted ? 0.4 : 1)
                    } else {
                        Image(systemName: volumeIconName)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(isMuted ? .white.opacity(0.45) : .white.opacity(0.86))
                    }
                }
                .frame(width: 24, height: 24)
            }
            .buttonStyle(IslandControlButtonStyle())
            .help(isMuted ? "Unmute \(name)" : "Mute \(name)")
            .accessibilityLabel(isMuted ? "Unmute \(name)" : "Mute \(name)")

            GeometryReader { proxy in
                let width = max(proxy.size.width, 1)
                let fillWidth = width * displayVolume
                let scrollStep = 0.006

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.12))
                        .frame(height: 5)

                    Capsule()
                        .fill(isMuted ? Color.white.opacity(0.35) : waveformColor)
                        .frame(width: fillWidth, height: 5)

                    Circle()
                        .fill(Color.white)
                        .frame(width: 11, height: 11)
                        .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                        .offset(x: min(max(fillWidth - 5.5, 0), width - 11))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let nextVolume = min(max(value.location.x / width, 0), 1)
                            onVolumeChange(nextVolume)
                        }
                )
                .overlay(
                    ScrollSwipeCatcher { _, deltaY in
                        let nextVolume = min(max(displayVolume + (Double(deltaY) * scrollStep), 0), 1)
                        onVolumeChange(nextVolume)
                    }
                )
            }
            .frame(height: 24)
            .help("\(name) volume")
            .accessibilityElement()
            .accessibilityLabel("\(name) volume")
            .accessibilityValue("\(Int((displayVolume * 100).rounded())) percent")
            .accessibilityAdjustableAction { direction in
                onVolumeChange(min(max(displayVolume + (direction == .increment ? 0.05 : -0.05), 0), 1))
            }

            Text("\(Int((displayVolume * 100).rounded()))%")
                .font(.system(size: 11, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.56))
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 2)
    }
}
