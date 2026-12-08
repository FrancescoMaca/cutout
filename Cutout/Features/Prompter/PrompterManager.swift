import AppKit
import Combine

struct PromptLine: Identifiable, Equatable {
    let id: Int
    let text: String
    /// True for the first line after a blank line, which gets extra space above it.
    let startsParagraph: Bool
}

/// Holds the pasted script and the reading position.
@MainActor
final class PrompterManager: ObservableObject {
    static let speedRange = 80...260
    static let fontRange = 16.0...40.0

    @Published var text: String {
        didSet {
            guard text != oldValue else { return }
            lines = Self.split(text)
            currentIndex = 0
            UserDefaults.standard.set(text, forKey: "prompterText")
        }
    }
    @Published private(set) var lines: [PromptLine]
    @Published var currentIndex = 0
    /// True on the reading page, false on the editor.
    @Published var isReading = false
    @Published var isPlaying = false

    /// Auto-scroll speed in words per minute.
    @Published var wordsPerMinute: Int {
        didSet { UserDefaults.standard.set(wordsPerMinute, forKey: "prompterSpeed") }
    }
    @Published var fontSize: Double {
        didSet { UserDefaults.standard.set(fontSize, forKey: "prompterFontSize") }
    }

    var hasText: Bool { !lines.isEmpty }

    init() {
        let saved = UserDefaults.standard.string(forKey: "prompterText") ?? ""
        text = saved
        lines = Self.split(saved)
        wordsPerMinute = UserDefaults.standard.object(forKey: "prompterSpeed") as? Int ?? 140
        fontSize = UserDefaults.standard.object(forKey: "prompterFontSize") as? Double ?? 24
    }

    /// Replaces the script with whatever text is on the clipboard.
    func pasteFromClipboard() {
        if let pasted = NSPasteboard.general.string(forType: .string) {
            text = pasted
        }
    }

    func startReading() {
        guard hasText else { return }
        currentIndex = min(currentIndex, lines.count - 1)
        isReading = true
    }

    func stopReading() {
        isPlaying = false
        isReading = false
    }

    func togglePlay() {
        // Playing from the last line starts over.
        if !isPlaying && currentIndex >= lines.count - 1 { currentIndex = 0 }
        isPlaying.toggle()
    }

    func changeSpeed(by amount: Int) {
        wordsPerMinute = min(max(wordsPerMinute + amount, Self.speedRange.lowerBound), Self.speedRange.upperBound)
    }

    func changeFontSize(by amount: Double) {
        fontSize = min(max(fontSize + amount, Self.fontRange.lowerBound), Self.fontRange.upperBound)
    }

    /// How long auto-scroll stays on a line.
    func duration(ofLine index: Int) -> Double {
        guard lines.indices.contains(index) else { return 1 }
        let words = lines[index].text.split(whereSeparator: \.isWhitespace).count
        return max(Double(words) / Double(wordsPerMinute) * 60, 0.9)
    }

    /// Breaks text into sentences, and long sentences into shorter pieces, so each line is easy to follow.
    static func split(_ text: String, limit: Int = 90) -> [PromptLine] {
        var lines: [PromptLine] = []
        var afterBlank = false

        func add(_ piece: String) {
            lines.append(PromptLine(id: lines.count, text: piece, startsParagraph: afterBlank && !lines.isEmpty))
            afterBlank = false
        }

        for paragraph in text.components(separatedBy: .newlines) {
            if paragraph.trimmingCharacters(in: .whitespaces).isEmpty {
                afterBlank = true
                continue
            }

            var sentences: [String] = []
            paragraph.enumerateSubstrings(in: paragraph.startIndex..<paragraph.endIndex, options: .bySentences) { part, _, _, _ in
                if let part { sentences.append(part) }
            }
            if sentences.isEmpty { sentences = [paragraph] }

            for sentence in sentences {
                var current = ""
                for word in sentence.split(whereSeparator: \.isWhitespace) {
                    if !current.isEmpty && current.count + word.count + 1 > limit {
                        add(current)
                        current = ""
                    }
                    current += current.isEmpty ? String(word) : " " + word

                    // A comma past the halfway mark is a natural place to break.
                    if current.count > limit / 2 && (word.hasSuffix(",") || word.hasSuffix(";")) {
                        add(current)
                        current = ""
                    }
                }
                if !current.isEmpty { add(current) }
            }
        }

        return lines
    }
}
