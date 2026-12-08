//
//  SteppedSlider.swift
//  Cutout
//

import SwiftUI
import AppKit

/// The macOS slider, moving in steps without drawing a tick mark for each one.
/// SwiftUI's own draws them whenever it's given a step.
struct SteppedSlider: NSViewRepresentable {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let label: String
    let valueText: String

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> ArrowSteppingSlider {
        let slider = ArrowSteppingSlider()
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.isContinuous = true
        slider.controlSize = .small
        slider.target = context.coordinator
        slider.action = #selector(Coordinator.changed(_:))
        slider.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateNSView(_ slider: ArrowSteppingSlider, context: Context) {
        context.coordinator.parent = self
        slider.step = step
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        if abs(slider.doubleValue - value) > 0.000_1 {
            slider.doubleValue = value
        }
        slider.isEnabled = context.environment.isEnabled
        slider.setAccessibilityLabel(label)
        slider.setAccessibilityValueDescription(valueText)
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: SteppedSlider

        init(_ parent: SteppedSlider) {
            self.parent = parent
        }

        @objc func changed(_ slider: NSSlider) {
            let steps = ((slider.doubleValue - parent.range.lowerBound) / parent.step).rounded()
            let snapped = min(max(parent.range.lowerBound + steps * parent.step, parent.range.lowerBound),
                              parent.range.upperBound)
            slider.doubleValue = snapped
            if abs(parent.value - snapped) > 0.000_1 {
                parent.value = snapped
            }
        }
    }
}

/// The arrow keys move exactly one step.
final class ArrowSteppingSlider: NSSlider {
    var step: Double = 1

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 125: nudge(by: -step) // left, down
        case 124, 126: nudge(by: step) // right, up
        default: super.keyDown(with: event)
        }
    }

    private func nudge(by amount: Double) {
        guard isEnabled else { return }
        doubleValue = min(max(doubleValue + amount, minValue), maxValue)
        sendAction(action, to: target)
    }
}
