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

struct DeviceToastView: View {
    let device: BluetoothDeviceInfo
    let size: CGSize

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Image(systemName: device.symbolName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color(red: 0.42, green: 0.83, blue: 1.0))
                    .frame(width: 22, height: 22)
                Spacer()
                Text(device.batteryText.isEmpty ? "Connected" : device.batteryText)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
            }

            Text("\(device.name) connected")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(width: size.width, height: size.height - 10, alignment: .top)
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }
}
