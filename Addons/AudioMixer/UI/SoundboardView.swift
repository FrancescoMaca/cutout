//
//  SoundboardView.swift
//  Cutout
//
//  Sound files that play into the mixer, each as its own channel that can be sent anywhere.
//

import SwiftUI
import UniformTypeIdentifiers

struct SoundboardView: View {
    @ObservedObject var engine: AudioEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Soundboard").font(.headline)
                Spacer()
                Button("Stop All") { engine.stopAllClips() }
                Button("Add Sound…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.audio]
                    panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK { panel.urls.forEach { engine.addClip(from: $0) } }
                }
            }
            if engine.config.clips.isEmpty {
                Text("Add a sound and play it with one click. Each sound is a channel in the mixer and the routing, so it can go to any output, or into a bus with your voice.")
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10)], spacing: 10) {
                ForEach(engine.config.clips) { clip in
                    let playing = engine.clipsPlaying.contains(clip.id)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Button { playing ? engine.stopClip(clip.id) : engine.playClip(clip.id) } label: {
                                Image(systemName: playing ? "stop.fill" : "play.fill").frame(width: 28, height: 28)
                            }.buttonStyle(.borderedProminent)
                            Text(clip.name).lineLimit(1)
                            Spacer()
                            Button { engine.removeClip(clip.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                        }
                        HStack {
                            Toggle("Loop", isOn: Binding(get: { clip.loop }, set: { v in engine.edit { c in if let i = c.clips.firstIndex(where: { $0.id == clip.id }) { c.clips[i].loop = v } } }))
                                .toggleStyle(.checkbox).font(.caption)
                            Slider(value: Binding(get: { engine.config.strip(Endpoint.clip(clip.id)).volume }, set: { engine.setVolume($0, for: Endpoint.clip(clip.id)) }), in: 0...1)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(playing ? Color.accentColor.opacity(0.25) : .white.opacity(0.06)))
                }
            }
            if let problem = engine.problems["note.clip"] { Text(problem).foregroundStyle(.orange) }
            Spacer()
        }.padding()
    }
}
