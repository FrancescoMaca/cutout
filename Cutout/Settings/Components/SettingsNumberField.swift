//
//  SettingsNumberField.swift
//  Cutout
//

import SwiftUI

/// A number typed into a field. Whatever is typed is held inside the range.
struct SettingsNumberField: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var decimals = 0
    var unit: String

    var body: some View {
        HStack(spacing: 4) {
            TextField(title, value: Binding(
                get: { value },
                set: { value = min(max($0, range.lowerBound), range.upperBound) }
            ), format: .number.precision(.fractionLength(decimals)))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(width: 58)
            Text(unit)
                .font(SettingsMetrics.detailFont)
                .foregroundStyle(.secondary)
                .frame(width: 18, alignment: .leading)
                .accessibilityHidden(true)
        }
    }
}

/// A row with a slider and a field for the same number.
struct SettingsValueRow: View {
    let title: String
    var detail: String?
    /// The catalog entry, when the row is one, so search can find it and light it up.
    var setting: SettingID?
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    var decimals = 0
    var unit: String

    private var control: some View {
        HStack(spacing: 10) {
            SteppedSlider(value: $value, range: range, step: step, label: title,
                          valueText: "\(value.formatted(.number.precision(.fractionLength(decimals)))) \(unit)")
                .frame(width: SettingsMetrics.sliderWidth)
            SettingsNumberField(title: title, value: $value, range: range, decimals: decimals, unit: unit)
        }
    }

    var body: some View {
        if let setting {
            SettingsRow(setting) { control }
        } else {
            SettingsRow(title, detail: detail) { control }
        }
    }
}
