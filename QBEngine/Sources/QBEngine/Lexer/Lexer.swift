import Foundation

public struct Lexer: Sendable {
    private static let dollarSuffixFunctions: Set<String> = [
        "ucase", "lcase", "left", "right", "mid", "chr", "str", "string",
        "hex", "oct", "space", "ltrim", "rtrim", "date", "time", "inkey",
        "input"
    ]
    /// iOS turns straight quotes into these while you type, and so do chat apps and web pages.
    private static let curlyQuotes: Set<Character> = ["\u{201C}", "\u{201D}", "\u{201E}"]
    private let source: String
    private let chars: [Character]
    private var index: Int = 0
    private var line: Int = 1
    private var column: Int = 1

    /// - Parameter startLine: editor line of the first source line, so tokens report real positions.
    public init(source: String, startLine: Int = 1) {
        self.source = source
        self.line = startLine
        self.chars = Array(source)
    }

    public mutating func tokenize() -> [Token] {
        var tokens: [Token] = []
        while true {
            let token = nextToken()
            tokens.append(token)
            if case .eof = token.kind { break }
        }
        return tokens
    }

    public mutating func nextToken() -> Token {
        skipWhitespaceAndContinuations()

        let startLine = line
        let startColumn = column

        guard index < chars.count else {
            return Token(kind: .eof, line: startLine, column: startColumn)
        }

        let ch = chars[index]

        if ch == "\n" {
            advance()
            return Token(kind: .newline, line: startLine, column: startColumn)
        }

        if Self.startsComment(ch) {
            skipComment()
            return nextToken()
        }

        if Self.startsString(ch) {
            return readString(startLine: startLine, startColumn: startColumn)
        }

        if ch.isNumber || (ch == "." && peekNext().map(\.isNumber) == true) {
            return readNumber(startLine: startLine, startColumn: startColumn)
        }

        if ch.isLetter || ch == "_" {
            return readIdentifierOrKeyword(startLine: startLine, startColumn: startColumn)
        }

        // File-number prefix: #1
        if ch == "#", let next = peekNext(), next.isNumber {
            advance()
            var digits = ""
            while index < chars.count, chars[index].isNumber {
                digits.append(chars[index])
                advance()
            }
            return Token(kind: .fileNumber(Int(digits) ?? 0), line: startLine, column: startColumn)
        }

        // Hex and octal literals: &HFF, &O17
        if ch == "&", let next = peekNext(), "HhOo".contains(next) {
            return readRadixNumber(startLine: startLine, startColumn: startColumn)
        }

        // `?` is shorthand for PRINT
        if ch == "?" {
            advance()
            return Token(kind: .keyword(.print), line: startLine, column: startColumn)
        }

        switch ch {
        case "+": advance(); return Token(kind: .plus, line: startLine, column: startColumn)
        case "-": advance(); return Token(kind: .minus, line: startLine, column: startColumn)
        case "*": advance(); return Token(kind: .asterisk, line: startLine, column: startColumn)
        case "/": advance(); return Token(kind: .slash, line: startLine, column: startColumn)
        case "\\": advance(); return Token(kind: .backslash, line: startLine, column: startColumn)
        case "^": advance(); return Token(kind: .caret, line: startLine, column: startColumn)
        case "(": advance(); return Token(kind: .lparen, line: startLine, column: startColumn)
        case ")": advance(); return Token(kind: .rparen, line: startLine, column: startColumn)
        case ",": advance(); return Token(kind: .comma, line: startLine, column: startColumn)
        case ":": advance(); return Token(kind: .colon, line: startLine, column: startColumn)
        case ";": advance(); return Token(kind: .semicolon, line: startLine, column: startColumn)
        case ".": advance(); return Token(kind: .dot, line: startLine, column: startColumn)
        case "=":
            advance()
            return Token(kind: .equals, line: startLine, column: startColumn)
        case "<":
            advance()
            if match(">") {
                return Token(kind: .notEquals, line: startLine, column: startColumn)
            }
            if match("=") {
                return Token(kind: .lessEquals, line: startLine, column: startColumn)
            }
            return Token(kind: .less, line: startLine, column: startColumn)
        case ">":
            advance()
            if match("=") {
                return Token(kind: .greaterEquals, line: startLine, column: startColumn)
            }
            return Token(kind: .greater, line: startLine, column: startColumn)
        default:
            let message = "Unexpected character '\(ch)'"
            advance()
            return Token(kind: .error(message), line: startLine, column: startColumn)
        }
    }

    private mutating func skipWhitespaceAndContinuations() {
        while index < chars.count {
            let ch = chars[index]
            if ch == " " || ch == "\t" || ch == "\r" {
                advance()
                continue
            }
            if ch == "_" && peekNext() == "\n" {
                advance()
                if index < chars.count && chars[index] == "\n" {
                    advance()
                }
                continue
            }
            break
        }
    }

    private mutating func skipComment() {
        advance()
        while index < chars.count && chars[index] != "\n" {
            advance()
        }
    }

    private mutating func readString(startLine: Int, startColumn: Int) -> Token {
        let isCurly = Self.curlyQuotes.contains(chars[index])
        advance()
        var value = ""
        while index < chars.count {
            let ch = chars[index]
            if isCurly, Self.curlyQuotes.contains(ch) {
                advance()
                break
            }
            if ch == "\"" {
                if peekNext() == "\"" {
                    advance()
                    advance()
                    value.append("\"")
                    continue
                }
                advance()
                break
            }
            if ch == "\n" {
                return Token(kind: .error("Unterminated string"), line: startLine, column: startColumn)
            }
            value.append(ch)
            advance()
        }
        return Token(kind: .string(value), line: startLine, column: startColumn)
    }

