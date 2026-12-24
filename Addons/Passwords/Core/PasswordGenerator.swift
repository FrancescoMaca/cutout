import Foundation

nonisolated struct PasswordRecipe: Equatable, Codable {
    var length = 24
    var uppercase = true
    var lowercase = true
    var digits = true
    var symbols = true
    var avoidLookAlikes = false

    static let lengthRange = 12...64
}

/// Random passwords from the system's cryptographic random source.
nonisolated enum PasswordGenerator {
    private static let lookAlikes: Set<Character> = ["0", "O", "o", "1", "l", "I", "|"]

    static func groups(for recipe: PasswordRecipe) -> [[Character]] {
        var sets: [String] = []
        if recipe.uppercase { sets.append("ABCDEFGHIJKLMNOPQRSTUVWXYZ") }
        if recipe.lowercase { sets.append("abcdefghijklmnopqrstuvwxyz") }
        if recipe.digits { sets.append("0123456789") }
        if recipe.symbols { sets.append("!@#$%^&*()-_=+[]{};:,.?") }
        if sets.isEmpty { sets.append("abcdefghijklmnopqrstuvwxyz") }
        return sets.map { set in
            set.filter { !recipe.avoidLookAlikes || !lookAlikes.contains($0) }.map { $0 }
        }
    }

    static func generate(_ recipe: PasswordRecipe) -> String {
        var generator = SystemRandomNumberGenerator()
        let groups = groups(for: recipe)
        let alphabet = groups.flatMap { $0 }
        let length = min(max(recipe.length, PasswordRecipe.lengthRange.lowerBound), PasswordRecipe.lengthRange.upperBound)
        // Draw the whole password again until every chosen kind appears. Forcing characters
        // into place instead would make some passwords more likely than others.
        while true {
            let candidate = (0..<length).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &generator)] }
            if groups.allSatisfy({ group in candidate.contains { group.contains($0) } }) {
                return String(candidate)
            }
        }
    }

    /// Approximate strength in bits of a generated password.
    static func entropy(_ recipe: PasswordRecipe) -> Int {
        let size = groups(for: recipe).reduce(0) { $0 + $1.count }
        return Int((Double(recipe.length) * log2(Double(size))).rounded(.down))
    }

    /// Why a master password isn't acceptable, or nil if it is.
    static func masterPasswordProblem(_ password: String) -> String? {
        if password.count < 12 { return "Use at least 12 characters. A few unrelated words work well." }
        if Set(password).count < 5 { return "Use more variety than that." }
        if password.allSatisfy(\.isNumber) { return "Don't use only numbers." }
        return nil
    }
}
