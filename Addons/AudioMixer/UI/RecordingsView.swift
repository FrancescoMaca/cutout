//
//  RecordingsView.swift
//  Cutout
//
//  Recording, the replay buffer and the library of what has been recorded.
//

import AppKit
import AVFoundation
import SwiftUI

@MainActor
final class RecordingLibrary: ObservableObject {
    struct Item: Identifiable, Equatable {
        let url: URL
        let date: Date
        let size: Int
        var id: URL { url }
    }
    @Published var items: [Item] = []
    @Published var playing: URL?
    private var player: AVAudioPlayer?

    func reload() {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: AudioSettings.recordingsFolder, includingPropertiesForKeys: keys)) ?? []
        items = urls.filter { ["wav", "flac", "m4a", "caf", "aiff"].contains($0.pathExtension.lowercased()) }.compactMap { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            return Item(url: url, date: values?.contentModificationDate ?? .distantPast, size: values?.fileSize ?? 0)
        }.sorted { $0.date > $1.date }
    }

    func togglePlay(_ url: URL) {
        if playing == url { player?.stop(); playing = nil; return }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
        playing = player == nil ? nil : url
    }

    func delete(_ url: URL) {
        if playing == url { player?.stop(); playing = nil }
        try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        reload()
    }

    func duration(_ url: URL) -> Double? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        return Double(file.length) / file.processingFormat.sampleRate
    }
}

struct RecordingsView: View {
    @ObservedObject var engine: AudioEngine
    @StateObject private var library = RecordingLibrary()
    @State private var source = ""
    @State private var afterEffects = true
    @State private var format = AudioSettings.recordingFormat
    @State private var trimming: RecordingLibrary.Item?
    @AppStorage("audioReplayEnabled") private var replayEnabled = false
    @AppStorage("audioReplaySeconds") private var replaySeconds = 60
    @AppStorage("audioReplaySource") private var replaySource = Endpoint.device("default")

    private var sources: [String] {
        [Endpoint.defaultOutput] + engine.apps.map(\.endpoint) + engine.inputs.filter { !$0.isPrivate }.map { Endpoint.input($0.uid) }
            + engine.config.buses.map { Endpoint.bus($0.id) } + engine.outputs.filter { !$0.isPrivate }.map { Endpoint.device($0.uid) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Record").font(.headline)
                HStack {
                    Picker("Source", selection: $source) {
                        ForEach(sources, id: \.self) { Text(engine.name(of: $0)).tag($0) }
                    }.frame(width: 300)
                    Picker("Format", selection: $format) { ForEach(RecordingFormat.allCases) { Text($0.title).tag($0) } }.frame(width: 190)
                    Toggle("After effects", isOn: $afterEffects)
                    Button("Start") { engine.startRecording(source.isEmpty ? Endpoint.defaultOutput : source, afterEffects: afterEffects, format: format) }
                }
                ForEach(engine.recordings) { recording in
                    HStack {
                        Image(systemName: "record.circle").foregroundStyle(.red)
                        Text(engine.name(of: recording.endpoint))
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Text(Duration.seconds(Date().timeIntervalSince(recording.started)).formatted(.time(pattern: .minuteSecond))).monospacedDigit()
                        }
                        if recording.failed { Text("Couldn't be started").foregroundStyle(.orange) }
                        Spacer()
                        Button("Stop") { engine.stopRecording(recording.id); library.reload() }
                    }
                    .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(.red.opacity(0.12)))
                }
                Text("Recording lists what was heard, so an app that is playing needs the add-on to listen to it first. Recordings of \"Mac's Output\" hold what the mixer plays on it.")
                    .font(.caption).foregroundStyle(.secondary)

                Divider()
                Text("Replay Buffer").font(.headline)
                Toggle("Keep the last \(replaySeconds) seconds of the Mac's output", isOn: $replayEnabled).onChange(of: replayEnabled) { engine.updateReplay() }
                Stepper("Length: \(replaySeconds) s", value: $replaySeconds, in: 10...600, step: 10).onChange(of: replaySeconds) { engine.updateReplay() }.frame(width: 200)
                HStack {
                    Button("Save the Last 30 Seconds") { saveReplay(30) }.disabled(!engine.replayIsRunning)
                    Button("Save Everything Kept") { saveReplay(nil) }.disabled(!engine.replayIsRunning)
                }

                Divider()
                HStack {
                    Text("Library").font(.headline)
                    Spacer()
                    Button("Show in Finder") { NSWorkspace.shared.open(AudioSettings.recordingsFolder) }
                    Button("Refresh") { library.reload() }
                }
                if library.items.isEmpty { Text("Nothing recorded yet.").foregroundStyle(.secondary) }
                ForEach(library.items) { item in
                    HStack {
                        Button { library.togglePlay(item.url) } label: { Image(systemName: library.playing == item.url ? "stop.fill" : "play.fill") }.buttonStyle(.borderless)
                        VStack(alignment: .leading) {
                            Text(item.url.lastPathComponent).font(.callout).lineLimit(1)
                            Text("\(library.duration(item.url).map { String(format: "%.1f s", $0) } ?? "?") · \(ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file)) · \(item.date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Trim / Convert…") { trimming = item }.controlSize(.small)
                        Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: { Image(systemName: "folder") }.buttonStyle(.borderless)
                        Button { library.delete(item.url) } label: { Image(systemName: "trash") }.buttonStyle(.borderless)
                    }
                    .padding(6).background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.05)))
                }
            }.padding()
        }
        .onAppear { library.reload(); if source.isEmpty { source = Endpoint.defaultOutput } }
        .onChange(of: engine.recordings) { library.reload() }
        .sheet(item: $trimming) { item in TrimSheet(item: item, library: library) }
    }

    private func saveReplay(_ seconds: Double?) {
        if engine.saveReplay(seconds: seconds) != nil { library.reload() }
    }
}

struct TrimSheet: View {
    let item: RecordingLibrary.Item
    @ObservedObject var library: RecordingLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var start = 0.0
    @State private var end = 0.0
    @State private var format = RecordingFormat.flac
    @State private var message = ""

    var body: some View {
        let length = library.duration(item.url) ?? 0
        VStack(alignment: .leading, spacing: 12) {
            Text(item.url.lastPathComponent).font(.headline)
            HStack { Text("Start").frame(width: 50); Slider(value: $start, in: 0...max(length, 0.1)); Text(String(format: "%.1f s", start)).monospacedDigit() }
            HStack { Text("End").frame(width: 50); Slider(value: $end, in: 0...max(length, 0.1)); Text(String(format: "%.1f s", end)).monospacedDigit() }
            Picker("Save as", selection: $format) { ForEach(RecordingFormat.allCases) { Text($0.title).tag($0) } }
            Text(message).font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Export") {
                    let destination = item.url.deletingPathExtension().appendingPathExtension("trimmed." + format.fileExtension)
                    if AudioExporter.export(item.url, from: start, to: end > start ? end : nil, destination: destination, format: format) {
                        library.reload(); dismiss()
                    } else { message = "That couldn't be written." }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding().frame(width: 460)
        .onAppear { end = length }
    }
}