    private mutating func readRadixNumber(startLine: Int, startColumn: Int) -> Token {
        advance()
        let radix = chars[index].lowercased() == "h" ? 16 : 8
        advance()
        var digits = ""
        while index < chars.count, chars[index].isHexDigit {
            digits.append(chars[index])
            advance()
        }
        guard let value = Int(digits, radix: radix) else {
            return Token(kind: .error("Invalid number '&\(digits)'"), line: startLine, column: startColumn)
        }
        return Token(kind: .integer(value), line: startLine, column: startColumn)
    }

    /// Consumes an exponent (`E3`, `D-2`) if one directly follows the mantissa.
    private mutating func readExponent() -> String? {
        guard index < chars.count, "EeDd".contains(chars[index]) else { return nil }
        var lookahead = index + 1
        if lookahead < chars.count, chars[lookahead] == "+" || chars[lookahead] == "-" { lookahead += 1 }
        guard lookahead < chars.count, chars[lookahead].isNumber else { return nil }
        var text = "e"
        advance()
        while index < chars.count, chars[index].isNumber || (text.count == 1 && "+-".contains(chars[index])) {
            text.append(chars[index])
            advance()
        }
        return text
    }

    /// Consumes a literal type suffix (`5%`, `2.5#`) unless it starts something else, like `5#1`.
    private mutating func skipLiteralSuffix() {
        guard index < chars.count, "%&!#".contains(chars[index]) else { return }
        if let next = peekNext(), next.isLetter || next.isNumber { return }
        advance()
    }

    private mutating func readNumber(startLine: Int, startColumn: Int) -> Token {
        var hasDot = false
        var text = ""

        while index < chars.count {
            let ch = chars[index]
            if ch.isNumber {
                text.append(ch)
                advance()
            } else if ch == "." && !hasDot && peekNext() != "." {
                hasDot = true
                text.append(ch)
                advance()
            } else {
                break
            }
        }

        if let exponent = readExponent() {
            hasDot = true
            text += exponent
        }

        if hasDot {
            skipLiteralSuffix()
            if text.hasSuffix(".") { text.append("0") }
            if text.hasPrefix(".") { text = "0" + text }
            if let value = Double(text.replacingOccurrences(of: ".e", with: ".0e")) {
                return Token(kind: .float(value), line: startLine, column: startColumn)
            }
        } else if let value = Int(text) {
            if index < chars.count && chars[index].isLetter {
                return Token(kind: .lineNumber(value), line: startLine, column: startColumn)
            }
            skipLiteralSuffix()
            return Token(kind: .integer(value), line: startLine, column: startColumn)
        }

        return Token(kind: .error("Invalid number '\(text)'"), line: startLine, column: startColumn)
    }

    private mutating func readIdentifierOrKeyword(startLine: Int, startColumn: Int) -> Token {
        var text = ""
        while index < chars.count {
            let ch = chars[index]
            if ch.isLetter || ch.isNumber || ch == "_" {
                text.append(ch)
                advance()
            } else {
                break
            }
        }

        let lower = text.lowercased()
        if let keyword = Keyword.lookup[lower] {
            if Self.dollarSuffixFunctions.contains(lower),
               index < chars.count, chars[index] == "$" {
                text.append("$")
                advance()
                return Token(kind: .identifier(text), line: startLine, column: startColumn)
            }
            return Token(kind: .keyword(keyword), line: startLine, column: startColumn)
        }

        if index < chars.count {
            let suffixChar = chars[index]
            if TypeSuffix(rawValue: String(suffixChar)) != nil {
                text.append(suffixChar)
                advance()
            }
        }

        return Token(kind: .identifier(text), line: startLine, column: startColumn)
    }

    private mutating func advance() {
        guard index < chars.count else { return }
        if chars[index] == "\n" {
            line += 1
            column = 1
        } else {
            column += 1
        }
        index += 1
    }

    private func peekNext() -> Character? {
        let next = index + 1
        guard next < chars.count else { return nil }
        return chars[next]
    }

    private mutating func match(_ expected: Character) -> Bool {
        guard index < chars.count, chars[index] == expected else { return false }
        advance()
        return true
    }
}

extension Lexer {
    /// Tokens of a single source line, without the trailing newline / EOF markers.
    public static func startsString(_ character: Character) -> Bool {
        character == "\"" || curlyQuotes.contains(character)
    }

    public static func startsComment(_ character: Character) -> Bool {
        character == "'" || character == "\u{2018}" || character == "\u{2019}"
    }

    /// The place just after the string literal at `start`, for code that reads raw lines.
    public static func endOfString<Text: StringProtocol>(in text: Text, from start: Text.Index) -> Text.Index {
        let isCurly = curlyQuotes.contains(text[start])
        var index = text.index(after: start)
        while index < text.endIndex {
            let next = text.index(after: index)
            if isCurly, curlyQuotes.contains(text[index]) { return next }
            if text[index] == "\"" {
                guard next < text.endIndex, text[next] == "\"" else { return next }
                index = text.index(after: next)
            } else {
                index = next
            }
        }
        return index
    }

    static func lineTokens(_ source: String, sourceLine: Int = 1) -> [Token] {
        var lexer = Lexer(source: source, startLine: sourceLine)
        return lexer.tokenize().filter { $0.kind != .newline && $0.kind != .eof }
    }
}

extension QBType {
    /// The type named after `AS`: a built-in type or a user-defined TYPE.
    init?(typeToken token: Token) {
        switch token.kind {
        case .keyword(.integer): self = .integer
        case .keyword(.long): self = .long
        case .keyword(.single): self = .single
        case .keyword(.double): self = .double
        case .keyword(.string): self = .string
        case .identifier(let raw): self = .userType(splitTypeSuffix(raw).0)
        default: return nil
        }
    }
}
