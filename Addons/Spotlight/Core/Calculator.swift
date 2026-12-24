//
//  Calculator.swift
//  Cutout
//
//  Turns typed maths into numbers: "sqrt(10)+4^5", "2(3+4)", "sin(30deg)", "5!", "20% ...". A name
//  that isn't a function or a constant is a variable, which EquationSolver can solve for.
//

import Foundation

nonisolated enum CalcError: Error { case syntax, unknown, domain }

nonisolated indirect enum CalcExpr {
    case number(Double)
    case variable(String)
    case negate(CalcExpr)
    /// + - * / ^ and m for mod.
    case binary(Character, CalcExpr, CalcExpr)
    case factorial(CalcExpr)
    case call(String, [CalcExpr])

    var variables: Set<String> {
        switch self {
        case .number: return []
        case .variable(let name): return [name]
        case .negate(let inner), .factorial(let inner): return inner.variables
        case .binary(_, let a, let b): return a.variables.union(b.variables)
        case .call(_, let args): return args.reduce(into: Set<String>()) { $0.formUnion($1.variables) }
        }
    }

    func evaluate(_ env: [String: Double] = [:]) throws -> Double {
        switch self {
        case .number(let value): return value
        case .variable(let name):
            guard let value = env[name] else { throw CalcError.unknown }
            return value
        case .negate(let inner): return -(try inner.evaluate(env))
        case .factorial(let inner): return try CalcMath.factorial(try inner.evaluate(env))
        case .binary(let op, let a, let b):
            let x = try a.evaluate(env), y = try b.evaluate(env)
            switch op {
            case "+": return x + y
            case "-": return x - y
            case "*": return x * y
            case "/":
                guard y != 0 else { throw CalcError.domain }
                return x / y
            case "m":
                guard y != 0 else { throw CalcError.domain }
                let r = x.truncatingRemainder(dividingBy: y)
                // The remainder takes the divisor's sign, as in maths.
                return (r != 0 && (r < 0) != (y < 0)) ? r + y : r
            case "^": return CalcMath.power(x, y)
            default: throw CalcError.syntax
            }
        case .call(let name, let args):
            return try CalcMath.call(name, try args.map { try $0.evaluate(env) })
        }
    }
}

