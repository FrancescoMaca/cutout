//
//  PlayerSwitcher.swift
//  Cutout
//
//  With more than one thing loaded, scrolling over the player moves between them, and dots at its
//  side show which one this is, as in Apple's stacked widgets.
//

import SwiftUI
import AppKit

extension View {
    func switchesPlayers(_ music: MusicManager) -> some View {
        modifier(PlayerSwitcher(music: music))
    }
}

private struct PlayerSwitcher: ViewModifier {
    @ObservedObject var music: MusicManager
    @State private var scroll = ScrollStep()

    func body(content: Content) -> some View {
        content
            .id(music.shownPlayerID)
            .transition(.push(from: music.switchDirection > 0 ? .bottom : .top))
            .animation(.spring(response: 0.35, dampingFraction: 0.86), value: music.shownPlayerID)
            .clipped()
            .overlay(alignment: .leading) { dots }
            .overlay {
                if music.playerIDs.count > 1 {
                    ScrollSwipeCatcher { _, deltaY in
                        if let step = scroll.step(for: deltaY) {
                            music.switchPlayer(by: step)
                        }
                    }
                }
            }
    }

    @ViewBuilder
    private var dots: some View {
        if music.playerIDs.count > 1 {
            VStack(spacing: 3) {
                ForEach(music.playerIDs, id: \.self) { id in
                    Circle()
                        .fill(.white.opacity(id == music.shownPlayerID ? 0.9 : 0.3))
                        .frame(width: 4, height: 4)
                }
            }
            .padding(.leading, 2)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityLabel("Player \((music.playerIDs.firstIndex(of: music.shownPlayerID) ?? 0) + 1) of \(music.playerIDs.count)")
            .accessibilityAdjustableAction { music.switchPlayer(by: $0 == .increment ? 1 : -1) }
        }
    }
}

/// Turns the stream of scroll events into one step for each swipe or turn of a wheel.
private final class ScrollStep {
    private var travelled: CGFloat = 0
    private var hasStepped = false
    private var last = Date.distantPast

    func step(for deltaY: CGFloat) -> Int? {
        let now = Date()
        // A pause ends the swipe. Until then, including the coasting after it, it counts once.
        if now.timeIntervalSince(last) > 0.2 {
            travelled = 0
            hasStepped = false
        }
        last = now
        guard !hasStepped, deltaY != 0 else { return nil }
        travelled += deltaY

        let isTrackpad = NSApp.currentEvent?.hasPreciseScrollingDeltas ?? true
        guard abs(travelled) >= (isTrackpad ? 24 : 0.5) else { return nil }
        hasStepped = true
        // Like content under the fingers: pushing it up brings the next one.
        return travelled < 0 ? 1 : -1
    }
}
