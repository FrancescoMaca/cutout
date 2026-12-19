//
//  NameMatch.swift
//  Cutout
//
//  How well a name fits what was typed. Higher is better, nil is no match at all. An exact name
//  wins, then names that start with it, then ones with a word that does, then ones that contain
//  it, then initials ("vsc" for Visual Studio Code), and last the letters in order.
//

import Foundation

nonisolated enum NameMatch {
    /// Lower case, without accents or the invisible marks some apps put in their names.
    static func fold(_ text: String) -> String {
        let visible = String(text.unicodeScalars.filter { $0.properties.generalCategory != .format })
        return visible.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func words(_ folded: String) -> [String] {
        folded.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// `name` is compared as it is, and also without a file extension when `isFile` is set.
    static func score(_ name: String, query: String, isFile: Bool = false) -> Int? {
        let wanted = fold(query)
        guard !wanted.isEmpty else { return nil }

        var best = score(folded: fold(name), wanted: wanted)
        if isFile {
            let bare = fold((name as NSString).deletingPathExtension)
            if bare != fold(name), let other = score(folded: bare, wanted: wanted) {
                // Without the extension the name is only a little less exact than a whole match.
                best = max(best ?? 0, other - 20)
            }
        }
        return best
    }

    private static func score(folded name: String, wanted: String) -> Int? {
        guard !name.isEmpty else { return nil }
        let extra = max(0, name.count - wanted.count)
        let penalty = min(90, extra)

        if name == wanted { return 1000 }
        if name.hasPrefix(wanted) { return 800 - penalty }

        let nameWords = words(name)
        let wantedWords = words(wanted)
        if !wantedWords.isEmpty,
           wantedWords.allSatisfy({ w in nameWords.contains { $0.hasPrefix(w) } }) {
            return 600 - penalty
        }
        if name.contains(wanted) { return 400 - penalty }
        if !wantedWords.isEmpty, wantedWords.allSatisfy({ name.contains($0) }) { return 350 - penalty }

        let compact = wanted.filter { !$0.isWhitespace }
        if compact.count >= 2, wantedWords.count == 1 {
            let initials = String(nameWords.compactMap(\.first))
            if initials.hasPrefix(compact) { return 300 - penalty / 3 }
        }
        if compact.count >= 3, isSubsequence(compact, of: name) { return 100 - penalty / 3 }
        return nil
    }

    private static func isSubsequence(_ small: String, of big: String) -> Bool {
        var index = small.startIndex
        for character in big where index < small.endIndex && character == small[index] {
            index = small.index(after: index)
        }
        return index == small.endIndex
    }
}