nonisolated enum CalcMath {
    static let constants: [String: Double] = ["pi": Double.pi, "tau": 2 * Double.pi, "e": M_E]

    static let functionArity: [String: ClosedRange<Int>] = [
        "sqrt": 1...1, "cbrt": 1...1, "abs": 1...1, "sin": 1...1, "cos": 1...1, "tan": 1...1,
        "asin": 1...1, "acos": 1...1, "atan": 1...1, "sinh": 1...1, "cosh": 1...1, "tanh": 1...1,
        "ln": 1...1, "log": 1...2, "log10": 1...1, "log2": 1...1, "exp": 1...1, "floor": 1...1,
        "ceil": 1...1, "round": 1...1, "trunc": 1...1, "sign": 1...1, "fact": 1...1,
        "pow": 2...2, "atan2": 2...2, "hypot": 2...2, "root": 2...2, "mod": 2...2,
        "ncr": 2...2, "npr": 2...2, "gcd": 2...2, "lcm": 2...2, "min": 1...20, "max": 1...20
    ]

    static func power(_ x: Double, _ y: Double) -> Double {
        // A negative number to a fraction with an odd denominator, such as (-8)^(1/3), has a real root.
        if x < 0, y != y.rounded(), let (n, d) = CalcFormat.fraction(y, maxDenominator: 99), d % 2 == 1 {
            let root = pow(-x, y)
            return n % 2 == 0 ? root : -root
        }
        return pow(x, y)
    }

    static func factorial(_ x: Double) throws -> Double {
        guard x >= 0, x <= 170 else { throw CalcError.domain }
        if x == x.rounded() {
            var result = 1.0
            if x >= 2 { for k in 2...Int(x) { result *= Double(k) } }
            return result
        }
        return tgamma(x + 1)
    }

    static func call(_ name: String, _ a: [Double]) throws -> Double {
        guard let arity = functionArity[name], arity.contains(a.count) else { throw CalcError.syntax }
        let x = a[0]
        switch name {
        case "sqrt":
            guard x >= 0 else { throw CalcError.domain }
            return x.squareRoot()
        case "cbrt": return cbrt(x)
        case "abs": return abs(x)
        case "sin": return sin(x)
        case "cos": return cos(x)
        case "tan": return tan(x)
        case "asin":
            guard abs(x) <= 1 else { throw CalcError.domain }
            return asin(x)
        case "acos":
            guard abs(x) <= 1 else { throw CalcError.domain }
            return acos(x)
        case "atan": return atan(x)
        case "sinh": return sinh(x)
        case "cosh": return cosh(x)
        case "tanh": return tanh(x)
        case "ln":
            guard x > 0 else { throw CalcError.domain }
            return log(x)
        case "log10":
            guard x > 0 else { throw CalcError.domain }
            return log10(x)
        case "log2":
            guard x > 0 else { throw CalcError.domain }
            return log2(x)
        case "log":
            if a.count == 2 {
                guard a[0] > 0, a[0] != 1, a[1] > 0 else { throw CalcError.domain }
                return log(a[1]) / log(a[0])
            }
            guard x > 0 else { throw CalcError.domain }
            return log10(x)
        case "exp": return exp(x)
        case "floor": return floor(x)
        case "ceil": return ceil(x)
        case "round": return x.rounded(.toNearestOrAwayFromZero)
        case "trunc": return trunc(x)
        case "sign": return x > 0 ? 1 : (x < 0 ? -1 : 0)
        case "fact": return try factorial(x)
        case "pow": return power(a[0], a[1])
        case "atan2": return atan2(a[0], a[1])
        case "hypot": return hypot(a[0], a[1])
        case "root":
            guard a[0] != 0 else { throw CalcError.domain }
            return power(a[1], 1 / a[0])
        case "mod":
            guard a[1] != 0 else { throw CalcError.domain }
            return try CalcExpr.binary("m", .number(a[0]), .number(a[1])).evaluate()
        case "ncr", "npr":
            guard a[0] >= a[1], a[1] >= 0, a[0] <= 170, a[0] == a[0].rounded(), a[1] == a[1].rounded() else { throw CalcError.domain }
            let permutations = try factorial(a[0]) / factorial(a[0] - a[1])
            return name == "npr" ? permutations : (permutations / (try factorial(a[1]))).rounded()
        case "gcd", "lcm":
            guard a[0] == a[0].rounded(), a[1] == a[1].rounded(), abs(a[0]) < 1e15, abs(a[1]) < 1e15 else { throw CalcError.domain }
            var (p, q) = (abs(Int64(a[0])), abs(Int64(a[1])))
            let (p0, q0) = (p, q)
            while q != 0 { (p, q) = (q, p % q) }
            return name == "gcd" ? Double(p) : (p == 0 ? 0 : Double(p0 / p * q0))
        case "min": return a.min() ?? x
        case "max": return a.max() ?? x
        default: throw CalcError.syntax
        }
    }
}

// MARK: - Reading

nonisolated enum CalcToken: Equatable {
    case number(Double), ident(String), op(Character), open, close, comma
}

