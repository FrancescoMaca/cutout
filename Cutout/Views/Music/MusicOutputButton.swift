import SwiftUI

/// Shows where the sound is going and lets it be switched, for the player shown or the whole Mac.
/// It sits opposite the lyrics button.
struct MusicOutputButton: View {
    @ObservedObject var output: AudioOutputMonitor
    @ObservedObject var router: AppAudioRouter
    /// Nil leaves only the Mac's output to choose.
    let player: String?
    let playerName: String
    var iconSize: CGFloat = 13
    var width: CGFloat = 30
    var height: CGFloat = 28
    var tint: Color = .white

    /// The output chosen for this player alone, if it is connected.
    private var own: AudioOutputDevice? {
        guard let player, let uid = router.route(for: player).outputUID else { return nil }
        return output.devices.first { $0.uid == uid }
    }

    private var shown: AudioOutputDevice? { own ?? output.current }

    private var title: String {
        guard let shown else { return "Sound output" }
        return own == nil ? "Sound output: \(shown.name)" : "\(playerName) plays on \(shown.name)"
    }

    @ViewBuilder
    var body: some View {
        if !output.devices.isEmpty {
            Menu {
                if let player {
                    Section("Only \(playerName)") {
                        Toggle("Same as the Mac", isOn: Binding(
                            get: { router.route(for: player).outputUID == nil },
                            set: { _ in router.setOutput(nil, for: player) }
                        ))
                        ForEach(output.devices) { device in
                            Toggle(device.name, isOn: Binding(
                                get: { router.route(for: player).outputUID == device.uid },
                                set: { _ in router.setOutput(device.uid, for: player) }
                            ))
                        }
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
