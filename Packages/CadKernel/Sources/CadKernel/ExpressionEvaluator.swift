import Foundation

/// ROADMAP.md Phase U3: what a number field accepts (UI design doc SS7:
/// "number fields accept expressions such as 25+3.5 or 40/2"; SS12: "...and
/// units"). Arithmetic with + - * / (also × ÷), parentheses, unary minus, and
/// a unit after any number or bracket: mm, cm, m, in (or "), ft (or ').
/// The result is in millimetres, the document's only unit (`Unit`).
///
///     expression := term (("+" | "-") term)*
///     term       := factor (("*" | "/") factor)*
///     factor     := ("-" | "+") factor | primary unit?
///     primary    := number | "(" expression ")"
public enum ExpressionEvaluator {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public let message: String
        public var description: String { message }
        public init(message: String) { self.message = message }
    }

    /// Millimetres per unit.
    public static let units: [String: Double] = [
        "mm": 1, "cm": 10, "m": 1000, "in": 25.4, "\"": 25.4, "ft": 304.8, "'": 304.8,
    ]

    public static func evaluate(_ text: String) throws -> Double {
        var parser = Parser(text)
        let value = try parser.expression()
        parser.skipSpaces()
        guard parser.atEnd else { throw Failure(message: "Unexpected \"\(parser.rest)\"") }
        guard value.isFinite else { throw Failure(message: "That doesn't come out to a number") }
        return value
    }

    /// `nil` instead of throwing, for fields that just keep the old value.
    public static func value(of text: String) -> Double? { try? evaluate(text) }

    private struct Parser {
        let chars: [Character]
        var i = 0

        init(_ text: String) {
            chars = Array(text)
        }

        var atEnd: Bool { i >= chars.count }
        var rest: String { String(chars[min(i, chars.count)...]) }

        mutating func skipSpaces() {
            while i < chars.count, chars[i].isWhitespace { i += 1 }
        }

        mutating func peek() -> Character? {
            skipSpaces()
            return atEnd ? nil : chars[i]
        }

        mutating func expression() throws -> Double {
            var value = try term()
            while let c = peek(), c == "+" || c == "-" || c == "−" {
                i += 1
                let rhs = try term()
                value = c == "+" ? value + rhs : value - rhs
            }
            return value
        }

        mutating func term() throws -> Double {
            var value = try factor()
            while let c = peek(), c == "*" || c == "/" || c == "×" || c == "÷" {
                i += 1
                let rhs = try factor()
                if c == "*" || c == "×" {
                    value *= rhs
                } else {
                    guard rhs != 0 else { throw Failure(message: "Division by zero") }
                    value /= rhs
                }
            }
            return value
        }

        mutating func factor() throws -> Double {
            guard let c = peek() else { throw Failure(message: "Expected a number") }
            if c == "-" || c == "−" { i += 1; return -(try factor()) }
            if c == "+" { i += 1; return try factor() }
            let value = try primary()
            return value * unitScale()
        }

        mutating func primary() throws -> Double {
            guard let c = peek() else { throw Failure(message: "Expected a number") }
            if c == "(" {
                i += 1
                let value = try expression()
                guard peek() == ")" else { throw Failure(message: "Missing )") }
                i += 1
                return value
            }
            let start = i
            var sawDigit = false, sawPoint = false
            while i < chars.count {
                let d = chars[i]
                if d.isNumber { sawDigit = true; i += 1 }
                else if (d == "." || d == ","), !sawPoint { sawPoint = true; i += 1 }
                else { break }
            }
            guard sawDigit else {
                i = start
                throw Failure(message: atEnd ? "Expected a number" : "Unexpected \"\(rest)\"")
            }
            let literal = String(chars[start..<i]).replacingOccurrences(of: ",", with: ".")
            guard let value = Double(literal) else { throw Failure(message: "\"\(literal)\" isn't a number") }
            return value
        }

        /// A unit right after a number or bracket, longest name first.
        mutating func unitScale() -> Double {
            skipSpaces()
            for name in ExpressionEvaluator.units.keys.sorted(by: { $0.count > $1.count }) {
                let end = i + name.count
                guard end <= chars.count, String(chars[i..<end]).lowercased() == name else { continue }
                // "m" must not swallow the start of a longer word.
                if end < chars.count, chars[end].isLetter { continue }
                i = end
                return ExpressionEvaluator.units[name]!
            }
            return 1
        }
    }
}
