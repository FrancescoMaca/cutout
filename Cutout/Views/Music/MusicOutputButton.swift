import SwiftUI

/// Shows where the sound is going and lets it be switched, for the player shown or the whole Mac.
/// It sits opposite the lyrics button.
struct MusicOutputButton: View {
    @ObservedObject var output: AudioOutputMonitor
    @ObservedObject var addons: AddonManager
    /// Nil leaves only the Mac's output to choose.
    let player: String?
    let playerName: String
    var iconSize: CGFloat = 13
    var width: CGFloat = 30
    var height: CGFloat = 28
    var tint: Color = .white

    private var shown: AudioOutputDevice? { output.current }

    private var title: String {
        guard let shown else { return "Sound output" }
        return "Sound output: \(shown.name)"
    }

    @ViewBuilder
    var body: some View {
        if !output.devices.isEmpty {
            Menu {
                if let player {
                    let context: [String: Any] = [
                        "player": player, "playerName": playerName,
                        "devices": output.devices.map { ["uid": $0.uid, "name": $0.name] }
                    ]
                    ForEach(addons.contributions(to: AddonContribution.musicOutput)) { contribution in
                        addons.view(for: contribution, context: context)
                    }
                }
                Section("Whole Mac") {
                    ForEach(output.devices) { device in
                        Toggle(device.name, isOn: Binding(
                            get: { output.currentID == device.id },
                            set: { _ in output.select(device) }
                        ))
                    }
                }
            } label: {
                Image(systemName: shown?.symbolName ?? "hifispeaker.fill")
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: width, height: height)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(IslandControlButtonStyle())
            .fixedSize()
            .help(title)
            .accessibilityLabel(title)
        }
    }
}
