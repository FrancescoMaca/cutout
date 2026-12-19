//
//  LyricsTranslation.swift
//  Cutout
//
//  Lyrics translated by the translator built into macOS. It runs on the Mac: nothing is sent
//  anywhere, and the language packs are downloaded by the system, which asks first.
//

import SwiftUI
import AppKit
import NaturalLanguage
import Translation

enum LyricsTranslation {
    /// The translator arrived in macOS 15.
    static var isAvailable: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    static let languages: [(code: String, name: String)] = [
        ("en", "English"), ("it", "Italian"), ("es", "Spanish"), ("fr", "French"), ("de", "German"),
        ("pt", "Portuguese"), ("nl", "Dutch"), ("pl", "Polish"), ("ru", "Russian"), ("uk", "Ukrainian"),
        ("tr", "Turkish"), ("ar", "Arabic"), ("hi", "Hindi"), ("id", "Indonesian"), ("th", "Thai"),
        ("vi", "Vietnamese"), ("ja", "Japanese"), ("ko", "Korean"), ("zh-Hans", "Chinese (Simplified)"),
        ("zh-Hant", "Chinese (Traditional)")
    ]

    /// The language most of the words are in, or nil if it can't be told.
    static func language(of lines: [String]) -> NLLanguage? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(lines.joined(separator: "\n"))
        return recognizer.dominantLanguage
    }

    /// Whether the words are already in the language asked for.
    static func isSame(_ source: NLLanguage, as target: String) -> Bool {
        let wanted = Locale.Language(identifier: target)
        let sung = Locale.Language(identifier: source.rawValue)
        if wanted.languageCode == sung.languageCode {
            // Chinese comes in two scripts, which are not the same to read.
            return wanted.languageCode != "zh" || wanted.script == sung.script || sung.script == nil
        }
        return false
    }

    /// A line that came back as it went in has nothing to add.
    static func isUseful(_ translation: String, for line: String) -> Bool {
        func plain(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                .filter { $0.isLetter || $0.isNumber }
        }
        let shown = plain(translation)
        return !shown.isEmpty && shown != plain(line)
    }
}

/// Translates `lines` when asked to, and hands back the result by line number. It does nothing on
/// a Mac without the translator.
struct LyricsTranslationHost: ViewModifier {
    /// Identifies the song and language. Nil when there is nothing to translate.
    let key: String?
    let lines: [String]
    let target: String
    /// Changes when a language pack has finished downloading, to try again.
    let retry: Int
    let onDone: (String, [Int: String]) -> Void
    /// Called with the song's language when its pack still has to be downloaded.
    let onNeedsDownload: (String?) -> Void

    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.modifier(Host(key: key, lines: lines, target: target, retry: retry,
                                  onDone: onDone, onNeedsDownload: onNeedsDownload))
        } else {
            content
        }
    }

    @available(macOS 15.0, *)
    private struct Host: ViewModifier {
        let key: String?
        let lines: [String]
        let target: String
        let retry: Int
        let onDone: (String, [Int: String]) -> Void
        let onNeedsDownload: (String?) -> Void

        @State private var configuration: TranslationSession.Configuration?

        func body(content: Content) -> some View {
            content
                .task(id: "\(key ?? "")|\(retry)") {
                    configuration = nil
                    onNeedsDownload(nil)
                    guard key != nil, let source = LyricsTranslation.language(of: lines),
                          !LyricsTranslation.isSame(source, as: target) else { return }
                    // The system's download sheet would open over the island's window and dim all of
                    // it, so a pack that is missing is fetched from a window of its own instead.
                    let status = await LanguageAvailability().status(
                        from: Locale.Language(identifier: source.rawValue),
                        to: Locale.Language(identifier: target))
                    guard status == .installed else {
                        if status == .supported { onNeedsDownload(source.rawValue) }
                        return
                    }
                    // A moment so that the old request is let go of before the new one starts.
                    try? await Task.sleep(for: .milliseconds(50))
                    configuration = .init(source: Locale.Language(identifier: source.rawValue),
                                          target: Locale.Language(identifier: target))
                }
                .translationTask(configuration) { session in
                    guard let key else { return }
                    let requests = lines.enumerated()
                        .filter { !$0.element.trimmingCharacters(in: .whitespaces).isEmpty }
                        .map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
                    guard !requests.isEmpty,
                          let responses = try? await session.translations(from: requests) else { return }

                    var result: [Int: String] = [:]
                    for response in responses {
                        guard let id = response.clientIdentifier, let index = Int(id),
                              lines.indices.contains(index),
                              LyricsTranslation.isUseful(response.targetText, for: lines[index]) else { continue }
                        result[index] = response.targetText
                    }
                    onDone(key, result)
                }
        }
    }
}

/// A small window of its own for downloading a language pack, so that the system's sheet opens
/// on it and not over the island.
@MainActor
enum LyricsLanguageDownload {
    private static var current: NSWindow?

    static func present(source: String, target: String, onDone: @escaping () -> Void,
                        onCancel: @escaping () -> Void = {}) {
        // onDone is only called once the language is really installed.
        guard #available(macOS 15.0, *) else { onCancel(); return }
        current?.close()

        // Closing the window by hand counts as giving up, once.
        let outcome = Outcome(onDone: onDone, onCancel: onCancel)
        let view = DownloadView(source: Locale.Language(identifier: source),
                                target: Locale.Language(identifier: target)) { installed in
            outcome.finish(installed)
            current?.close()
            current = nil
        }
        let created = NSWindow(contentViewController: NSHostingController(rootView: view))
        created.title = "Translation Languages"
        created.styleMask = [.titled, .closable]
        created.isReleasedWhenClosed = false
        created.center()
        var observer: NSObjectProtocol?
        observer = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: created,
                                                          queue: .main) { _ in
            outcome.finish(false)
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }
        NSApp.activate(ignoringOtherApps: true)
        created.makeKeyAndOrderFront(nil)
        current = created
    }

    private final class Outcome {
        private var isDone = false
        private let onDone: () -> Void
        private let onCancel: () -> Void
        init(onDone: @escaping () -> Void, onCancel: @escaping () -> Void) {
            self.onDone = onDone
            self.onCancel = onCancel
        }
        func finish(_ installed: Bool) {
            guard !isDone else { return }
            isDone = true
            installed ? onDone() : onCancel()
        }
    }

    @available(macOS 15.0, *)
    private struct DownloadView: View {
        let source: Locale.Language
        let target: Locale.Language
        let onFinish: (Bool) -> Void

        @State private var configuration: TranslationSession.Configuration?

        var body: some View {
            // Roomy enough for the system's download sheet, which hangs from the top of it.
            VStack(spacing: 12) {
                Image(systemName: "translate")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Translating lyrics")
                    .font(.headline)
                Text("Cutout needs these languages on your Mac, once. This window closes when they are ready.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }
            .padding(.top, 150)
            .frame(width: 520, height: 400, alignment: .top)
            .task { configuration = .init(source: source, target: target) }
            .translationTask(configuration) { session in
                let finished: Bool
                do { try await session.prepareTranslation(); finished = true } catch { finished = false }
                // The system takes a moment to list a pack as installed after its sheet says Done.
                var installed = false
                if finished {
                    for _ in 0..<20 {
                        if await LanguageAvailability().status(from: source, to: target) == .installed {
                            installed = true
                            break
                        }
                        try? await Task.sleep(for: .milliseconds(300))
                    }
                }
                onFinish(installed)
            }
        }
    }
}
