//
//  GeminiTranslator.swift
//  Cutout
//
//  Lyrics translated by a Gemini model instead of the translator in macOS. It talks to any
//  OpenAI-compatible endpoint, which covers Google's own (".../v1beta/openai") and a local proxy
//  such as CLIProxyAPI. The lyrics are sent to that endpoint; nothing else is.
//

import SwiftUI
import Security

/// The API key lives in the Keychain, not in the preferences file.
nonisolated enum GeminiKeyStore {
    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.swondi.cutout.gemini",
         kSecAttrAccount as String: "apiKey"]
    }

    static func load() -> String {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    static func save(_ key: String) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { SecItemDelete(query as CFDictionary); return }
        let data = Data(trimmed.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecItemNotFound else { return }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "Cutout Gemini API key"
        SecItemAdd(item as CFDictionary, nil)
    }
}

nonisolated enum GeminiTranslator {
    static let defaultEndpoint = "http://127.0.0.1:8317/v1"
    static let defaultModel = "gemini-3-flash"

    enum Failure: Error { case noKey, badEndpoint, rejected(Int), unreadable }

    /// Translates the non-empty `lines` into `target` (a code such as "en"), keyed by line number.
    static func translate(lines: [String], target: String, endpoint: String, model: String) async throws -> [Int: String] {
        let key = GeminiKeyStore.load()
        guard !key.isEmpty else { throw Failure.noKey }
        var base = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base + "/chat/completions") else { throw Failure.badEndpoint }

        let wanted = Locale(identifier: "en").localizedString(forIdentifier: target) ?? target
        let numbered = lines.enumerated().filter { !$0.element.trimmingCharacters(in: .whitespaces).isEmpty }
        var result: [Int: String] = [:]
        // Long songs go in pieces, so that no answer is cut short.
        for start in stride(from: 0, to: numbered.count, by: 70) {
            let piece = Array(numbered[start..<min(start + 70, numbered.count)])
            let sent = try String(data: JSONEncoder().encode(piece.map(\.element)), encoding: .utf8) ?? "[]"
            let body: [String: Any] = [
                "model": model,
                "temperature": 0.2,
                "messages": [
                    ["role": "system", "content": "You translate song lyrics into \(wanted). You get a JSON array of lines. Reply with only a JSON array of strings: the same number of items, in the same order, each the translation of the line at that position. Keep the meaning and tone, keep lines short, and do not explain anything. If a line is already in \(wanted), repeat it unchanged."],
                    ["role": "user", "content": sent]
                ]
            ]
            var request = URLRequest(url: url, timeoutInterval: 60)
            request.httpMethod = "POST"
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (data, response) = try await URLSession.shared.data(for: request)
            if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
                throw Failure.rejected(status)
            }
            guard let translated = parse(data), translated.count == piece.count else { throw Failure.unreadable }
            for (item, text) in zip(piece, translated) { result[item.offset] = text }
        }
        return result
    }

    /// The model's answer: a JSON array of strings, possibly inside a code fence.
    private static func parse(_ data: Data) -> [String]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              var text = message["content"] as? String else { return nil }
        if let open = text.firstIndex(of: "["), let close = text.lastIndex(of: "]"), open < close {
            text = String(text[open...close])
        }
        return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String]
    }
}

/// Translates `lines` through Gemini when `key` is set, and hands back the result by line number.
struct GeminiTranslationHost: ViewModifier {
    let key: String?
    let lines: [String]
    let target: String
    let endpoint: String
    let model: String
    let onDone: (String, [Int: String]) -> Void

    func body(content: Content) -> some View {
        content.task(id: key) {
            guard let key, let source = LyricsTranslation.language(of: lines),
                  !LyricsTranslation.isSame(source, as: target) else { return }
            do {
                let translated = try await GeminiTranslator.translate(lines: lines, target: target, endpoint: endpoint, model: model)
                guard !Task.isCancelled else { return }
                onDone(key, translated.filter { LyricsTranslation.isUseful($0.value, for: lines[$0.key]) })
            } catch {
                NSLog("Cutout: Gemini translation failed: \(error)")
            }
        }
    }
}
