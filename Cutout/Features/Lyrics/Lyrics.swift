//
//  Lyrics.swift
//  Cutout
//

import Foundation

nonisolated struct LyricLine: Equatable, Codable, Sendable {
    /// When the line starts, in seconds into the song.
    let time: Double
    /// Empty for a stretch without singing.
    let text: String
}

/// A stretch of a song without singing, in seconds.
nonisolated struct LyricPause: Equatable, Sendable {
    let start: Double
    let end: Double

    /// From 0 to 1.
    func progress(at time: Double) -> Double {
        guard end > start else { return 1 }
        return min(max((time - start) / (end - start), 0), 1)
    }
}

nonisolated enum Lyrics: Equatable, Codable, Sendable {
    /// Lines that follow the song.
    case timed([LyricLine])
    /// Words only, with no timing.
    case plain([String])
    case instrumental

    /// A line lights up slightly early, which reads as on time.
    static let lead = 0.25
    /// Anything shorter is a breath between lines, and the last words stay lit through it.
    private static let shortestBreak = 4.0

    /// Tidies up the stretches without singing, which files mark with empty lines. Each long one,
    /// the intro included, is left as a single empty line. Short ones are dropped.
    static func markingBreaks(_ lines: [LyricLine], songLength: Double) -> [LyricLine] {
        var marked: [LyricLine] = []

        for (index, line) in lines.enumerated() {
            guard isSilence(line.text) else {
                marked.append(line)
                continue
            }
            if let last = marked.last, last.text.isEmpty { continue }

            let end = lines[(index + 1)...].first { !isSilence($0.text) }?.time ?? songLength
            if end - line.time >= shortestBreak {
                marked.append(LyricLine(time: line.time, text: ""))
            }
        }

        if let first = marked.first, !first.text.isEmpty, first.time >= shortestBreak {
            marked.insert(LyricLine(time: 0, text: ""), at: 0)
        }
        return marked
    }

    private static func isSilence(_ text: String) -> Bool {
        text.allSatisfy { "♪♫♬ ".contains($0) }
    }

    /// The break an empty line stands for. It lasts until the next line, or the end of the song.
    static func pause(at index: Int, in lines: [LyricLine], songLength: Double) -> LyricPause? {
        guard lines.indices.contains(index), lines[index].text.isEmpty else { return nil }
        let end = lines.indices.contains(index + 1) ? lines[index + 1].time : songLength
        return end > lines[index].time ? LyricPause(start: lines[index].time, end: end) : nil
    }

    /// Reads the LRC format: "[01:23.45] words". A line can carry more than one time.
    static func parseTimed(_ source: String) -> [LyricLine] {
        var lines: [LyricLine] = []
        var offset = 0.0

        for raw in source.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw.trimmingCharacters(in: .whitespaces))
            var times: [Double] = []

            while rest.first == "[", let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                if let time = seconds(tag) {
                    times.append(time)
                } else if tag.lowercased().hasPrefix("offset:"),
                          let milliseconds = Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces)) {
                    offset = milliseconds / 1000
                }
                rest = rest[rest.index(after: close)...].drop { $0 == " " }
            }

            // Some files also time each word, which isn't used here.
            let text = String(rest)
                .replacingOccurrences(of: #"<\d+:\d+(\.\d+)?>"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            lines += times.map { LyricLine(time: $0, text: text) }
        }

        // A positive offset means the words should show sooner.
        return lines
            .map { LyricLine(time: max(0, $0.time - offset), text: $0.text) }
            .sorted { $0.time < $1.time }
    }

    private static func seconds(_ tag: Substring) -> Double? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let minutes = Int(parts[0]), let seconds = Double(parts[1]),
              minutes >= 0, seconds >= 0 else { return nil }
        return Double(minutes) * 60 + seconds
    }

    /// The line being sung, or nil before the first one.
    ///
    /// The song position gets corrected now and then, sometimes backwards by a little. That must not
    /// flick the highlight between two lines, so `held` only gives way backwards after a real rewind.
    static func lineIndex(at time: Double, in lines: [LyricLine], holding held: Int?) -> Int? {
        let found = lines.lastIndex { $0.time <= time }
        if let held, lines.indices.contains(held), (found ?? -1) < held, lines[held].time - time < 1.5 {
            return held
        }
        return found
    }
}
