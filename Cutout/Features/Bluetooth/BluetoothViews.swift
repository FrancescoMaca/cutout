import SwiftUI
import AppKit
import Combine

struct DevicesTabView: View {
    @ObservedObject var manager: BluetoothManager

    var body: some View {
        Group {
            if manager.devices.isEmpty {
                VStack(spacing: 4) {
                    PanelEmptyState(symbolName: "headphones", title: "No paired devices",
                                    detail: "If you have some, check that Cutout is allowed to use Bluetooth.")
                    Button("Open Bluetooth privacy settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .padding(.bottom, 14)
                }
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(manager.devices) { device in
                            HStack(spacing: 10) {
                                Image(systemName: device.symbolName)
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(device.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                    Text(device.isConnected ? "Connected" : "Not connected")
                                        .font(.system(size: 10))
                                        .foregroundStyle(device.isConnected ? Color.green : .white.opacity(0.4))
                                }
                                Spacer()
                                Text(device.batteryText)
                                    .font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.7))
                            }
                            .opacity(device.isConnected ? 1 : 0.6)
                            .padding(.horizontal, 12)
                            .frame(height: 38)
                            .panelCard(cornerRadius: 10)
                        }
                    }
                }
                .panelScrollClip()
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 12)
            }
        }
        .onAppear { manager.refresh() }
    }
}

/// A device that has just connected, drawn below the notch like a notification. Earbuds get a
/// tile each for the left, the right and the case, so nothing has to be squeezed into one line.
struct DeviceToastView: View {
    let device: BluetoothDeviceInfo
    let size: CGSize

    private static let blue = Color(red: 0.42, green: 0.83, blue: 1.0)

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: device.symbolName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Self.blue)
                    .frame(width: 38, height: 38)
                    .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .font(.system(size: 13, weight: .bold))
                        .lineLimit(1)
                    Text("Connected")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.green)
                }
                Spacer(minLength: 8)

                // One battery, such as headphones have, sits on the right of the name.
                if device.levels.count == 1, let level = device.levels.first {
                    Text("\(level.percent)%")
                        .font(.system(size: 15, weight: .semibold))
                        .monospacedDigit()
                }
            }

            if device.levels.count > 1 {
                HStack(spacing: 8) {
                    ForEach(Array(device.levels.enumerated()), id: \.offset) { _, level in
                        LevelTile(level: level)
                    }
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
        .frame(width: size.width, height: size.height, alignment: .top)
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }
}

private struct LevelTile: View {
    let level: BluetoothDeviceInfo.Level

    private var name: String {
        switch level.label {
        case "L": return "Left"
        case "R": return "Right"
        case "": return "Battery"
        default: return level.label
        }
    }

    private var color: Color {
        switch level.percent {
        case ..<11: return .red
        case 11..<21: return .orange
        default: return .green
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text("\(level.percent)%")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
            }
            Capsule()
                .fill(.white.opacity(0.15))
                .frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule().fill(color)
                            .frame(width: proxy.size.width * CGFloat(min(max(level.percent, 0), 100)) / 100)
                    }
                }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
