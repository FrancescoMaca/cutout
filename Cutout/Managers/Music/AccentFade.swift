//
//  AccentFade.swift
//  Cutout
//

import SwiftUI
import AppKit

/// Moves the color taken from the artwork to the next one a frame at a time.
///
/// The color is worked out here, not left to SwiftUI's animations, so that everything using it
/// changes together, the bars drawn outside SwiftUI and the gradients included. A new song partway
/// through carries on from the color on screen, at the speed it was already changing.
@MainActor
final class AccentFade {
    /// Called with each color on the way.
    var onChange: (Color) -> Void = { _ in }

    private var red = LyricsGlide.resting(at: 1)
    private var green = LyricsGlide.resting(at: 1)
    private var blue = LyricsGlide.resting(at: 1)
    private var frames: Task<Void, Never>?
    private var wait: Task<Void, Never>?

    /// By now what's left to change is too little to see.
    private static let settlingTime: TimeInterval = 0.9
    private static let frameDuration = Duration.milliseconds(16)

    /// Heads for a color. With a delay, it only does so if nothing else is asked for first.
    func head(to color: NSColor, after delay: Duration = .zero) {
        wait?.cancel()
        wait = nil
        guard delay > .zero else {
            start(color)
            return
        }
        wait = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.start(color)
        }
    }

    private func start(_ color: NSColor) {
        guard let target = color.usingColorSpace(.sRGB) else { return }
        let next = [Double(target.redComponent), Double(target.greenComponent), Double(target.blueComponent)]
        guard next != [red.destination, green.destination, blue.destination] else { return }

        let now = Date()
        red = red.heading(to: next[0], from: now)
        green = green.heading(to: next[1], from: now)
        blue = blue.heading(to: next[2], from: now)

        let end = now.addingTimeInterval(Self.settlingTime)
        frames?.cancel()
        frames = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let date = Date()
                let isOver = date >= end
                self.onChange(self.color(at: isOver ? .distantFuture : date))
                if isOver { return }
                try? await Task.sleep(for: Self.frameDuration)
            }
        }
    }

    private func color(at date: Date) -> Color {
        func channel(_ glide: LyricsGlide) -> Double {
            let value = date == .distantFuture ? glide.destination : glide.position(at: date)
            return min(max(value, 0), 1)
        }
        return Color(.sRGB, red: channel(red), green: channel(green), blue: channel(blue))
    }
}