nonisolated enum CalcParser {
    /// Writing from other places: × ÷ − √ π and small powers.
    static func normalize(_ text: String) -> String {
        var s = text
        for (from, to) in [("×", "*"), ("·", "*"), ("÷", "/"), ("−", "-"), ("–", "-"), ("√", " sqrt "), ("π", " pi "),
                           ("²", "^2"), ("³", "^3"), ("°", " deg "), ("**", "^")] {
            s = s.replacingOccurrences(of: from, with: to)
        }
        return s
    }

    static func tokenize(_ text: String) -> [CalcToken]? {
        let chars = Array(text)
        var tokens: [CalcToken] = []
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            if c.isNumber && c.isASCII || c == "." {
                var j = i
                var seenDot = false
                while j < chars.count, chars[j].isASCII, chars[j].isNumber || (chars[j] == "." && !seenDot) {
                    if chars[j] == "." { seenDot = true }
                    j += 1
                }
                // 2e3 is 2000, but 2e on its own is 2 times e.
                if j < chars.count, chars[j] == "e" || chars[j] == "E" {
                    var k = j + 1
                    if k < chars.count, chars[k] == "+" || chars[k] == "-" { k += 1 }
                    if k < chars.count, chars[k].isASCII, chars[k].isNumber {
                        while k < chars.count, chars[k].isASCII, chars[k].isNumber { k += 1 }
                        j = k
                    }
                }
                guard let value = Double(String(chars[i..<j])) else { return nil }
                tokens.append(.number(value))
                i = j
            } else if c.isLetter {
                var j = i
                while j < chars.count, chars[j].isLetter { j += 1 }
                // log2 and log10 are single names.
                var k = j
                while k < chars.count, chars[k].isASCII, chars[k].isNumber { k += 1 }
                if k > j, CalcMath.functionArity[String(chars[i..<k]).lowercased()] != nil { j = k }
                tokens.append(.ident(String(chars[i..<j])))
                i = j
            } else if "+-*/^%!".contains(c) {
                tokens.append(.op(c)); i += 1
            } else if c == "(" { tokens.append(.open); i += 1 }
            else if c == ")" { tokens.append(.close); i += 1 }
            else if c == "," { tokens.append(.comma); i += 1 }
            else { return nil }
        }
        return tokens
    }

    static func parse(_ text: String) -> CalcExpr? {
        guard let tokens = tokenize(normalize(text)), !tokens.isEmpty else { return nil }
        var parser = Parser(tokens: tokens)
        return try? parser.parse()
    }

    /// Whether this reads as maths rather than a word: it has an operator, brackets or a function.
    static func looksLikeMaths(_ text: String) -> Bool {
        guard let tokens = tokenize(normalize(text)) else { return false }
        let hasOperator = tokens.contains { token in
            switch token {
            case .op, .open: return true
            case .ident(let name): return CalcMath.functionArity[name.lowercased()] != nil
            default: return false
            }
        }
        let hasNumber = tokens.contains { if case .number = $0 { return true }; return false }
        return hasOperator && hasNumber
    }

    private struct Parser {
        let tokens: [CalcToken]
        var i = 0
        var depth = 0

        init(tokens: [CalcToken]) { self.tokens = tokens }

        func peek() -> CalcToken? { i < tokens.count ? tokens[i] : nil }

        mutating func parse() throws -> CalcExpr {
            let expression = try expression()
            guard i == tokens.count else { throw CalcError.syntax }
            return expression
        }

        mutating func expression() throws -> CalcExpr {
            depth += 1
            defer { depth -= 1 }
            guard depth < 60 else { throw CalcError.syntax }
            var left = try term()
            while case .op(let c)? = peek(), c == "+" || c == "-" {
                i += 1
                left = .binary(c, left, try term())
            }
            return left
        }

        func startsOperand() -> Bool {
            switch peek() {
            case .number?, .open?: return true
            case .ident(let name)?: return name.lowercased() != "mod" && name.lowercased() != "deg"
            default: return false
            }
        }

        mutating func term() throws -> CalcExpr {
            var left = try unary()
            while true {
                if case .op(let c)? = peek(), c == "*" || c == "/" {
                    i += 1
                    left = .binary(c, left, try unary())
                } else if case .ident(let name)? = peek(), name.lowercased() == "mod" {
                    i += 1
                    left = .binary("m", left, try unary())
                } else if startsOperand() {
                    // Next to each other means multiplied: 5x, 2(3+4), (a)(b).
                    left = .binary("*", left, try unary())
                } else { break }
            }
            return left
        }

        mutating func unary() throws -> CalcExpr {
            if case .op(let c)? = peek(), c == "-" || c == "+" {
                i += 1
                let inner = try unary()
                return c == "-" ? .negate(inner) : inner
            }
            return try power()
        }

        mutating func power() throws -> CalcExpr {
            let base = try postfix()
            if case .op("^")? = peek() {
                i += 1
                // The exponent can be negative, and a tower of them reads from the right.
                return .binary("^", base, try unary())
            }
            return base
        }

        mutating func postfix() throws -> CalcExpr {
            var value = try primary()
            while true {
                if case .op("!")? = peek() { i += 1; value = .factorial(value) }
                else if case .op("%")? = peek() { i += 1; value = .binary("/", value, .number(100)) }
                else if case .ident(let name)? = peek(), name.lowercased() == "deg" {
                    i += 1
                    value = .binary("*", value, .number(Double.pi / 180))
                } else { break }
            }
            return value
        }

        mutating func primary() throws -> CalcExpr {
            guard let token = peek() else { throw CalcError.syntax }
            i += 1
            switch token {
            case .number(let value): return .number(value)
            case .open:
                let inner = try expression()
                guard case .close? = peek() else { throw CalcError.syntax }
                i += 1
                return inner
            case .ident(let name): return try identifier(name)
            default: throw CalcError.syntax
            }
        }

        mutating func arguments() throws -> [CalcExpr] {
            guard case .open? = peek() else { throw CalcError.syntax }
            i += 1
            var args: [CalcExpr] = []
            if case .close? = peek() { i += 1; return args }
            while true {
                args.append(try expression())
                if case .comma? = peek() { i += 1; continue }
                guard case .close? = peek() else { throw CalcError.syntax }
                i += 1
                return args
            }
        }

        mutating func identifier(_ name: String) throws -> CalcExpr {
            let lower = name.lowercased()
            if CalcMath.functionArity[lower] != nil {
                if case .open? = peek() { return .call(lower, try arguments()) }
                // sqrt 9 and sin x, without brackets.
                return .call(lower, [try power()])
            }
            if let value = CalcMath.constants[lower], name.count > 1 || lower == "e" { return .number(value) }

            // A function name run into what follows it: sinx, sqrtx.
            for function in CalcMath.functionArity.keys.sorted(by: { $0.count > $1.count })
            where lower.hasPrefix(function) && lower.count > function.count && CalcMath.functionArity[function]?.contains(1) == true {
                return .call(function, [letters(String(name.dropFirst(function.count)))])
            }
            return letters(name)
        }

        /// A run of letters is a product of single-letter variables: xy is x times y. Pi and tau
        /// inside it count as themselves.
        func letters(_ name: String) -> CalcExpr {
            var parts: [CalcExpr] = []
            var rest = Substring(name)
            while !rest.isEmpty {
                let lower = rest.lowercased()
                if lower.hasPrefix("pi") { parts.append(.number(Double.pi)); rest = rest.dropFirst(2) }
                else if lower.hasPrefix("tau") { parts.append(.number(2 * Double.pi)); rest = rest.dropFirst(3) }
                else if rest.first == "e" || rest.first == "E" { parts.append(.number(M_E)); rest = rest.dropFirst() }
                else { parts.append(.variable(String(rest.first!))); rest = rest.dropFirst() }
            }
            return parts.dropFirst().reduce(parts[0]) { .binary("*", $0, $1) }
        }
    }
}

