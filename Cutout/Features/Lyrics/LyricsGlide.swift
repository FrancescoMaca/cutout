//
//  LyricsGlide.swift
//  Cutout
//

import Foundation

/// Where the lyrics page is at any moment: a spring that settles without overshooting.
///
/// The page is placed from this one number on every frame. Left to SwiftUI's animations, the
/// lines changing brightness moved on different timing from the rest and ran into them.
/// The artwork color fades with it too, one for each of red, green and blue.
nonisolated struct LyricsGlide {
    /// Long enough for the spring to come to rest.
    static let duration: TimeInterval = 1.2
    private static let stiffness = 2 * Double.pi / 0.6

    private let origin: Double
    let destination: Double
    private let initialVelocity: Double
    private let start: Date

    private init(origin: Double, destination: Double, initialVelocity: Double, start: Date) {
        self.origin = origin
        self.destination = destination
        self.initialVelocity = initialVelocity
        self.start = start
    }

    static func resting(at position: Double) -> LyricsGlide {
        LyricsGlide(origin: position, destination: position, initialVelocity: 0, start: .distantPast)
    }

    /// A new destination, carrying on from wherever the page is and however fast it's going.
    func heading(to next: Double, from date: Date) -> LyricsGlide {
        let now = motion(at: date)
        return LyricsGlide(origin: now.position, destination: next, initialVelocity: now.velocity, start: date)
    }

    func position(at date: Date) -> Double {
        motion(at: date).position
    }

    private func motion(at date: Date) -> (position: Double, velocity: Double) {
        let time = max(date.timeIntervalSince(start), 0)
        guard time < Self.duration else { return (destination, 0) }

        let distance = origin - destination
        let rate = initialVelocity + Self.stiffness * distance
        let decay = exp(-Self.stiffness * time)
        return (destination + (distance + rate * time) * decay,
                (initialVelocity - Self.stiffness * rate * time) * decay)
    }
}
