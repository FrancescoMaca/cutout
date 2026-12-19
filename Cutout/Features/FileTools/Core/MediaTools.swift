//
//  MediaTools.swift
//  Cutout
//
//  Converting, shrinking and inspecting video and audio, with what AVFoundation can read and write.
//

import Foundation
import AVFoundation
import CoreMedia
import UniformTypeIdentifiers

nonisolated struct MediaInfo: Sendable {
    struct Row: Sendable, Equatable {
        let label: String
        let value: String
    }
    struct Section: Sendable, Equatable {
        let title: String
        var rows: [Row]
    }
    var sections: [Section]
    var text: String {
        sections.map { section in
            "\(section.title)\n" + section.rows.map { "  \($0.label): \($0.value)" }.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    func value(_ label: String) -> String? {
        sections.lazy.flatMap(\.rows).first { $0.label == label }?.value
    }

    /// A value from one section, as both video and audio have a "Codec".
    func value(_ label: String, in section: String) -> String? {
        sections.first { $0.title == section }?.rows.first { $0.label == label }?.value
    }
}

nonisolated enum VideoFormat: String, CaseIterable, Sendable {
    case mp4, mov, m4v
    var fileType: AVFileType {
        switch self {
        case .mp4: return .mp4
        case .mov: return .mov
        case .m4v: return .m4v
        }
    }
    var title: String { rawValue.uppercased() }
}

nonisolated enum AudioFormat: String, CaseIterable, Sendable {
    case m4a, wav, aiff, caf
    var title: String { rawValue.uppercased() }
}

nonisolated enum VideoCompression: String, CaseIterable, Sendable {
    /// 1080p in HEVC: far smaller than most phone and camera video at little visible cost.
    case light
    /// 720p.
    case balanced
    /// 540p.
    case small

    var title: String {
        switch self {
        case .light: return "Light (1080p, HEVC)"
        case .balanced: return "Balanced (720p)"
        case .small: return "Small (540p)"
        }
    }

    fileprivate var presets: [String] {
        switch self {
        case .light: return [AVAssetExportPresetHEVC1920x1080, AVAssetExportPreset1920x1080]
        case .balanced: return [AVAssetExportPreset1280x720]
        case .small: return [AVAssetExportPreset960x540]
        }
    }
}

nonisolated enum MediaTools {
    // MARK: - Inspecting

    static func inspect(_ url: URL) async throws -> MediaInfo {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) ?? 0
        var general = MediaInfo.Section(title: "File", rows: [
            .init(label: "Container", value: containerName(of: url)),
            .init(label: "Size", value: ByteText.string(size))
        ])

        let asset = AVURLAsset(url: url)
        guard let (duration, tracks) = try? await asset.load(.duration, .tracks), !tracks.isEmpty else {
            general.rows.append(.init(label: "Streams", value: "macOS can't read the inside of this format"))
            return MediaInfo(sections: [general])
        }
        let seconds = duration.seconds
        if seconds.isFinite, seconds > 0 {
            general.rows.append(.init(label: "Duration", value: durationText(seconds)))
            general.rows.append(.init(label: "Overall bitrate", value: bitrateText(Double(size) * 8 / seconds)))
        }

        var sections = [general]
        for track in tracks {
            switch track.mediaType {
            case .video: sections.append(await videoSection(track))
            case .audio: sections.append(await audioSection(track))
            default: break
            }
        }
        return MediaInfo(sections: sections)
    }

    private static func videoSection(_ track: AVAssetTrack) async -> MediaInfo.Section {
        var rows: [MediaInfo.Row] = []
        let descriptions = (try? await track.load(.formatDescriptions)) ?? []
        let description = descriptions.first
        let subtype = description.map { CMFormatDescriptionGetMediaSubType($0) }

        if let subtype { rows.append(.init(label: "Codec", value: codecName(subtype))) }
        if let natural = try? await track.load(.naturalSize), let transform = try? await track.load(.preferredTransform) {
            let size = natural.applying(transform)
            rows.append(.init(label: "Resolution", value: "\(Int(abs(size.width))) × \(Int(abs(size.height)))"))
        }
        if let rate = try? await track.load(.nominalFrameRate), rate > 0 {
            rows.append(.init(label: "Frame rate", value: String(format: "%g fps", (rate * 100).rounded() / 100)))
        }
        if let rate = try? await track.load(.estimatedDataRate), rate > 0 {
            rows.append(.init(label: "Bitrate", value: bitrateText(Double(rate))))
        }
        if let description {
            func text(_ key: CFString) -> String? {
                CMFormatDescriptionGetExtension(description, extensionKey: key) as? String
            }
            if let primaries = text(kCMFormatDescriptionExtension_ColorPrimaries) {
                rows.append(.init(label: "Color primaries", value: colorName(primaries)))
            }
            let transfer = text(kCMFormatDescriptionExtension_TransferFunction)
            if let transfer { rows.append(.init(label: "Transfer", value: colorName(transfer))) }
            if let matrix = text(kCMFormatDescriptionExtension_YCbCrMatrix) {
                rows.append(.init(label: "Color matrix", value: colorName(matrix)))
            }
            if let depth = CMFormatDescriptionGetExtension(
                description, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int {
                rows.append(.init(label: "Bit depth", value: "\(depth)-bit"))
            }
            rows.append(.init(label: "HDR", value: hdrDescription(transfer: transfer, description: description,
                                                                subtype: subtype ?? 0)))
        }
        return .init(title: "Video", rows: rows)
    }

    private static func audioSection(_ track: AVAssetTrack) async -> MediaInfo.Section {
        var rows: [MediaInfo.Row] = []
        let descriptions = (try? await track.load(.formatDescriptions)) ?? []
        if let description = descriptions.first {
            rows.append(.init(label: "Codec", value: codecName(CMFormatDescriptionGetMediaSubType(description))))
            if let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
                if basic.mSampleRate > 0 {
                    rows.append(.init(label: "Sample rate", value: String(format: "%g kHz", basic.mSampleRate / 1000)))
                }
                if basic.mChannelsPerFrame > 0 {
                    rows.append(.init(label: "Channels", value: channelName(Int(basic.mChannelsPerFrame))))
                }
                if basic.mBitsPerChannel > 0 {
                    rows.append(.init(label: "Bit depth", value: "\(basic.mBitsPerChannel)-bit"))
                }
            }
        }
        if let rate = try? await track.load(.estimatedDataRate), rate > 0 {
            rows.append(.init(label: "Bitrate", value: bitrateText(Double(rate))))
        }
        if let language = try? await track.load(.languageCode), language != "und" {
            rows.append(.init(label: "Language", value: language))
        }
        return .init(title: "Audio", rows: rows)
    }

    private static func hdrDescription(transfer: String?, description: CMFormatDescription, subtype: FourCharCode) -> String {
        let atoms = CMFormatDescriptionGetExtension(
            description, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? [String: Any]
        let hasDolbyVision = ["dvcC", "dvvC", "dvwC"].contains { atoms?[$0] != nil }
            || fourCC(subtype).hasPrefix("dv")
        var parts: [String] = []
        if transfer == (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String) {
            parts.append("HDR10 (PQ)")
        } else if transfer == (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String) {
            parts.append("HLG")
        }
        if hasDolbyVision { parts.append("Dolby Vision") }
        return parts.isEmpty ? "No (SDR)" : parts.joined(separator: " + ")
    }

    // MARK: - Names

    private static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> UInt32($0)) & 0xff) }
        return String(bytes: bytes, encoding: .macOSRoman) ?? "????"
    }

    static func codecName(_ code: FourCharCode) -> String {
        let names: [String: String] = [
            "avc1": "H.264", "avc3": "H.264", "hvc1": "HEVC (H.265)", "hev1": "HEVC (H.265)",
            "dvh1": "Dolby Vision (HEVC)", "dvhe": "Dolby Vision (HEVC)", "av01": "AV1", "vp09": "VP9",
            "apch": "ProRes 422 HQ", "apcn": "ProRes 422", "apcs": "ProRes 422 LT", "apco": "ProRes 422 Proxy",
            "ap4h": "ProRes 4444", "ap4x": "ProRes 4444 XQ", "mp4v": "MPEG-4 Visual", "jpeg": "Motion JPEG",
            "mp4a": "AAC", "aac ": "AAC", "alac": "Apple Lossless (ALAC)", "ac-3": "Dolby Digital (AC-3)",
            "ec-3": "Dolby Digital Plus (E-AC-3)", "lpcm": "Linear PCM", "opus": "Opus", ".mp3": "MP3",
            "fLaC": "FLAC", "ulaw": "µ-law", "alaw": "A-law", "samr": "AMR"
        ]
        let code = fourCC(code)
        return names[code] ?? code.trimmingCharacters(in: .whitespaces)
    }

    private static func colorName(_ value: String) -> String {
        // Primaries, transfer and matrix share some of their names, so duplicates are fine.
        let pairs: [(String, String)] = [
            (kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String, "BT.709"),
            (kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String, "BT.2020"),
            (kCMFormatDescriptionColorPrimaries_P3_D65 as String, "Display P3"),
            (kCMFormatDescriptionColorPrimaries_SMPTE_C as String, "SMPTE-C"),
            (kCMFormatDescriptionColorPrimaries_EBU_3213 as String, "EBU 3213"),
            (kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String, "BT.709"),
            (kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String, "PQ (SMPTE ST 2084)"),
            (kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String, "HLG (BT.2100)"),
            (kCMFormatDescriptionTransferFunction_sRGB as String, "sRGB"),
            (kCMFormatDescriptionTransferFunction_Linear as String, "Linear"),
            (kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String, "BT.709"),
            (kCMFormatDescriptionYCbCrMatrix_ITU_R_2020 as String, "BT.2020"),
            (kCMFormatDescriptionYCbCrMatrix_ITU_R_601_4 as String, "BT.601")
        ]
        let names = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        return names[value] ?? value
    }

    private static func channelName(_ count: Int) -> String {
        switch count {
        case 1: return "Mono"
        case 2: return "Stereo"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return "\(count) channels"
        }
    }

    static func bitrateText(_ bitsPerSecond: Double) -> String {
        bitsPerSecond >= 1_000_000
            ? String(format: "%.1f Mbps", bitsPerSecond / 1_000_000)
            : String(format: "%.0f kbps", bitsPerSecond / 1000)
    }

    static func durationText(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let (h, m, s) = (total / 3600, total % 3600 / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// The container's name, using the brand in an MP4 or MOV's first bytes when there is one.
    static func containerName(of url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        let named: [String: String] = [
            "mp4": "MPEG-4 (.mp4)", "m4v": "MPEG-4 video (.m4v)", "mov": "QuickTime (.mov)", "m4a": "MPEG-4 audio (.m4a)",
            "mkv": "Matroska (.mkv)", "webm": "WebM (.webm)", "avi": "AVI (.avi)", "wav": "WAVE (.wav)",
            "aiff": "AIFF (.aiff)", "aif": "AIFF (.aif)", "caf": "Core Audio Format (.caf)", "mp3": "MP3 (.mp3)",
            "flac": "FLAC (.flac)", "ogg": "Ogg (.ogg)", "3gp": "3GPP (.3gp)", "ts": "MPEG transport stream (.ts)"
        ]
        var name = named[ext] ?? (UTType(filenameExtension: ext)?.localizedDescription ?? ext.uppercased())
        if let handle = try? FileHandle(forReadingFrom: url), let head = try? handle.read(upToCount: 12),
           head.count == 12, String(data: head[4..<8], encoding: .ascii) == "ftyp",
           let brand = String(data: head[8..<12], encoding: .ascii) {
            name += ", brand “\(brand.trimmingCharacters(in: .whitespaces))”"
        }
        return name
    }

    // MARK: - Converting

    /// Another container and, when needed, another encoding. A file whose streams the new container
    /// can hold is only re-wrapped, which is fast and loses nothing.
    static func convertVideo(_ url: URL, to format: VideoFormat, hevc: Bool = false,
                             control: JobControl, report: @escaping ProgressReport) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let video = try? await asset.loadTracks(withMediaType: .video), !video.isEmpty else {
            throw FileToolError("There is no video in \(url.lastPathComponent).")
        }
        let output = OutputName.beside(url, ext: format.rawValue)

        if !hevc, await canRewrap(asset) {
            do {
                try await export(asset, preset: AVAssetExportPresetPassthrough, type: format.fileType, to: output,
                                 control: control, report: report)
                return output
            } catch let error as FileToolError where error == .cancelled {
                throw error
            } catch {
                // Falls through to a full re-encode.
            }
        }
        let presets = hevc ? [AVAssetExportPresetHEVCHighestQuality] : [AVAssetExportPresetHighestQuality]
        try await exportTrying(asset, presets: presets, type: format.fileType, to: output, control: control, report: report)
        return output
    }

    private static func canRewrap(_ asset: AVURLAsset) async -> Bool {
        guard let tracks = try? await asset.load(.tracks) else { return false }
        let allowedVideo: Set<String> = ["avc1", "avc3", "hvc1", "hev1"]
        let allowedAudio: Set<String> = ["mp4a", "aac ", "ac-3", "ec-3", "alac"]
        for track in tracks {
            guard let description = (try? await track.load(.formatDescriptions))?.first else { return false }
            let code = fourCC(CMFormatDescriptionGetMediaSubType(description))
            switch track.mediaType {
            case .video: if !allowedVideo.contains(code) { return false }
            case .audio: if !allowedAudio.contains(code) { return false }
            default: break
            }
        }
        return true
    }

    static func compressVideo(_ url: URL, level: VideoCompression,
                              control: JobControl, report: @escaping ProgressReport) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let video = try? await asset.loadTracks(withMediaType: .video), !video.isEmpty else {
            throw FileToolError("There is no video in \(url.lastPathComponent).")
        }
        let isMov = url.pathExtension.lowercased() == "mov"
        let output = OutputName.beside(url, adding: "compressed", ext: isMov ? "mov" : "mp4")
        try await exportTrying(asset, presets: level.presets, type: isMov ? .mov : .mp4, to: output,
                               control: control, report: report)
        return output
    }

    /// The sound of a video or another audio file, as a file of its own.
    static func extractAudio(_ url: URL, as format: AudioFormat = .m4a,
                             control: JobControl, report: @escaping ProgressReport) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let audio = try? await asset.loadTracks(withMediaType: .audio), !audio.isEmpty else {
            throw FileToolError("There is no audio in \(url.lastPathComponent).")
        }
        let output = OutputName.beside(url, adding: format == .m4a ? "audio" : nil, ext: format.rawValue)
        try await writeAudio(asset, as: format, to: output, control: control, report: report)
        return output
    }

    static func convertAudio(_ url: URL, to format: AudioFormat,
                             control: JobControl, report: @escaping ProgressReport) async throws -> URL {
        let output = OutputName.beside(url, ext: format.rawValue)
        try await writeAudio(AVURLAsset(url: url), as: format, to: output, control: control, report: report)
        return output
    }

    private static func writeAudio(_ asset: AVURLAsset, as format: AudioFormat, to output: URL,
                                   control: JobControl, report: @escaping ProgressReport) async throws {
        if format == .m4a {
            try await export(asset, preset: AVAssetExportPresetAppleM4A, type: .m4a, to: output,
                             control: control, report: report)
        } else {
            try await writePCM(asset, as: format, to: output, control: control, report: report)
        }
    }

    // MARK: - Exporting

    private static func exportTrying(_ asset: AVAsset, presets: [String], type: AVFileType, to output: URL,
                                     control: JobControl, report: @escaping ProgressReport) async throws {
        var lastError: Error = FileToolError("This Mac can't export this file.")
        for preset in presets where AVAssetExportSession.exportPresets(compatibleWith: asset).contains(preset) {
            do {
                try await export(asset, preset: preset, type: type, to: output, control: control, report: report)
                return
            } catch let error as FileToolError where error == .cancelled {
                throw error
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func export(_ asset: AVAsset, preset: String, type: AVFileType, to output: URL,
                               control: JobControl, report: @escaping ProgressReport) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw FileToolError("This Mac can't export with “\(preset)”.")
        }
        try? FileManager.default.removeItem(at: output)
        session.outputURL = output
        session.outputFileType = type
        session.shouldOptimizeForNetworkUse = type == .mp4 || type == .m4v

        control.onCancel { session.cancelExport() }
        report(0)

        let poller = Task {
            while !Task.isCancelled {
                report(Double(session.progress))
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        poller.cancel()

        if control.isCancelled {
            try? FileManager.default.removeItem(at: output)
            throw FileToolError.cancelled
        }
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            throw FileToolError(session.error?.localizedDescription ?? "The export didn't finish.")
        }
        report(1)
    }

    private final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// Uncompressed audio, which the system exporter can't write. Reads and writes in step.
    private static func writePCM(_ asset: AVURLAsset, as format: AudioFormat, to output: URL,
                                 control: JobControl, report: @escaping ProgressReport) async throws {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let first = tracks.first else { throw FileToolError("There is no audio to convert.") }
        let duration = try await asset.load(.duration).seconds

        var rate = 44100.0, channels = 2
        if let description = (try? await first.load(.formatDescriptions))?.first,
           let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
            if basic.mSampleRate > 0 { rate = basic.mSampleRate }
            if basic.mChannelsPerFrame > 0 { channels = min(Int(basic.mChannelsPerFrame), 8) }
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: format == .aiff,
            AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: channels
        ]
        let fileType: AVFileType = format == .wav ? .wav : format == .aiff ? .aiff : .caf

        let reader = try AVAssetReader(asset: asset)
        let source = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: settings)
        guard reader.canAdd(source) else { throw FileToolError("Couldn't read the audio.") }
        reader.add(source)

        try? FileManager.default.removeItem(at: output)
        let writer = try AVAssetWriter(outputURL: output, fileType: fileType)
        let sink = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
        guard writer.canAdd(sink) else { throw FileToolError("Couldn't write the audio.") }
        writer.add(sink)

        guard reader.startReading() else { throw FileToolError(reader.error?.localizedDescription ?? "Couldn't read the audio.") }
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        control.onCancel {
            reader.cancelReading()
            writer.cancelWriting()
        }

        let queue = DispatchQueue(label: "cutout.audio.convert")
        let readerBox = Box(reader), writerBox = Box(writer), sinkBox = Box(sink), sourceBox = Box(source)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let finished = Box(false)
            sinkBox.value.requestMediaDataWhenReady(on: queue) {
                while sinkBox.value.isReadyForMoreMediaData, !finished.value {
                    if control.isCancelled { finished.value = true; sinkBox.value.markAsFinished(); continuation.resume(); return }
                    if let buffer = sourceBox.value.copyNextSampleBuffer() {
                        if duration > 0 {
                            report(min(CMSampleBufferGetPresentationTimeStamp(buffer).seconds / duration, 1))
                        }
                        if !sinkBox.value.append(buffer) { finished.value = true; continuation.resume(); return }
                    } else {
                        finished.value = true
                        sinkBox.value.markAsFinished()
                        continuation.resume()
                        return
                    }
                }
            }
        }

        if control.isCancelled {
            try? FileManager.default.removeItem(at: output)
            throw FileToolError.cancelled
        }
        guard readerBox.value.status != .failed else {
            try? FileManager.default.removeItem(at: output)
            throw FileToolError(readerBox.value.error?.localizedDescription ?? "Reading the audio failed.")
        }
        await writerBox.value.finishWriting()
        guard writerBox.value.status == .completed else {
            try? FileManager.default.removeItem(at: output)
            throw FileToolError(writerBox.value.error?.localizedDescription ?? "Writing the audio failed.")
        }
        report(1)
    }
}
