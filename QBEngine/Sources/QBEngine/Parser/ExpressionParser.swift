import Foundation

public struct ExpressionParser {
    private var tokens: [Token]
    private(set) var pos: Int = 0
    private let knownFunctions: Set<String>

    public init(tokens: [Token], knownFunctions: Set<String> = []) {
        self.tokens = tokens.filter { token in
            if case .newline = token.kind { return false }
            return true
        }
        self.knownFunctions = knownFunctions
    }

    public mutating func parseExpression() throws -> Expr {
        try parseImp()
    }

    // Precedence, loosest first: IMP, EQV, XOR, OR, AND, NOT, comparison, + -, MOD, \\, * /, unary -, ^

    private mutating func parseImp() throws -> Expr {
        try parseLogical(.imp, .imp) { try $0.parseEqv() }
    }

    private mutating func parseEqv() throws -> Expr {
        try parseLogical(.eqv, .eqv) { try $0.parseXor() }
    }

    private mutating func parseXor() throws -> Expr {
        try parseLogical(.xor, .xor) { try $0.parseOr() }
    }

    private mutating func parseOr() throws -> Expr {
        try parseLogical(.or, .or) { try $0.parseAnd() }
    }

    private mutating func parseAnd() throws -> Expr {
        try parseLogical(.and, .and) { try $0.parseNot() }
    }

    private mutating func parseLogical(
        _ keyword: Keyword,
        _ op: BinaryOp,
        next: (inout ExpressionParser) throws -> Expr
    ) throws -> Expr {
        var left = try next(&self)
        while matchKeyword(keyword) {
            left = .binary(op, left, try next(&self))
        }
        return left
    }

    private mutating func parseNot() throws -> Expr {
        if matchKeyword(.not) {
            return .unary(.not, try parseNot())
        }
        return try parseComparison()
    }

    private mutating func parseComparison() throws -> Expr {
        var left = try parseAddSub()
        while let op = matchComparison() {
            left = .binary(op, left, try parseAddSub())
        }
        return left
    }

    private mutating func matchComparison() -> BinaryOp? {
        if match(.equals) { return .eq }
        if match(.notEquals) { return .ne }
        if match(.less) { return .lt }
        if match(.lessEquals) { return .le }
        if match(.greater) { return .gt }
        if match(.greaterEquals) { return .ge }
        return nil
    }

    private mutating func parseAddSub() throws -> Expr {
        var left = try parseMod()
        while true {
            if match(.plus) {
                left = .binary(.add, left, try parseMod())
            } else if match(.minus) {
                left = .binary(.sub, left, try parseMod())
            } else {
                return left
            }
        }
    }

    private mutating func parseMod() throws -> Expr {
        var left = try parseIntDiv()
        while matchKeyword(.mod) {
            left = .binary(.mod, left, try parseIntDiv())
        }
        return left
    }

    private mutating func parseIntDiv() throws -> Expr {
        var left = try parseMulDiv()
        while match(.backslash) {
            left = .binary(.intDiv, left, try parseMulDiv())
        }
        return left
    }

    private mutating func parseMulDiv() throws -> Expr {
        var left = try parseUnary()
        while true {
            if match(.asterisk) {
                left = .binary(.mul, left, try parseUnary())
            } else if match(.slash) {
                left = .binary(.div, left, try parseUnary())
            } else {
                return left
            }
        }
    }

    private mutating func parseUnary() throws -> Expr {
        if match(.plus) {
            return try parseUnary()
        }
        if match(.minus) {
            return .unary(.neg, try parseUnary())
        }
        return try parsePower()
    }

    private mutating func parsePower() throws -> Expr {
        var left = try parsePrimary()
        while match(.caret) {
            left = .binary(.pow, left, try parseExponent())
        }
        return left
    }

    /// The right side of `^` may carry its own sign: `2 ^ -1`.
    private mutating func parseExponent() throws -> Expr {
        if match(.minus) { return .unary(.neg, try parseExponent()) }
        if match(.plus) { return try parseExponent() }
        return try parsePrimary()
    }

