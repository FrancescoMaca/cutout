//
//  EquationSolver.swift
//  Cutout
//
//  What the search box does with maths: a plain sum gives its value, and an equation is solved.
//  "5x+32=49x^2, x=" gives x. Things such as "y=2x+1, x=3, y=" give y, and "x+y=10, x-y=2" gives
//  both. Polynomials are solved directly, anything else is searched for numerically.
//

import Foundation

nonisolated struct CalcLine: Equatable, Sendable {
    let title: String
    let detail: String
    /// What goes on the clipboard.
    let copy: String
    /// The unknown this line answers, like x or x₂. Nil for plain results.
    var symbol: String? = nil
}

nonisolated struct CalcAnswer: Equatable, Sendable {
    let lines: [CalcLine]
    /// What to write after a trailing "=", such as the x of "…, x=".
    let ghost: String?
}

nonisolated struct Complex: Equatable, Sendable {
    var re: Double
    var im: Double
    var isReal: Bool { abs(im) <= 1e-9 * max(1, abs(re)) }
}

nonisolated enum EquationSolver {
    static func answer(for raw: String, lenient: Bool) -> CalcAnswer? {
        var text = CalcParser.normalize(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 300 else { return nil }

        var trailingEquals = false
        if text.hasSuffix("="), text.filter({ $0 == "=" }).count == 1 {
            text.removeLast()
            text = text.trimmingCharacters(in: .whitespaces)
            trailingEquals = true
        }
        guard !text.isEmpty else { return nil }

        if !text.contains("=") { return evaluation(text, lenient: lenient, wantsGhost: trailingEquals) }
        return equations(text, lenient: lenient)
    }

    // MARK: - A sum

    private static func evaluation(_ text: String, lenient: Bool, wantsGhost: Bool) -> CalcAnswer? {
        guard statements(text).count == 1, lenient || CalcParser.looksLikeMaths(text),
              let expression = CalcParser.parse(text), expression.variables.isEmpty,
              let value = try? expression.evaluate(), value.isFinite else { return nil }
        let detail = CalcFormat.fractionText(value).map { "= \($0)" } ?? text
        return CalcAnswer(
            lines: [CalcLine(title: CalcFormat.display(value), detail: detail, copy: CalcFormat.plain(value))],
            ghost: wantsGhost ? CalcFormat.plain(value) : nil)
    }

    // MARK: - Equations

    private struct Equation {
        let lhs: CalcExpr
        let rhs: CalcExpr
        let text: String
        var difference: CalcExpr { .binary("-", lhs, rhs) }
    }

    private struct Solution {
        let name: String
        let values: [Complex]
        let note: String
    }

    /// Splits on commas and semicolons that aren't inside brackets.
    static func statements(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for c in text {
            if c == "(" { depth += 1 }
            if c == ")" { depth = max(0, depth - 1) }
            if (c == "," && depth == 0) || c == ";" {
                parts.append(current)
                current = ""
            } else { current.append(c) }
        }
        parts.append(current)
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func equations(_ text: String, lenient: Bool) -> CalcAnswer? {
        var list: [Equation] = []
        var target: String?

        for statement in statements(text) {
            guard let equals = statement.firstIndex(of: "=") else { return nil }
            let left = statement[statement.startIndex..<equals].trimmingCharacters(in: .whitespaces)
            let right = statement[statement.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            guard !right.contains("="), !left.isEmpty else { return nil }

            if right.isEmpty || right == "?" {
                // "x=" at the end: that is what to find.
                guard left.count == 1, left.first!.isLetter, target == nil else { return nil }
                target = left
                continue
            }
            guard let lhs = CalcParser.parse(left), let rhs = CalcParser.parse(right) else { return nil }
            list.append(Equation(lhs: lhs, rhs: rhs, text: statement))
        }
        guard !list.isEmpty || target != nil else { return nil }
        // Typed without a prefix, it has to look like maths and not like words with an equals sign.
        if !lenient {
            // A trailing "x=" says it is meant as maths.
            guard text.contains(where: { $0.isNumber }), target != nil || text.contains(where: { "+-*/^".contains($0) }) else { return nil }
        }

        // x=3 and the like are facts to put into the rest.
        var known: [String: Double] = [:]
        var pending = list
        var changed = true
        while changed {
            changed = false
            for (index, equation) in pending.enumerated() {
                if let (name, value) = definition(equation, known) {
                    known[name] = value
                    pending.remove(at: index)
                    changed = true
                    break
                }
            }
        }

        let unknowns = pending.reduce(into: Set<String>()) { $0.formUnion($1.difference.variables) }
            .subtracting(known.keys).sorted()

        var solutions: [Solution] = []
        if pending.isEmpty {
            guard let target, let value = known[target] else { return nil }
            solutions = [Solution(name: target, values: [Complex(re: value, im: 0)], note: "")]
        } else if pending.count == 1, unknowns.count == 1 {
            let equation = pending[0]
            guard let roots = solve(equation.difference, for: unknowns[0], known: known) else { return nil }
            solutions = [Solution(name: unknowns[0], values: roots.values, note: roots.note.isEmpty ? equation.text : roots.note)]
        } else if !unknowns.isEmpty {
            guard let system = solveLinear(pending.map(\.difference), unknowns: unknowns, known: known) else { return nil }
            solutions = system.map { Solution(name: $0.key, values: [Complex(re: $0.value, im: 0)], note: "") }
                .sorted { $0.name < $1.name }
        } else { return nil }

        if let target {
            let wanted = solutions.filter { $0.name == target }
            if !wanted.isEmpty { solutions = wanted }
            else if let value = known[target] {
                solutions = [Solution(name: target, values: [Complex(re: value, im: 0)], note: "")]
            } else { return nil }
        }

        var lines: [CalcLine] = []
        for solution in solutions {
            if solution.values.isEmpty {
                lines.append(CalcLine(title: "No solution", detail: solution.note, copy: ""))
                continue
            }
            let shown = Array(solution.values.prefix(6))
            for (index, value) in shown.enumerated() {
                var made = line(variable: solution.name, value: value, note: solution.note)
                made.symbol = shown.count > 1 ? solution.name + subscripted(index + 1) : solution.name
                lines.append(made)
            }
        }
        guard !lines.isEmpty else { return nil }

        // After a trailing "x=" the answer can be filled in.
        var ghost: String?
        if target != nil {
            let reals = solutions.flatMap(\.values).filter(\.isReal).map(\.re).sorted()
            if !reals.isEmpty { ghost = reals.prefix(4).map { CalcFormat.plain($0) }.joined(separator: " or ") }
        }
        return CalcAnswer(lines: lines, ghost: ghost)
    }

    /// "x = 3" or "3 = x", or "y = 2x" once x is known.
    private static func definition(_ equation: Equation, _ known: [String: Double]) -> (String, Double)? {
        let keys = Set(known.keys)
        if case .variable(let name) = equation.lhs, known[name] == nil, equation.rhs.variables.isSubset(of: keys),
           let value = try? equation.rhs.evaluate(known), value.isFinite { return (name, value) }
        if case .variable(let name) = equation.rhs, known[name] == nil, equation.lhs.variables.isSubset(of: keys),
           let value = try? equation.lhs.evaluate(known), value.isFinite { return (name, value) }
        return nil
    }

    private static func subscripted(_ n: Int) -> String {
        let digits = Array("₀₁₂₃₄₅₆₇₈₉")
        return String(String(n).compactMap { $0.wholeNumberValue }.map { digits[$0] })
    }

    private static func line(variable: String, value: Complex, note: String) -> CalcLine {
        if value.isReal {
            let detail = CalcFormat.fractionText(value.re).map { "= \($0)" } ?? note
            return CalcLine(title: "\(variable) = \(CalcFormat.display(value.re))", detail: detail,
                            copy: CalcFormat.plain(value.re))
        }
        let sign = value.im < 0 ? "-" : "+"
        let imaginary = abs(abs(value.im) - 1) < 1e-12 ? "i" : CalcFormat.plain(abs(value.im)) + "i"
        // With nothing real in it, just the imaginary part: i, -i, 2i.
        let text = abs(value.re) < 1e-12 ? (value.im < 0 ? "-" : "") + imaginary
            : "\(CalcFormat.plain(value.re)) \(sign) \(imaginary)"
        return CalcLine(title: "\(variable) = \(text)", detail: "complex", copy: text)
    }

    // MARK: - One unknown

    private static func solve(_ f: CalcExpr, for variable: String, known: [String: Double]) -> (values: [Complex], note: String)? {
        if let coefficients = polynomial(f, variable, known) {
            let trimmed = trim(coefficients)
            if trimmed.isEmpty { return ([], "true for every value") }
            if trimmed.count == 1 { return ([], "no value works") }
            return (polynomialRoots(trimmed), "")
        }
        // Anything else is looked for numerically.
        var env = known
        func value(_ x: Double) -> Double {
            env[variable] = x
            return (try? f.evaluate(env)) ?? .nan
        }
        let roots = realRoots(value)
        return (roots.map { Complex(re: $0, im: 0) }, roots.isEmpty ? "no real solution found" : "")
    }

    /// Coefficients lowest power first, or nil if it isn't a polynomial in the variable.
    static func polynomial(_ e: CalcExpr, _ v: String, _ env: [String: Double]) -> [Double]? {
        if !e.variables.contains(v) {
            guard let value = try? e.evaluate(env), value.isFinite else { return nil }
            return [value]
        }
        switch e {
        case .variable: return [0, 1]
        case .negate(let inner): return polynomial(inner, v, env).map { $0.map { -$0 } }
        case .binary(let op, let a, let b):
            if op == "^" {
                guard let base = polynomial(a, v, env), !b.variables.contains(v),
                      let n = try? b.evaluate(env), n == n.rounded(), n >= 0, n <= 24 else { return nil }
                var result = [1.0]
                for _ in 0..<Int(n) { result = multiply(result, base) }
                return result
            }
            guard let x = polynomial(a, v, env), let y = polynomial(b, v, env) else { return nil }
            switch op {
            case "+": return add(x, y, 1)
            case "-": return add(x, y, -1)
            case "*": return multiply(x, y)
            case "/":
                guard y.count == 1, y[0] != 0 else { return nil }
                return x.map { $0 / y[0] }
            default: return nil
            }
        default: return nil
        }
    }

    private static func add(_ a: [Double], _ b: [Double], _ sign: Double) -> [Double] {
        (0..<max(a.count, b.count)).map { (a.indices.contains($0) ? a[$0] : 0) + sign * (b.indices.contains($0) ? b[$0] : 0) }
    }

    private static func multiply(_ a: [Double], _ b: [Double]) -> [Double] {
        var out = Array(repeating: 0.0, count: a.count + b.count - 1)
        for (i, x) in a.enumerated() { for (j, y) in b.enumerated() { out[i + j] += x * y } }
        return out
    }

    /// Without the zeros at the high end, which are noise.
    private static func trim(_ c: [Double]) -> [Double] {
        let size = c.map(abs).max() ?? 0
        var out = c
        while let last = out.last, last == 0 || abs(last) <= 1e-12 * size { out.removeLast() }
        return out
    }

    static func polynomialRoots(_ c: [Double]) -> [Complex] {
        let degree = c.count - 1
        var roots: [Complex]
        if degree == 1 {
            roots = [Complex(re: -c[0] / c[1], im: 0)]
        } else if degree == 2 {
            let (a, b, k) = (c[2], c[1], c[0])
            let discriminant = b * b - 4 * a * k
            if abs(discriminant) <= 1e-12 * max(b * b, abs(4 * a * k)) {
                roots = [Complex(re: -b / (2 * a), im: 0)]
            } else if discriminant > 0 {
                // The form that doesn't lose digits when b is large.
                let q = -0.5 * (b + (b >= 0 ? 1 : -1) * discriminant.squareRoot())
                roots = [Complex(re: q / a, im: 0), Complex(re: k / q, im: 0)]
            } else {
                let s = (-discriminant).squareRoot() / (2 * abs(a))
                roots = [Complex(re: -b / (2 * a), im: s), Complex(re: -b / (2 * a), im: -s)]
            }
        } else {
            roots = durandKerner(c)
        }
        // Equal roots found twice count once. Real ones first, smallest first.
        var unique: [Complex] = []
        for root in roots where !unique.contains(where: { hypot($0.re - root.re, $0.im - root.im) < 1e-6 * max(1, hypot(root.re, root.im)) }) {
            unique.append(Complex(re: root.re, im: root.isReal ? 0 : root.im))
        }
        return unique.sorted {
            if $0.isReal != $1.isReal { return $0.isReal }
            return $0.re == $1.re ? $0.im < $1.im : $0.re < $1.re
        }
    }

    private static func durandKerner(_ c: [Double]) -> [Complex] {
        let n = c.count - 1
        let a = c.map { $0 / c[n] }
        // Roots sit within this radius, so that is where the search starts.
        let radius = 1 + (a.dropLast().map(abs).max() ?? 1)
        var re = (0..<n).map { radius * 0.5 * cos(2 * Double.pi * Double($0) / Double(n) + 0.4) }
        var im = (0..<n).map { radius * 0.5 * sin(2 * Double.pi * Double($0) / Double(n) + 0.4) }

        func value(_ x: Double, _ y: Double) -> (Double, Double) {
            var (pr, pi) = (1.0, 0.0)
            for k in stride(from: n - 1, through: 0, by: -1) {
                (pr, pi) = (pr * x - pi * y + a[k], pr * y + pi * x)
            }
            return (pr, pi)
        }
        for _ in 0..<2000 {
            var largest = 0.0
            for i in 0..<n {
                var (dr, di) = (1.0, 0.0)
                for j in 0..<n where j != i {
                    let (xr, xi) = (re[i] - re[j], im[i] - im[j])
                    (dr, di) = (dr * xr - di * xi, dr * xi + di * xr)
                }
                let (pr, pi) = value(re[i], im[i])
                let norm = dr * dr + di * di
                guard norm > 0 else { continue }
                let (qr, qi) = ((pr * dr + pi * di) / norm, (pi * dr - pr * di) / norm)
                re[i] -= qr
                im[i] -= qi
                largest = max(largest, hypot(qr, qi))
            }
            if largest < 1e-15 * radius { break }
        }
        return (0..<n).map { Complex(re: re[$0], im: im[$0]) }
    }

    /// Where a function crosses zero, searching close to zero first and then further out.
    static func realRoots(_ f: (Double) -> Double) -> [Double] {
        var points: [Double] = [0]
        var step = 1e-6
        // Close to zero the steps are small and farther out they grow, so that both are covered.
        for _ in 0...12 {
            for i in 0..<60 {
                let x = step * (1 + 9 * Double(i) / 60)
                points.append(x)
                points.append(-x)
            }
            step *= 10
        }
        var x = -100.0
        while x <= 100 { points.append(x); x += 0.05 }
        points.sort()

        var roots: [Double] = []
        func add(_ r: Double) {
            if !roots.contains(where: { abs($0 - r) <= 1e-9 * max(1, abs(r)) }) { roots.append(r) }
        }
        var previous = (x: points[0], y: f(points[0]))
        for p in points.dropFirst() {
            let y = f(p)
            defer { previous = (p, y) }
            guard y.isFinite, previous.y.isFinite else { continue }
            if y == 0 { add(p); continue }
            if previous.y == 0 || previous.y * y > 0 { continue }
            var (lo, hi, flo) = (previous.x, p, previous.y)
            for _ in 0..<100 {
                let mid = (lo + hi) / 2
                let fm = f(mid)
                if fm == 0 { lo = mid; hi = mid; break }
                if (fm < 0) == (flo < 0) { lo = mid; flo = fm } else { hi = mid }
            }
            let root = (lo + hi) / 2
            // Across a pole the value gets bigger, not smaller.
            if abs(f(root)) <= min(abs(previous.y), abs(y)) { add(root) }
        }
        return roots.sorted { abs($0) == abs($1) ? $0 < $1 : abs($0) < abs($1) }
    }

    // MARK: - Several unknowns

    private struct Linear {
        var coefficients: [String: Double] = [:]
        var constant = 0.0
        var isConstant: Bool { coefficients.values.allSatisfy { $0 == 0 } }
    }

    private static func linear(_ e: CalcExpr, _ known: [String: Double]) -> Linear? {
        switch e {
        case .number(let v): return Linear(constant: v)
        case .variable(let name):
            if let value = known[name] { return Linear(constant: value) }
            return Linear(coefficients: [name: 1])
        case .negate(let inner):
            guard let l = linear(inner, known) else { return nil }
            return scaled(l, -1)
        case .binary(let op, let a, let b):
            guard let x = linear(a, known), let y = linear(b, known) else { return nil }
            switch op {
            case "+", "-":
                let sign = op == "+" ? 1.0 : -1.0
                var out = x
                for (k, v) in y.coefficients { out.coefficients[k, default: 0] += sign * v }
                out.constant += sign * y.constant
                return out
            case "*":
                if x.isConstant { return scaled(y, x.constant) }
                if y.isConstant { return scaled(x, y.constant) }
                return nil
            case "/":
                guard y.isConstant, y.constant != 0 else { return nil }
                return scaled(x, 1 / y.constant)
            default:
                guard x.isConstant, y.isConstant, let v = try? e.evaluate(known), v.isFinite else { return nil }
                return Linear(constant: v)
            }
        default:
            guard e.variables.isSubset(of: Set(known.keys)), let v = try? e.evaluate(known), v.isFinite else { return nil }
            return Linear(constant: v)
        }
    }

    private static func scaled(_ l: Linear, _ k: Double) -> Linear {
        Linear(coefficients: l.coefficients.mapValues { $0 * k }, constant: l.constant * k)
    }

    private static func solveLinear(_ equations: [CalcExpr], unknowns: [String], known: [String: Double]) -> [String: Double]? {
        let n = unknowns.count
        guard n >= 1, equations.count >= n else { return nil }
        var rows: [[Double]] = []
        for equation in equations {
            guard let l = linear(equation, known) else { return nil }
            rows.append(unknowns.map { l.coefficients[$0] ?? 0 } + [-l.constant])
        }
        // Gaussian elimination, taking the biggest number in the column as the pivot.
        var rank = 0
        for column in 0..<n {
            guard let pivot = (rank..<rows.count).max(by: { abs(rows[$0][column]) < abs(rows[$1][column]) }),
                  abs(rows[pivot][column]) > 1e-12 else { return nil }
            rows.swapAt(rank, pivot)
            for r in 0..<rows.count where r != rank {
                let factor = rows[r][column] / rows[rank][column]
                if factor != 0 { for c in column...n { rows[r][c] -= factor * rows[rank][c] } }
            }
            rank += 1
        }
        // Spare equations have to agree.
        if rows.count > n { for r in n..<rows.count where abs(rows[r][n]) > 1e-9 { return nil } }
        var out: [String: Double] = [:]
        for (i, name) in unknowns.enumerated() { out[name] = rows[i][n] / rows[i][i] }
        return out
    }
}
