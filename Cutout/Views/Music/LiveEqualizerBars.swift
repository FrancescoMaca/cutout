//
//  LiveEqualizerBars.swift
//  Cutout
//

import AppKit
import Combine
import SwiftUI

/// The bars that follow the audio. They are plain layers that take new levels straight from the
/// monitor, without going through SwiftUI: redrawing them there cost about 15% of a CPU core.
struct LiveEqualizerBars: NSViewRepresentable {
    let isPlaying: Bool
    let color: Color

    func makeNSView(context: Context) -> LiveEqualizerBarsNSView {
        let view = LiveEqualizerBarsNSView()
        view.update(isPlaying: isPlaying, color: NSColor(color))
        return view
    }

    func updateNSView(_ nsView: LiveEqualizerBarsNSView, context: Context) {
        nsView.update(isPlaying: isPlaying, color: NSColor(color))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: LiveEqualizerBarsNSView,
                      context: Context) -> CGSize? {
        LiveEqualizerBarsNSView.size
    }
}

final class LiveEqualizerBarsNSView: NSView {
    private static let barWidth: CGFloat = 2
    private static let spacing: CGFloat = 3
    private static let shortest: CGFloat = 3
    private static let tallest: CGFloat = 18
    static let size = CGSize(
        width: CGFloat(SpectrumAnalyzer.bandCount) * (barWidth + spacing) - spacing,
        height: tallest
    )

    private let bars = (0..<SpectrumAnalyzer.bandCount).map { _ in CALayer() }
    private var heights = [CGFloat](repeating: shortest, count: SpectrumAnalyzer.bandCount)
    private var levels = [CGFloat](repeating: 0, count: SpectrumAnalyzer.bandCount)
    private var isPlaying = false
    private var subscription: AnyCancellable?

    init() {
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        wantsLayer = true
        for bar in bars {
            bar.cornerRadius = Self.barWidth / 2
            layer?.addSublayer(bar)
        }
        subscription = AudioLevelMonitor.shared.levels.sink { [weak self] next in
            MainActor.assumeIsolated {
                self?.levels = next
                self?.resize()
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize { Self.size }

    override func layout() {
        super.layout()
        resize(force: true)
    }

    func update(isPlaying: Bool, color: NSColor) {
        self.isPlaying = isPlaying
        withoutAnimation {
            bars.forEach { $0.backgroundColor = color.cgColor }
        }
        resize()
    }

    private func resize(force: Bool = false) {
        let startX = (bounds.width - Self.size.width) / 2

        withoutAnimation {
            for (index, bar) in bars.enumerated() {
                let level = isPlaying && index < levels.count ? levels[index] : 0
                let height = Self.shortest + (Self.tallest - Self.shortest) * level
                // A change too small to see isn't worth sending to the window server.
                guard force || abs(height - heights[index]) >= 0.25 else { continue }
                heights[index] = height
                bar.frame = CGRect(x: startX + CGFloat(index) * (Self.barWidth + Self.spacing),
                                   y: bounds.midY - height / 2,
                                   width: Self.barWidth, height: height)
            }
        }
    }

    private func withoutAnimation(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}