    private mutating func parsePrimary() throws -> Expr {
        if match(.lparen) {
            let expr = try parseExpression()
            try consume(.rparen, message: "Expected ')'")
            return expr
        }

        if let token = peek() {
            switch token.kind {
            case .integer(let value):
                advance()
                return .integer(value)
            case .float(let value):
                advance()
                return .float(value)
            case .string(let value):
                advance()
                return .string(value)
            case .identifier(let rawName):
                advance()
                let (name, qbType) = splitTypeSuffix(rawName)
                let isFunction = knownFunctions.contains(name) || Self.builtinFunctions.contains(name)
                if match(.lparen) {
                    let args = try parseArgumentList()
                    return try finishFieldAccess(
                        isFunction ? .function(name, args) : .arrayElement(name, qbType, args)
                    )
                }
                if knownFunctions.contains(name) {
                    return try finishFieldAccess(.functionName(name))
                }
                if Self.zeroArgBuiltinNames.contains(name) {
                    return try finishFieldAccess(.function(name, []))
                }
                return try finishFieldAccess(.variable(name, qbType))
            case .error(let message):
                throw QBError.syntax("\(message) at \(currentPosition())")
            case .keyword(let keyword):
                advance()
                if match(.lparen) {
                    return try finishFieldAccess(.function(keyword.rawValue.uppercased(), try parseArgumentList()))
                }
                if Self.zeroArgFunctions.contains(keyword) {
                    return try finishFieldAccess(.function(keyword.rawValue.uppercased(), []))
                }
                // Bare keywords used as functions without () in some cases still error
                throw QBError.syntax("Unexpected keyword '\(keyword.rawValue)' in expression at \(currentPosition())")
            default:
                break
            }
        }

        throw QBError.syntax("Expected a value at \(currentPosition())")
    }

    private mutating func parseArgumentList() throws -> [Expr] {
        var args: [Expr] = []
        if !check(.rparen) {
            repeat {
                args.append(try parseExpression())
            } while match(.comma)
        }
        try consume(.rparen, message: "Expected ')' after arguments")
        return args
    }

    private static let zeroArgFunctions: Set<Keyword> = [
        .rnd, .inkey, .timer, .date, .time
    ]

    private static let zeroArgBuiltinNames: Set<String> = [
        "RND", "INKEY", "INKEY$", "TIMER", "DATE", "DATE$", "TIME", "TIME$"
    ]

    private static let builtinFunctions: Set<String> = [
        "ABS", "ASC", "ATN", "CHR", "CHR$", "CINT", "CDBL", "CSNG", "CLNG",
        "COS", "EXP", "FIX", "HEX", "HEX$", "INKEY", "INKEY$", "INSTR", "INT", "LCASE", "LCASE$",
        "LEFT", "LEFT$", "LEN", "LOG", "LTRIM", "LTRIM$", "MID", "MID$", "OCT", "OCT$", "RIGHT", "RIGHT$",
        "RND", "RTRIM", "RTRIM$", "SGN", "SIN", "SQR", "SPACE", "SPACE$", "STR", "STR$", "STRING", "STRING$",
        "TAN", "TIMER", "DATE", "DATE$", "TIME", "TIME$", "UCASE", "UCASE$", "VAL",
        "LBOUND", "UBOUND", "POINT", "EOF"
    ]

    private mutating func finishFieldAccess(_ expr: Expr) throws -> Expr {
        var result = expr
        while match(.dot) {
            guard case .identifier(let raw)? = peek()?.kind else {
                throw QBError.syntax("Expected field name after '.'")
            }
            advance()
            let (field, _) = splitTypeSuffix(raw)
            result = .fieldAccess(result, field)
        }
        return result
    }

    mutating func takeCommaIfPresent() -> Bool {
        match(.comma)
    }

    mutating func parseCaseIsComparison() throws -> (BinaryOp, Expr, Int) {
        let startPos = pos
        if match(.less) {
            if match(.equals) {
                return (.le, try parseExpression(), pos)
            }
            if match(.greater) {
                return (.ne, try parseExpression(), pos)
            }
            return (.lt, try parseExpression(), pos)
        }
        if match(.greater) {
            if match(.equals) {
                return (.ge, try parseExpression(), pos)
            }
            return (.gt, try parseExpression(), pos)
        }
        if match(.equals) {
            return (.eq, try parseExpression(), pos)
        }
        if matchKeyword(.not) {
            if match(.less) {
                if match(.greater) {
                    return (.ne, try parseExpression(), pos)
                }
            }
        }
        pos = startPos
        throw QBError.syntax("Expected comparison operator after CASE IS")
    }

    private func peek() -> Token? {
        guard pos < tokens.count else { return nil }
        return tokens[pos]
    }

    private mutating func advance() {
        if pos < tokens.count { pos += 1 }
    }

    private mutating func match(_ kind: TokenKind) -> Bool {
        guard let token = peek(), token.kind == kind else { return false }
        advance()
        return true
    }

    private mutating func matchKeyword(_ keyword: Keyword) -> Bool {
        guard let token = peek(), case .keyword(keyword) = token.kind else { return false }
        advance()
        return true
    }

    private mutating func consume(_ kind: TokenKind, message: String) throws {
        guard match(kind) else {
            throw QBError.syntax("\(message) at \(currentPosition())")
        }
    }

    private func check(_ kind: TokenKind) -> Bool {
        peek()?.kind == kind
    }

    private func currentPosition() -> String {
        if let token = peek() {
            return "line \(token.line), column \(token.column)"
        }
        return "end of input"
    }
}