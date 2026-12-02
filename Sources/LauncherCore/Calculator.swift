import Foundation

/// Evaluates arithmetic typed into the launcher, like Alfred's calculator.
///
/// Supports `+ - * / % ^`, parentheses, unary minus, `×` and `÷`, the constants `pi` and `e`,
/// and the functions `sqrt abs round floor ceil ln log log2 sin cos tan asin acos atan exp`.
public enum Calculator {
    /// Returns the formatted result, or nil when `query` isn't a calculation.
    public static func evaluate(_ query: String) -> String? {
        var text = query.trimmingCharacters(in: .whitespaces)
        let explicit = text.hasPrefix("=")
        if explicit { text.removeFirst() }
        guard !text.isEmpty else { return nil }

        // Without "=", require a number plus an operator or function, so "todo" or "42" don't count.
        if !explicit {
            guard text.contains(where: \.isNumber) else { return nil }
            let hasOperator = text.dropFirst().contains { "+-*/%^×÷(".contains($0) }
            guard hasOperator || functions.keys.contains(where: { text.lowercased().hasPrefix($0 + "(") }) else { return nil }
        }

        var parser = Parser(text)
        guard let value = try? parser.parse(), value.isFinite else { return nil }
        return format(value)
    }

    public static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.maximumFractionDigits = 10
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: value)) ?? "\(value)"
    }

    static let functions: [String: (Double) -> Double] = [
        "sqrt": { $0.squareRoot() }, "abs": { Swift.abs($0) }, "round": { $0.rounded() },
        "floor": { Foundation.floor($0) }, "ceil": { Foundation.ceil($0) },
        "ln": { Foundation.log($0) }, "log": { Foundation.log10($0) }, "log2": { Foundation.log2($0) },
        "sin": { Foundation.sin($0) }, "cos": { Foundation.cos($0) }, "tan": { Foundation.tan($0) },
        "asin": { Foundation.asin($0) }, "acos": { Foundation.acos($0) }, "atan": { Foundation.atan($0) },
        "exp": { Foundation.exp($0) },
    ]

    static let constants: [String: Double] = ["pi": .pi, "π": .pi, "e": M_E]

    struct ParseError: Error {}

    /// Recursive-descent parser. Grammar:
    /// expression = term (("+" | "-") term)*
    /// term       = unary (("*" | "/" | "%") unary)*
    /// unary      = "-" unary | "+" unary | power
    /// power      = primary ("^" unary)?
    /// primary    = number | constant | function "(" expression ")" | "(" expression ")"
    struct Parser {
        private let chars: [Character]
        private var index = 0

        init(_ text: String) {
            chars = Array(text.replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/")
                .replacingOccurrences(of: ",", with: "").lowercased())
        }

        mutating func parse() throws -> Double {
            let value = try expression()
            skipSpaces()
            guard index == chars.count else { throw ParseError() }
            return value
        }

        private mutating func expression() throws -> Double {
            var value = try term()
            while let op = peek(), op == "+" || op == "-" {
                index += 1
                let rhs = try term()
                value = op == "+" ? value + rhs : value - rhs
            }
            return value
        }

        private mutating func term() throws -> Double {
            var value = try unary()
            while let op = peek(), op == "*" || op == "/" || op == "%" {
                index += 1
                let rhs = try unary()
                switch op {
                case "*": value *= rhs
                case "/": value /= rhs
                default: value = value.truncatingRemainder(dividingBy: rhs)
                }
            }
            return value
        }

        private mutating func unary() throws -> Double {
            if peek() == "-" { index += 1; return -(try unary()) }
            if peek() == "+" { index += 1; return try unary() }
            return try power()
        }

        private mutating func power() throws -> Double {
            let base = try primary()
            if peek() == "^" {
                index += 1
                return Foundation.pow(base, try unary())
            }
            return base
        }

        private mutating func primary() throws -> Double {
            guard let c = peek() else { throw ParseError() }
            if c == "(" {
                index += 1
                let value = try expression()
                guard peek() == ")" else { throw ParseError() }
                index += 1
                return value
            }
            if c.isNumber || c == "." {
                let start = index
                while index < chars.count, chars[index].isNumber || chars[index] == "." { index += 1 }
                guard let value = Double(String(chars[start..<index])) else { throw ParseError() }
                return value
            }
            if c.isLetter {
                let start = index
                while index < chars.count, chars[index].isLetter || chars[index].isNumber { index += 1 }
                let name = String(chars[start..<index])
                if let constant = Calculator.constants[name] { return constant }
                guard let function = Calculator.functions[name], peek() == "(" else { throw ParseError() }
                index += 1
                let argument = try expression()
                guard peek() == ")" else { throw ParseError() }
                index += 1
                return function(argument)
            }
            throw ParseError()
        }

        /// The next non-space character, without consuming it.
        private mutating func peek() -> Character? {
            skipSpaces()
            return index < chars.count ? chars[index] : nil
        }

        private mutating func skipSpaces() {
            while index < chars.count, chars[index] == " " { index += 1 }
        }
    }
}
