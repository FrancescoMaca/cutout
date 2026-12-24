//
//  SensitiveTextDetector.swift
//  Cutout
//
//  Guesses whether copied text holds something private. It is only a guess: it looks at the
//  shape of the text, so it misses some secrets and flags some harmless text. Nothing here
//  stores or sends anything.
//

import Foundation

nonisolated enum SensitiveKind: String, Equatable, Sendable {
    case socialSecurityNumber
    case cardNumber
    case privateKey
    case accessToken
    case password

    var title: String {
        switch self {
        case .socialSecurityNumber: return "Social Security number"
        case .cardNumber: return "Card number"
        case .privateKey: return "Private key"
        case .accessToken: return "Access token"
        case .password: return "Password"
        }
    }
}

nonisolated enum SensitiveTextDetector {
    /// Long documents are only looked through this far.
    private static let scanLimit = 100_000

    private static func regex(_ pattern: String) -> NSRegularExpression {
        // The patterns are fixed, so a mistake in one shows up the first time anything is copied.
        try! NSRegularExpression(pattern: pattern)
    }

    private static let socialSecurity = regex(#"(?<![\d-])(\d{3})[- ](\d{2})[- ](\d{4})(?![\d-])"#)
    private static let labelledSocialSecurity = regex(#"(?i)\b(?:ssn|social security(?: number)?)\b\D{0,12}(\d{9})(?!\d)"#)
    private static let cardCandidate = regex(#"(?<!\d)(?:\d[ -]?){13,19}(?!\d)"#)
    private static let privateKey = regex(#"-----BEGIN [A-Z0-9 ]*PRIVATE KEY(?: BLOCK)?-----"#)
    private static let token = regex(
        #"\bAKIA[0-9A-Z]{16}\b|\bgh[pousr]_[A-Za-z0-9]{36,}\b|\bsk-[A-Za-z0-9_-]{20,}|\bxox[abprs]-[A-Za-z0-9-]{10,}"#
        + #"|\bAIza[0-9A-Za-z_-]{35}\b|\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{5,}"#
        + #"|(?i:\bbearer)\s+[A-Za-z0-9._~+/=-]{20,}"#
    )
    private static let labelledSecret = regex(#"(?i)\b(?:secret|api[_ -]?key|access[_ -]?token|auth[_ -]?token)\b\s*[:=]\s*\S{6,}"#)
    private static let labelledPassword = regex(#"(?i)\b(?:password|passwd|passphrase|pwd|pass)\b\s*[:=]\s*\S{4,}"#)

    static func kinds(in text: String) -> [SensitiveKind] {
        let sample = text.count > scanLimit ? String(text.prefix(scanLimit)) : text
        let range = NSRange(sample.startIndex..., in: sample)
        var found: [SensitiveKind] = []

        if privateKey.firstMatch(in: sample, range: range) != nil {
            found.append(.privateKey)
        }
        if token.firstMatch(in: sample, range: range) != nil
            || labelledSecret.firstMatch(in: sample, range: range) != nil {
            found.append(.accessToken)
        }
        if labelledPassword.firstMatch(in: sample, range: range) != nil || looksLikePassword(sample) {
            found.append(.password)
        }
        if containsSocialSecurityNumber(sample, range: range) {
            found.append(.socialSecurityNumber)
        }
        if containsCardNumber(sample, range: range) {
            found.append(.cardNumber)
        }
        return found
    }

    // MARK: - Numbers

    private static func containsSocialSecurityNumber(_ text: String, range: NSRange) -> Bool {
        for match in socialSecurity.matches(in: text, range: range) {
            guard match.numberOfRanges == 4,
                  let area = Range(match.range(at: 1), in: text).flatMap({ Int(text[$0]) }),
                  let group = Range(match.range(at: 2), in: text).flatMap({ Int(text[$0]) }),
                  let serial = Range(match.range(at: 3), in: text).flatMap({ Int(text[$0]) }) else { continue }
            if isPlausibleSocialSecurityNumber(area: area, group: group, serial: serial) { return true }
        }
        for match in labelledSocialSecurity.matches(in: text, range: range) {
            guard let digits = Range(match.range(at: 1), in: text).map({ String(text[$0]) }), digits.count == 9,
                  let area = Int(digits.prefix(3)), let group = Int(digits.dropFirst(3).prefix(2)),
                  let serial = Int(digits.suffix(4)) else { continue }
            if isPlausibleSocialSecurityNumber(area: area, group: group, serial: serial) { return true }
        }
        return false
    }

    /// The numbers the Social Security Administration never issues are left out.
    private static func isPlausibleSocialSecurityNumber(area: Int, group: Int, serial: Int) -> Bool {
        area != 0 && area != 666 && area < 900 && group != 0 && serial != 0
    }

    private static func containsCardNumber(_ text: String, range: NSRange) -> Bool {
        for match in cardCandidate.matches(in: text, range: range) {
            guard let span = Range(match.range, in: text) else { continue }
            let digits = text[span].filter(\.isNumber)
            guard (13...19).contains(digits.count), Set(digits).count > 1, passesLuhn(digits) else { continue }
            return true
        }
        return false
    }

    private static func passesLuhn(_ digits: String) -> Bool {
        var sum = 0
        for (index, character) in digits.reversed().enumerated() {
            guard var value = character.wholeNumberValue else { return false }
            if index % 2 == 1 {
                value *= 2
                if value > 9 { value -= 9 }
            }
            sum += value
        }
        return sum % 10 == 0
    }

    // MARK: - A lone password

    /// One word with capitals, lower case, digits and a real symbol in it, the way a generated
    /// password looks. Code names and paths are left alone.
    private static func looksLikePassword(_ text: String) -> Bool {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (10...64).contains(word.count), !word.contains(where: \.isWhitespace),
              !word.contains("://"), !word.hasPrefix("/"), !word.hasPrefix("~") else { return false }

        let symbols = Set("!@#$%^&*()+={}[]|\\:;\"'<>,?/~`")
        var hasLower = false, hasUpper = false, hasDigit = false, hasSymbol = false
        for character in word {
            if character.isLowercase { hasLower = true }
            else if character.isUppercase { hasUpper = true }
            else if character.isNumber { hasDigit = true }
            else if symbols.contains(character) { hasSymbol = true }
        }
        return hasLower && hasUpper && hasDigit && hasSymbol
    }
}
