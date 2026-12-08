//
//  StatusHUDViews.swift
//  Cutout
//
//  Adapted from Notchly (MIT License). See NOTICE.md.
//

import SwiftUI

struct FocusStatusView: View {
    let isActive: Bool
    let hidesLabel: Bool
    let size: CGSize

    private var accentColor: Color {
        isActive ? Color(red: 0.62, green: 0.76, blue: 1.0) : .white.opacity(0.76)
    }

    private var statusText: String {
        isActive ? "On" : "Off"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "moon.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accentColor)
                .symbolEffect(.bounce, value: isActive)
            .frame(width: 24, height: 24)

            Spacer()

            if !hidesLabel {
                Text(statusText)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height)
    }
}

struct BrightnessStatusView: View {
    let brightness: Double
    let lineWidth: CGFloat
    let showsLine: Bool
    let showsPercent: Bool
    let size: CGSize

    private var clampedBrightness: Double {
        min(max(brightness, 0), 1)
    }

    private var percentage: Int {
        Int((clampedBrightness * 100).rounded())
    }

    let contentVerticalOffset: CGFloat = 1.5

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: brightnessSymbolName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 24, height: 24)

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                if showsLine {
                    GeometryReader { geo in
                        let width = max(geo.size.width, 1)
                        let fillWidth = width * clampedBrightness

                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.16))
                                .frame(height: 5)

                            Capsule()
                                .fill(Color.white.opacity(0.88))
                                .frame(width: fillWidth, height: 5)
                                .animation(.easeOut(duration: 0.12), value: clampedBrightness)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(width: lineWidth, height: 20)
                } else if showsPercent {
                    Text("\(percentage)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height)
        .offset(y: contentVerticalOffset)
    }

    private var brightnessSymbolName: String {
        switch percentage {
        case 0...25:
            return "sun.min.fill"
        case 26...75:
            return "sun.max"
        default:
            return "sun.max.fill"
        }
    }
}

struct VolumeStatusView: View {
    let volume: Double
    let isMuted: Bool
    let lineWidth: CGFloat
    let showsLine: Bool
    let showsPercent: Bool
    let size: CGSize

    private var clampedVolume: Double {
        isMuted ? 0 : min(max(volume, 0), 1)
    }

    private var percentage: Int {
        Int((clampedVolume * 100).rounded())
    }

    let contentVerticalOffset: CGFloat = 1.5

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: volumeSymbolName)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 24, height: 24)

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                if showsLine {
                    GeometryReader { geo in
                        let width = max(geo.size.width, 1)
                        let fillWidth = width * clampedVolume

                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.16))
                                .frame(height: 5)

                            Capsule()
                                .fill(Color.white.opacity(0.88))
                                .frame(width: fillWidth, height: 5)
                                .animation(.easeOut(duration: 0.12), value: clampedVolume)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .frame(width: lineWidth, height: 20)
                } else if showsPercent {
                    Text("\(percentage)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height)
        .offset(y: contentVerticalOffset)
    }

    private var volumeSymbolName: String {
        switch percentage {
        case 0:
            return "speaker.slash.fill"
        case 1...33:
            return "speaker.wave.1.fill"
        case 34...66:
            return "speaker.wave.2.fill"
        default:
            return "speaker.wave.3.fill"
        }
    }
}
