//
//  Meters.swift
//  Cutout
//
//  Level meters that read the engine twenty times a second, and only while they are on screen.
//

import SwiftUI

/// Redraws on a timer for as long as it is shown, and tells the engine somebody is looking.
struct LiveLevels<Content: View>: View {
    let engine: AudioEngine
    let endpoint: String
    @ViewBuilder var content: (Levels) -> Content
    @State private var levels = Levels()

    var body: some View {
        content(levels)
            .onAppear { engine.meterViewAppeared() }
            .onDisappear { engine.meterViewDisappeared() }
            .task(id: endpoint) {
                while !Task.isCancelled {
                    let new = engine.levels(of: endpoint)
                    if new != levels { levels = new }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
    }
}

struct LevelBar: View {
    let levels: Levels
    var vertical = false
    var thickness: CGFloat = 6

    private func fraction(_ linear: Float) -> CGFloat {
        let db = DSP.db(linear)
        return CGFloat(min(max((db + 60) / 60, 0), 1))
    }

    var body: some View {
        let rows = [(levels.rmsL, levels.peakL), (levels.rmsR, levels.peakR)]
        let layout = vertical ? AnyLayout(HStackLayout(spacing: 2)) : AnyLayout(VStackLayout(spacing: 2))
        layout {
            ForEach(0..<2, id: \.self) { i in
                GeometryReader { proxy in
                    let length = vertical ? proxy.size.height : proxy.size.width
                    ZStack(alignment: vertical ? .bottom : .leading) {
                        Capsule().fill(.white.opacity(0.10))
                        Capsule().fill(color(for: rows[i].1))
                            .frame(width: vertical ? nil : max(length * fraction(rows[i].1), 0), height: vertical ? max(length * fraction(rows[i].1), 0) : nil)
                            .opacity(0.35)
                        Capsule().fill(color(for: rows[i].0))
                            .frame(width: vertical ? nil : max(length * fraction(rows[i].0), 0), height: vertical ? max(length * fraction(rows[i].0), 0) : nil)
                    }
                }
                .frame(width: vertical ? thickness : nil, height: vertical ? nil : thickness)
            }
        }
        .overlay(alignment: vertical ? .top : .trailing) {
            if levels.clipped { Circle().fill(.red).frame(width: 6, height: 6).offset(x: vertical ? 0 : 8, y: vertical ? -8 : 0) }
        }
    }

    private func color(for linear: Float) -> Color {
        let db = DSP.db(linear)
        if db > -1 { return .red }
        if db > -9 { return .yellow }
        return .green
    }
}

func formatDB(_ value: Float) -> String {
    value <= -99 ? "−∞" : String(format: "%.1f", value)
}