// MARK: - Showing numbers

nonisolated enum CalcFormat {
    /// What can be pasted back into a calculator.
    static func plain(_ x: Double) -> String {
        if x == 0 { return "0" }
        if x == x.rounded(), abs(x) < 1e15 { return String(Int64(x)) }
        return String(format: "%.12g", x)
    }

    /// The same, with powers of ten written out.
    static func display(_ x: Double) -> String {
        let text = plain(x)
        guard let range = text.range(of: "e") else { return text }
        let mantissa = text[text.startIndex..<range.lowerBound]
        var exponent = String(text[range.upperBound...])
        if exponent.hasPrefix("+") { exponent.removeFirst() }
        let negative = exponent.hasPrefix("-")
        let digits = exponent.drop(while: { $0 == "-" || $0 == "0" })
        return "\(mantissa)×10^\(negative ? "-" : "")\(digits.isEmpty ? "0" : String(digits))"
    }

    /// 0.75 as 3/4, when a small fraction is that number to many digits.
    static func fraction(_ x: Double, maxDenominator: Int = 1000) -> (Int, Int)? {
        // A whole number, give or take the last digits, isn't a fraction.
        guard x.isFinite, abs(x) < 1e9, abs(x - x.rounded()) > 1e-9 else { return nil }
        for d in 2...maxDenominator {
            let n = (x * Double(d)).rounded()
            if abs(x - n / Double(d)) < 1e-11 * max(1, abs(x)) { return (Int(n), d) }
        }
        return nil
    }

    static func fractionText(_ x: Double) -> String? {
        fraction(x).map { "\($0.0)/\($0.1)" }
    }
}
