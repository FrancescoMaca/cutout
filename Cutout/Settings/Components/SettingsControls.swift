//
//  SettingsControls.swift
//  Cutout
//
//  Rows with the standard macOS controls in them.
//

import SwiftUI

struct SettingsToggle: View {
    let setting: SettingID
    let symbol: String?
    @Binding var isOn: Bool

    init(_ setting: SettingID, symbol: String? = nil, isOn: Binding<Bool>) {
        self.setting = setting
        self.symbol = symbol
        _isOn = isOn
    }

    var body: some View {
        SettingsRow(setting, symbol: symbol) {
            Toggle(setting.title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(SettingsMetrics.switchSize)
                .accessibilityHint(setting.detail ?? "")
        }
    }
}

/// A pop-up menu.
struct SettingsPicker<Value: Hashable, Options: View>: View {
    private let setting: SettingID
    private let selection: Binding<Value>
    private let options: Options

    init(_ setting: SettingID, selection: Binding<Value>, @ViewBuilder options: () -> Options) {
        self.setting = setting
        self.selection = selection
        self.options = options()
    }

    var body: some View {
        SettingsRow(setting) {
            Picker(setting.title, selection: selection) { options }
                .labelsHidden()
                .pickerStyle(.menu)
                .fixedSize()
        }
    }
}

/// A segmented control, only as wide as its labels need.
struct SettingsSegmentedControl<Value: Hashable>: View {
    let title: String
    let options: [Value]
    let label: (Value) -> String
    @Binding var selection: Value

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.self) { Text(label($0)).tag($0) }
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .fixedSize()
    }
}

/// A compact slider with its value beside it.
struct SettingsSlider: View {
    let setting: SettingID
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// The value with its unit, such as "288 pt".
    let text: String

    var body: some View {
        SettingsRow(setting) {
            HStack(spacing: 8) {
                SteppedSlider(value: $value, range: range, step: step,
                              label: setting.title, valueText: text)
                    .frame(width: SettingsMetrics.sliderWidth)
                Text(text)
                    .font(SettingsMetrics.labelFont)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: SettingsMetrics.sliderValueWidth, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// A value on the trailing edge with a stepper to change it.
struct SettingsStepper: View {
    let setting: SettingID
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    let text: String

    var body: some View {
        SettingsRow(setting) {
            HStack(spacing: 8) {
                Text(text)
                    .font(SettingsMetrics.labelFont)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Stepper(setting.title, value: $value, in: range, step: step)
                    .labelsHidden()
                    .accessibilityValue(text)
            }
        }
    }
}
