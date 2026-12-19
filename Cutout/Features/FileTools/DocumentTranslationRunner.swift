//
//  DocumentTranslationRunner.swift
//  Cutout
//
//  Translating a document with the translator built into macOS (15 and later). It runs on the Mac.
//  The system's session only lives inside a SwiftUI view in a window, so one is made off screen
//  and the whole document is translated while it is open.
//

import SwiftUI
import AppKit
import NaturalLanguage
import Translation

@available(macOS 15.0, *)
@MainActor
enum DocumentTranslationRunner {
    static func translate(_ url: URL, to language: (code: String, name: String),
                          control: JobControl, report: @escaping ProgressReport) async throws -> URL {
        let text = try await DocumentTools.extractText(from: url)
        let sample = text.components(separatedBy: "\n").filter { !$0.isEmpty }.prefix(80).map { $0 }
        guard let source = LyricsTranslation.language(of: sample) else {
            throw FileToolError("Couldn't tell which language \(url.lastPathComponent) is in.")
        }
        if LyricsTranslation.isSame(source, as: language.code) {
            throw FileToolError("\(url.lastPathComponent) is already in \(language.name).")
        }
        let from = Locale.Language(identifier: source.rawValue)
        let to = Locale.Language(identifier: language.code)

        switch await LanguageAvailability().status(from: from, to: to) {
        case .installed: break
        case .supported:
            // The system asks before downloading a language, in a window of its own.
            guard await downloadPack(from: from, to: to) else {
                throw FileToolError("The \(language.name) language pack wasn't downloaded.")
            }
        default:
            throw FileToolError("macOS can't translate \(Locale.current.localizedString(forLanguageCode: source.rawValue) ?? source.rawValue) to \(language.name).")
        }
        return try await withHost(from: from, to: to) { translator in
            try await DocumentTools.translateDocument(url, languageName: language.name, translator: translator,
                                                      control: control, report: report)
        }
    }

    private static func downloadPack(from: Locale.Language, to: Locale.Language) async -> Bool {
        await withCheckedContinuation { continuation in
            LyricsLanguageDownload.present(source: from.minimalIdentifier, target: to.minimalIdentifier,
                                           onDone: { continuation.resume(returning: true) },
                                           onCancel: { continuation.resume(returning: false) })
        }
    }

    /// Runs `work` while a translation session is open.
    private static func withHost(from: Locale.Language, to: Locale.Language,
                                 work: @escaping (@escaping DocumentTools.Translator) async throws -> URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 10, height: 10),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.level = .normal

            let view = Host(source: from, target: to) { session in
                do {
                    let output = try await work { lines in
                        let requests = lines.enumerated().map {
                            TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
                        }
                        let responses = try await session.translations(from: requests)
                        var ordered = lines
                        for response in responses {
                            if let id = response.clientIdentifier, let index = Int(id), ordered.indices.contains(index) {
                                ordered[index] = response.targetText
                            }
                        }
                        return ordered
                    }
                    window.close()
                    continuation.resume(returning: output)
                } catch {
                    window.close()
                    continuation.resume(throwing: error)
                }
            }
            window.contentView = NSHostingView(rootView: view)
            window.orderFrontRegardless()
        }
    }

    private struct Host: View {
        let source: Locale.Language
        let target: Locale.Language
        let run: (TranslationSession) async -> Void
        @State private var configuration: TranslationSession.Configuration?

        var body: some View {
            Color.clear
                .task { configuration = .init(source: source, target: target) }
                .translationTask(configuration) { session in await run(session) }
        }
    }
}
