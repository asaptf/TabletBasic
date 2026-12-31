import Foundation

public struct ProgramParser {
    private var activeProcedures: Set<String> = []
    private var activeFunctions: Set<String> = []

    public init() {}

    public mutating func parse(source: String) throws -> ParsedProgram {
        let rawLines = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        let (afterTypes, typeDefs) = try TypeExtractor.extract(from: rawLines)
        let (mainLines, procedureDefs) = try ProcedureExtractor.extract(from: afterTypes)
        var procedureMap: [String: ProcedureDef] = [:]
        for procedure in procedureDefs {
            guard procedureMap.updateValue(procedure, forKey: procedure.name) == nil else {
                throw QBError.syntax("Duplicate procedure \(procedure.name) at line \(procedure.sourceLine)")
            }
        }
        let typeMap = Dictionary(typeDefs.map { ($0.name, $0) }, uniquingKeysWith: { _, last in last })
        activeProcedures = Set(procedureMap.keys)
        activeFunctions = Set(procedureMap.values.filter { $0.kind == .function }.map(\.name))
        let programLines = try parsePhysicalLines(mainLines)
        return ParsedProgram(lines: programLines, procedures: procedureMap, typeDefs: typeMap)
    }

    /// Parses lines that already carry original 1-based physical `sourceLine` values.
    mutating func parsePhysicalLines(
        _ physicalLines: [PhysicalLine],
        knownProcedures: Set<String>,
        knownFunctions: Set<String>
    ) throws -> [ProgramLine] {
        activeProcedures = knownProcedures
        activeFunctions = knownFunctions
        return try parsePhysicalLines(physicalLines)
    }

    private func parsePhysicalLines(_ lines: [PhysicalLine]) throws -> [ProgramLine] {
        var programLines: [ProgramLine] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            var parser = lineParser(for: line)
            switch parser.blockKeyword {
            case .none where parser.isEmpty:
                index += 1
            case .none:
                programLines.append(try located(line) { try parser.parseLine() })
                index += 1
            case .ifStart:
                let lineNumber = parser.takeLineNumber()
                let (statement, consumed) = try parseIfBlock(lines, start: index)
                programLines.append(
                    ProgramLine(lineNumber: lineNumber, statements: [statement], sourceLine: line.sourceLine)
                )
                index += consumed
            case .selectStart:
                let lineNumber = parser.takeLineNumber()
                let (statement, consumed) = try parseSelectCaseBlock(lines, start: index)
                programLines.append(
                    ProgramLine(lineNumber: lineNumber, statements: [statement], sourceLine: line.sourceLine)
                )
                index += consumed
            case .elseIf, .else:
                throw QBError.syntax("ELSE without IF at line \(line.sourceLine)")
            case .endIf:
                throw QBError.syntax("END IF without block IF at line \(line.sourceLine)")
            case .caseClause:
                throw QBError.syntax("CASE without SELECT CASE at line \(line.sourceLine)")
            case .endSelect:
                throw QBError.syntax("END SELECT without SELECT CASE at line \(line.sourceLine)")
            }
        }
        return programLines
    }

    private func parseIfBlock(_ lines: [PhysicalLine], start: Int) throws -> (Statement, Int) {
        let header = lines[start]
        var headerParser = lineParser(for: header)
        let firstCondition = try located(header) { try headerParser.parseIfHeaderCondition() }

        var clauses: [(condition: Expr, body: [Statement], sourceLine: Int)] = [(firstCondition, [], header.sourceLine)]
        var elseBody: [Statement]?
        var segment: [PhysicalLine] = []
        var pending: [Statement] = []

        // Closes the current branch: statements after THEN/ELSE on its own line, then the lines below.
        func flush() throws {
            let body = pending + (try parseBlockBody(segment))
            if elseBody != nil {
                elseBody? += body
            } else {
                clauses[clauses.count - 1].body = body
            }
            segment = []
            pending = []
        }

        var index = start + 1
        var depth = 0
        while index < lines.count {
            let line = lines[index]
            var parser = lineParser(for: line)
            let keyword = parser.blockKeyword
            index += 1

            if depth == 0, keyword == .endIf {
                try flush()
                var result = elseBody
                for clause in clauses.dropFirst().reversed() {
                    // The mark comes before the test, so an error in ELSEIF names its own line.
                    result = [
                        .lineMark(sourceLine: clause.sourceLine, lineNumber: nil),
                        .ifStmt(clause.condition, clause.body, result)
                    ]
                }
                return (.ifStmt(clauses[0].condition, clauses[0].body, result), index - start)
            }
            if depth == 0, keyword == .elseIf || keyword == .else {
                guard elseBody == nil else {
                    throw QBError.syntax("ELSE must be the last branch of IF, line \(line.sourceLine)")
                }
                try flush()
                try located(line) {
                    if keyword == .elseIf {
                        clauses.append((try parser.parseElseIfHeaderCondition(), [], line.sourceLine))
                    } else {
                        try parser.skipElse()
                        elseBody = []
                    }
                    pending = [.lineMark(sourceLine: line.sourceLine, lineNumber: nil)]
                        + (try parser.parseStatementList())
                }
                continue
            }
            if keyword == .ifStart { depth += 1 }
            if keyword == .endIf { depth -= 1 }
            segment.append(line)
        }
        throw QBError.syntax("Block IF without END IF at line \(header.sourceLine)")
    }

    private func parseSelectCaseBlock(_ lines: [PhysicalLine], start: Int) throws -> (Statement, Int) {
        let header = lines[start]
        var headerParser = lineParser(for: header)
        let selector = try located(header) { try headerParser.parseSelectCaseHeader() }

        var clauses: [CaseClause] = []
        var current: (tests: [CaseTest], isElse: Bool, inline: [Statement], sourceLine: Int)?
        var segment: [PhysicalLine] = []

        func flush() throws {
            let body = try parseBlockBody(segment)
            segment = []
            guard let clause = current else { return }
            clauses.append(
                CaseClause(
                    tests: clause.tests,
                    isElse: clause.isElse,
                    statements: clause.inline + body,
                    sourceLine: clause.sourceLine
                )
            )
        }

        var index = start + 1
        var depth = 0
        while index < lines.count {
            let line = lines[index]
            var parser = lineParser(for: line)
            let keyword = parser.blockKeyword
            index += 1

            if depth == 0, keyword == .endSelect {
                try flush()
                return (.selectCase(selector, clauses), index - start)
            }
            if depth == 0, keyword == .caseClause {
                try flush()
                try located(line) {
                    let (tests, isElse) = try parser.parseCaseHeader()
                    let inline = try parser.parseStatementList()
                    current = (tests, isElse, inline, line.sourceLine)
                }
                continue
            }
            if keyword == .selectStart { depth += 1 }
            if keyword == .endSelect { depth -= 1 }
            segment.append(line)
        }
        throw QBError.syntax("SELECT CASE without END SELECT at line \(header.sourceLine)")
    }

    private func parseBlockBody(_ lines: [PhysicalLine]) throws -> [Statement] {
        try parsePhysicalLines(lines).flatMap { line in
            [.lineMark(sourceLine: line.sourceLine, lineNumber: line.lineNumber)] + line.statements
        }
    }

    private func lineParser(for line: PhysicalLine) -> LineParser {
        LineParser(
            source: line.text,
            sourceLine: line.sourceLine,
            knownProcedures: activeProcedures,
            knownFunctions: activeFunctions
        )
    }

    /// Makes sure every syntax error names the editor line it came from.
    private func located<T>(_ line: PhysicalLine, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch QBError.syntax(let message) where !message.contains("line \(line.sourceLine)") {
            throw QBError.syntax("\(message) at line \(line.sourceLine)")
        }
    }
}

/// Lines that open, split or close a multi-line IF / SELECT CASE block.
private enum BlockKeyword {
    case ifStart, elseIf, `else`, endIf
    case selectStart, caseClause, endSelect
}

private struct LineParser {
    private let source: String
    private let tokens: [Token]
    private var pos: Int = 0
    private let sourceLine: Int
    private let knownProcedures: Set<String>
    private let knownFunctions: Set<String>

    init(
        source: String,
        sourceLine: Int,
        knownProcedures: Set<String> = [],
        knownFunctions: Set<String> = []
    ) {
        self.source = source
        self.tokens = Lexer.lineTokens(source, sourceLine: sourceLine)
        self.sourceLine = sourceLine
        self.knownProcedures = knownProcedures
        self.knownFunctions = knownFunctions
    }

    var isEmpty: Bool { tokens.isEmpty }

    var blockKeyword: BlockKeyword? {
        var lookahead = self
        _ = lookahead.takeLineNumber()
        let rest = lookahead.tokens[lookahead.pos...]
        guard let first = rest.first else { return nil }
        let second = rest.dropFirst().first?.kind
        switch first.kind {
        case .keyword(.if): return rest.last?.kind == .keyword(.then) ? .ifStart : nil
        case .keyword(.elseif): return .elseIf
        case .keyword(.else): return .else
        case .keyword(.select): return .selectStart
        case .keyword(.case): return .caseClause
        case .keyword(.end) where second == .keyword(.if): return .endIf
        case .keyword(.end) where second == .keyword(.select): return .endSelect
        case .identifier(let raw) where raw.uppercased() == "ENDIF": return .endIf
        case .identifier(let raw) where raw.uppercased() == "ENDSELECT": return .endSelect
        default: return nil
        }
    }

    mutating func takeLineNumber() -> Int? {
        switch peek()?.kind {
        case .lineNumber(let number):
            advance()
            return number
        case .integer(let number):
            guard pos == 0, let next = tokens[safe: 1], isStatementStart(next) else { return nil }
            advance()
            return number
        default:
            return nil
        }
    }

    mutating func parseLine() throws -> ProgramLine {
        let lineNumber = takeLineNumber()
        var statements: [Statement] = []
        // Named label: `Foo:` at the start of a line
        if case .identifier(let rawName)? = peek()?.kind, tokens[safe: pos + 1]?.kind == .colon {
            let (name, _) = splitTypeSuffix(rawName)
            if !knownProcedures.contains(name) {
                advance()
                statements.append(.label(name))
            }
        }
        statements += try parseStatementList()
        return ProgramLine(lineNumber: lineNumber, statements: statements, sourceLine: sourceLine)
    }

    /// Statements separated by colons, up to the end of the line or an ELSE that belongs to an outer IF.
    mutating func parseStatementList(stopAtElse: Bool = false) throws -> [Statement] {
        var statements: [Statement] = []
        while true {
            while match(.colon) {}
            if isAtEnd() || (stopAtElse && isElseClause()) { return statements }
            statements.append(try parseStatement())
            if !isAtEnd(), !check(.colon), !(stopAtElse && isElseClause()) {
                throw QBError.syntax("Unexpected \(describe(peek())) after the statement")
            }
        }
    }

    mutating func parseStatement() throws -> Statement {
        guard let token = peek() else {
            throw QBError.syntax("Empty statement at line \(sourceLine)")
        }

        if case .keyword(.rem) = token.kind {
            pos = tokens.count
            return .rem("")
        }

        if case .keyword(.let) = token.kind {
            advance()
            let target = try parseAssignable()
            try consumeEquals()
            let value = try parseExpression()
            return .letStmt(target, value)
        }

        if case .keyword(.print) = token.kind {
            advance()
            if matchKeyword(.using) {
                let format = try parseExpression()
                _ = match(.semicolon)
                var values: [Expr] = []
                if !isAtEnd() && !check(.colon) {
                    values.append(try parseExpression())
                    while match(.comma) || match(.semicolon) {
                        if isAtEnd() || check(.colon) || isElseClause() { break }
                        values.append(try parseExpression())
                    }
                }
                return .printUsing(format, values)
            }
            // PRINT #n, ...
            if case .fileNumber(let handle)? = peek()?.kind {
                advance()
                _ = match(.comma)
                return .printHash(handle, try parsePrintList())
            }
            return .print(try parsePrintList())
        }

        if case .keyword(.input) = token.kind {
            advance()
            // INPUT #n, varlist
            if case .fileNumber(let handle)? = peek()?.kind {
                advance()
                _ = match(.comma)
                return .inputHash(handle, try parseVariableList())
            }
            return try parseInput()
        }

        // LINE INPUT #n, var
        if case .keyword(.line) = token.kind,
           let next = tokens[safe: pos + 1], case .keyword(.input) = next.kind,
           let third = tokens[safe: pos + 2], case .fileNumber(let handle) = third.kind {
            advance() // LINE
            advance() // INPUT
            advance() // handle
            _ = match(.comma)
            let target = try parseAssignable()
            return .lineInputHash(handle, target)
        }

        if case .keyword(.line) = token.kind {
            // LINE INPUT or LINE graphics
            if let next = tokens[safe: pos + 1], case .keyword(.input) = next.kind {
                advance() // LINE
                advance() // INPUT
                var prompt: String?
                if case .string(let p)? = peek()?.kind {
                    advance()
                    prompt = p
                    if !match(.semicolon) { _ = match(.comma) }
                }
                let target = try parseAssignable()
                return .lineInput(prompt, target)
            }
        }

        if case .keyword(.if) = token.kind {
            return try parseIf()
        }

        if case .keyword(.for) = token.kind {
            return try parseFor()
        }

        if case .keyword(.next) = token.kind {
            advance()
            return .next(check(anyIdentifier: true) ? try parseNameList() : [])
        }

        if case .keyword(.while) = token.kind {
            advance()
            let condition = try parseExpression()
            return .whileLoop(condition, [])
        }

        if case .keyword(.wend) = token.kind {
            advance()
            return .wend
        }

        if case .keyword(.do) = token.kind {
            return try parseDo()
        }

        if case .keyword(.loop) = token.kind {
            advance()
            if matchKeyword(.while) {
                return .loop(.while(try parseExpression()))
            }
            if matchKeyword(.until) {
                return .loop(.until(try parseExpression()))
            }
            return .loop(nil)
        }

        if case .keyword(.exit) = token.kind {
            advance()
            if matchKeyword(.for) { return .exitFor }
            if matchKeyword(.do) { return .exitDo }
            if matchKeyword(.while) { return .exitWhile }
            if matchKeyword(.sub) { return .exitSub }
            if matchKeyword(.function) { return .exitFunction }
            throw QBError.syntax("EXIT must be followed by FOR, DO, WHILE, SUB, or FUNCTION")
        }

        if case .keyword(.call) = token.kind {
            advance()
            return try parseProcedureCall()
        }

        if case .keyword(.goto) = token.kind {
            advance()
            return .goto(try parseJumpTarget())
        }

        if case .keyword(.gosub) = token.kind {
            advance()
            return .gosub(try parseJumpTarget())
        }

        if case .keyword(.return) = token.kind {
            advance()
            return .return
        }

        if case .keyword(.end) = token.kind {
            advance()
            return .end
        }

        if case .keyword(.stop) = token.kind {
            advance()
            return .stop
        }

        if case .keyword(.dim) = token.kind {
            return try parseDim()
        }

        if case .keyword(.redim) = token.kind {
            return try parseDim()
        }

        if case .keyword(.erase) = token.kind {
            advance()
            return .erase(try parseNameList())
        }

        if case .keyword(.const) = token.kind {
            return try parseConst()
        }

        if case .keyword(.swap) = token.kind {
            advance()
            let a = try parseAssignable()
            try consume(.comma, message: "Expected ',' in SWAP")
            let b = try parseAssignable()
            return .swap(a, b)
        }

        if case .keyword(.option) = token.kind {
            advance()
            // OPTION BASE n
            if case .identifier(let raw)? = peek()?.kind, raw.uppercased() == "BASE" {
                advance()
            } else if case .keyword = peek()?.kind {
                // ignore
            }
            let base = try parseExpression()
            if case .integer(let n) = base {
                return .optionBase(n)
            }
            throw QBError.syntax("OPTION BASE requires integer")
        }

        if case .keyword(.locate) = token.kind {
            advance()
            let args = try parseOptionalArguments()
            return .locate(args[safe: 0] ?? nil, args[safe: 1] ?? nil)
        }

        if case .keyword(.open) = token.kind {
            return try parseOpen()
        }

        if case .keyword(.close) = token.kind {
            advance()
            if isAtEnd() || check(.colon) {
                return .close(nil)
            }
            var handles: [Int] = []
            repeat {
                if case .fileNumber(let n)? = peek()?.kind {
                    advance()
                    handles.append(n)
                } else if case .integer(let n)? = peek()?.kind {
                    advance()
                    handles.append(n)
                } else {
                    break
                }
            } while match(.comma)
            return .close(handles.isEmpty ? nil : handles)
        }

        if case .keyword(.paint) = token.kind {
            advance()
            let point = try parsePoint(after: "PAINT")
            var paintColor: Expr?
            var border: Expr?
            if match(.comma) {
                if !check(.comma) { paintColor = try parseExpression() }
                if match(.comma) {
                    border = try parseExpression()
                }
            }
            return .paint(point, paintColor, border)
        }

        if case .keyword(.draw) = token.kind {
            advance()
            return .draw(try parseExpression())
        }

        if case .keyword(.get) = token.kind {
            advance()
            let from = try parsePoint(after: "GET")
            try consume(.minus, message: "Expected '-' in GET")
            let to = try parsePoint(after: "GET")
            try consume(.comma, message: "Expected ',' before array name")
            return .getSprite(from, to, try parseSpriteName(after: "GET"))
        }

        if case .keyword(.put) = token.kind {
            advance()
            let point = try parsePoint(after: "PUT")
            try consume(.comma, message: "Expected ',' before array name")
            let name = try parseSpriteName(after: "PUT")
            var mode = PutMode.xor
            if match(.comma) {
                if matchKeyword(.pset) { mode = .pset
                } else if matchKeyword(.preset) { mode = .preset
                } else if matchKeyword(.and) { mode = .and
                } else if matchKeyword(.or) { mode = .or
                } else if matchKeyword(.xor) { mode = .xor
                } else {
                    throw QBError.syntax("Expected PSET, PRESET, AND, OR or XOR in PUT")
                }
            }
            return .putSprite(point, name, mode)
        }

        if case .keyword(.shared) = token.kind {
            advance()
            return .shared(try parseNameList())
        }

        if case .keyword(.static) = token.kind {
            advance()
            return .static(try parseNameList())
        }

        if case .keyword(.declare) = token.kind {
            advance()
            let kind: ProcedureKind
            if matchKeyword(.sub) {
                kind = .sub
            } else if matchKeyword(.function) {
                kind = .function
            } else {
                throw QBError.syntax("Expected SUB or FUNCTION after DECLARE")
            }
            guard case .identifier(let rawName)? = peek()?.kind else {
                throw QBError.syntax("Expected procedure name after DECLARE")
            }
            advance()
            let (name, _) = splitTypeSuffix(rawName)
            // Skip rest of declare line
            while !isAtEnd() && !check(.colon) { advance() }
            return .declare(name, kind)
        }

        if case .keyword(.mid) = token.kind {
            return try parseMidAssign()
        }
        // MID$ as identifier (dollar-suffix form)
        if case .identifier(let rawMid) = token.kind {
            let upperMid = rawMid.uppercased()
            if upperMid == "MID" || upperMid == "MID$" {
                // Only statement form if followed by '(' and later '='
                if tokens[safe: pos + 1]?.kind == .lparen {
                    return try parseMidAssign()
                }
            }
        }

        if case .keyword(.defint) = token.kind { return try parseDefType(.integer) }
        if case .keyword(.deflng) = token.kind { return try parseDefType(.long) }
        if case .keyword(.defsng) = token.kind { return try parseDefType(.single) }
        if case .keyword(.defdbl) = token.kind { return try parseDefType(.double) }
        if case .keyword(.defstr) = token.kind { return try parseDefType(.string) }

        if case .keyword(.data) = token.kind {
            advance()
            return .data(try parseDataList())
        }

        if case .keyword(.read) = token.kind {
            advance()
            return .read(try parseVariableList())
        }

        if case .keyword(.restore) = token.kind {
            advance()
            return .restore(isAtEnd() || check(.colon) ? nil : try parseJumpTarget())
        }

        if case .keyword(.on) = token.kind {
            return try parseOn()
        }

        if case .keyword(.randomize) = token.kind {
            advance()
            if isAtEnd() || check(.colon) {
                return .randomize(nil)
            }
            return .randomize(try parseExpression())
        }

        if case .keyword(.cls) = token.kind {
            advance()
            return .cls
        }

        if case .keyword(.screen) = token.kind {
            advance()
            return .screen(try parseOptionalArguments())
        }

        if case .keyword(.color) = token.kind {
            advance()
            let args = try parseOptionalArguments()
            return .color(args[safe: 0] ?? nil, args[safe: 1] ?? nil)
        }

        if case .keyword(.palette) = token.kind {
            advance()
            let args = try parseOptionalArguments()
            guard args.isEmpty || args.count == 2 else {
                throw QBError.syntax("PALETTE needs a color number and a new color")
            }
            return .palette(args[safe: 0] ?? nil, args[safe: 1] ?? nil)
        }

        if case .keyword(.pcopy) = token.kind {
            advance()
            let source = try parseExpression()
            try consume(.comma, message: "Expected ',' in PCOPY")
            return .pcopy(source, try parseExpression())
        }

        if case .keyword(.window) = token.kind {
            advance()
            let isScreen = matchKeyword(.screen)
            if isAtEnd() || check(.colon) { return .window(flipped: false, corners: []) }
            let from = try parsePoint(after: "WINDOW")
            try consume(.minus, message: "Expected '-' in WINDOW")
            let to = try parsePoint(after: "WINDOW")
            return .window(flipped: !isScreen, corners: [from.x, from.y, to.x, to.y])
        }

        if case .keyword(.pset) = token.kind {
            advance()
            return try parsePointStatement(preset: false)
        }

        if case .keyword(.preset) = token.kind {
            advance()
            return try parsePointStatement(preset: true)
        }

        if case .keyword(.line) = token.kind {
            advance()
            return try parseLineStatement()
        }

        if case .keyword(.circle) = token.kind {
            advance()
            return try parseCircle()
        }

        if case .keyword(.beep) = token.kind {
            advance()
            return .beep
        }

        if case .keyword(.sleep) = token.kind {
            advance()
            return .sleep(isAtEnd() || check(.colon) || isElseClause() ? nil : try parseExpression())
        }

        if case .identifier(let rawName) = token.kind {
            let (name, _) = splitTypeSuffix(rawName)
            if knownProcedures.contains(name),
               !knownFunctions.contains(name),
               tokens[safe: pos + 1]?.kind != .equals {
                advance()
                let args = try parseProcedureArguments(isCall: false)
                return .callProcedure(name, args)
            }
            switch tokens[safe: pos + 1]?.kind {
            case .equals, .lparen, .dot:
                break
            default:
                throw QBError.syntax(unknownCommandMessage(rawName))
            }
        }

        // Bare assignment, including array elements and TYPE fields
        let target = try parseAssignable()
        try consumeEquals()
        let value = try parseExpression()
        return .assign(target, value)
    }

    private func unknownCommandMessage(_ name: String) -> String {
        let base = "Unknown command '\(name)'"
        guard let suggestion = CommandSuggester.closest(to: name) else { return base }
        return "\(base). Did you mean \(suggestion)?"
    }

    private func describe(_ token: Token?) -> String {
        switch token?.kind {
        case .identifier(let name)?: return "'\(name)'"
        case .keyword(let keyword)?: return keyword.rawValue.uppercased()
        case .integer(let value)?, .lineNumber(let value)?: return "'\(value)'"
        case .float(let value)?: return "'\(value)'"
        case .string(let value)?: return "\"\(value)\""
        case .rparen?: return "')'"
        case .error(let message)?: return "text (\(message))"
        case nil: return "end of line"
        default: return "symbol"
        }
    }

    private mutating func parseIf() throws -> Statement {
        advance()
        let condition = try parseExpression()
        // `IF x GOTO 100` may leave THEN out
        if peek()?.kind != .keyword(.goto) {
            try consumeKeyword(.then)
        }
        let thenStatements = try parseIfBranch()
        guard isElseClause() else {
            return .ifStmt(condition, thenStatements, nil)
        }
        advance()
        return .ifStmt(condition, thenStatements, try parseIfBranch())
    }

    private mutating func parseIfBranch() throws -> [Statement] {
        if let target = tryOptionalJumpTarget() {
            return [.goto(target)]
        }
        return try parseStatementList(stopAtElse: true)
    }

    private mutating func parseFor() throws -> Statement {
        advance()
        guard case .identifier(let rawName)? = peek()?.kind else {
            throw QBError.syntax("Expected variable after FOR")
        }
        advance()
        let (name, qbType) = splitTypeSuffix(rawName)
        try consumeEquals()
        let start = try parseExpression()
        try consumeKeyword(.to)
        let end = try parseExpression()
        var step: Expr?
        if matchKeyword(.step) {
            step = try parseExpression()
        }
        return .forLoop(name, qbType, start, end, step, [])
    }

    private mutating func parseDo() throws -> Statement {
        advance()
        if matchKeyword(.while) {
            return .doLoop(.while(try parseExpression()), nil, [])
        }
        if matchKeyword(.until) {
            return .doLoop(.until(try parseExpression()), nil, [])
        }
        return .doLoop(.top, nil, [])
    }

    private mutating func parseDim() throws -> Statement {
        advance()
        let isShared = matchKeyword(.shared)
        var items: [DimItem] = []
        repeat {
            guard case .identifier(let rawName)? = peek()?.kind else {
                throw QBError.syntax("Expected a variable name, got \(describe(peek()))")
            }
            advance()
            var (name, type) = splitTypeSuffix(rawName)
            var bounds: [(lower: Expr?, upper: Expr)] = []
            if match(.lparen) {
                repeat {
                    let first = try parseExpression()
                    if matchKeyword(.to) {
                        bounds.append((first, try parseExpression()))
                    } else {
                        bounds.append((nil, first))
                    }
                } while match(.comma)
                try consume(.rparen, message: "Expected ')' after DIM bounds")
            }
            if matchKeyword(.as) {
                type = try parseTypeName()
            }
            items.append(DimItem(name: name, type: type, bounds: bounds))
        } while match(.comma)
        return .dim(items, shared: isShared)
    }

    private mutating func parseTypeName() throws -> QBType {
        guard let token = peek(), let type = QBType(typeToken: token) else {
            throw QBError.syntax("Expected type name after AS")
        }
        advance()
        // Fixed-length strings (STRING * 10) behave like ordinary strings here.
        if type == .string, match(.asterisk) {
            _ = try parseExpression()
        }
        return type
    }

    private mutating func parseMidAssign() throws -> Statement {
        advance() // MID / MID$
        try consume(.lparen, message: "Expected '(' after MID$")
        let target = try parseAssignable()
        try consume(.comma, message: "Expected ','")
        let start = try parseExpression()
        var len: Expr?
        if match(.comma) {
            len = try parseExpression()
        }
        try consume(.rparen, message: "Expected ')'")
        try consumeEquals()
        let value = try parseExpression()
        return .midAssign(target, start, len, value)
    }

    private mutating func parseConst() throws -> Statement {
        advance()
        var items: [(String, QBType, Expr)] = []
        repeat {
            guard case .identifier(let rawName)? = peek()?.kind else {
                throw QBError.syntax("Expected constant name")
            }
            advance()
            let (name, type) = splitTypeSuffix(rawName)
            try consumeEquals()
            let value = try parseExpression()
            items.append((name, type, value))
        } while match(.comma)
        return .constDecl(items)
    }

    private mutating func parseOpen() throws -> Statement {
        advance()
        guard case .string(let path)? = peek()?.kind else {
            throw QBError.syntax("Expected filename string in OPEN")
        }
        advance()
        try consumeKeyword(.for)
        let mode: FileMode
        if matchKeyword(.input) {
            mode = .input
        } else if matchKeyword(.output) {
            mode = .output
        } else if matchKeyword(.append) {
            mode = .append
        } else if matchKeyword(.random) {
            mode = .random
        } else {
            throw QBError.syntax("Expected INPUT, OUTPUT, APPEND, or RANDOM after FOR")
        }
        try consumeKeyword(.as)
        // AS #1 or AS 1
        switch peek()?.kind {
        case .fileNumber(let n)?, .integer(let n)?:
            advance()
            return .open(path, mode, n)
        default:
            break
        }
        throw QBError.syntax("Expected file number after AS")
    }

    private mutating func parseNameList() throws -> [String] {
        var names: [String] = []
        repeat {
            guard case .identifier(let raw)? = peek()?.kind else {
                throw QBError.syntax("Expected variable name")
            }
            advance()
            let (name, _) = splitTypeSuffix(raw)
            // `SHARED A()` names a whole array
            if match(.lparen) {
                try consume(.rparen, message: "Expected ')' after array name")
            }
            if matchKeyword(.as) { _ = try parseTypeName() }
            names.append(name)
        } while match(.comma)
        return names
    }

    private mutating func parseDefType(_ type: QBType) throws -> Statement {
        advance()
        guard case .identifier(let start)? = peek()?.kind else {
            throw QBError.syntax("Expected letter range in DEF type")
        }
        advance()
        var endLetter: String?
        if match(.minus) {
            guard case .identifier(let end)? = peek()?.kind else {
                throw QBError.syntax("Expected end letter in DEF type range")
            }
            advance()
            endLetter = end.uppercased()
        }
        return .defType(type, start.uppercased(), endLetter)
    }

    private mutating func parseOn() throws -> Statement {
        advance()
        let expr = try parseExpression()
        if matchKeyword(.goto) {
            return .onGoto(expr, try parseJumpTargetList())
        }
        if matchKeyword(.gosub) {
            return .onGosub(expr, try parseJumpTargetList())
        }
        throw QBError.syntax("Expected GOTO or GOSUB after ON")
    }

    private mutating func parseJumpTargetList() throws -> [JumpTarget] {
        var targets: [JumpTarget] = []
        repeat {
            targets.append(try parseJumpTarget())
        } while match(.comma)
        return targets
    }

    private mutating func parseInput() throws -> Statement {
        var prompts: [String] = []
        if case .string(let prompt)? = peek()?.kind {
            advance()
            // A semicolon adds the question mark, a comma leaves the prompt as written.
            if match(.semicolon) {
                prompts.append(prompt + "? ")
            } else if match(.comma) {
                prompts.append(prompt)
            } else {
                throw QBError.syntax("Expected ';' after INPUT prompt")
            }
        }
        guard case .identifier = peek()?.kind else {
            throw QBError.syntax("Expected variable after INPUT")
        }
        let vars = try parseVariableList()
        return .input(prompts, vars)
    }

    mutating func parseIfHeaderCondition() throws -> Expr {
        _ = takeLineNumber()
        try consumeKeyword(.if)
        let condition = try parseExpression()
        try consumeKeyword(.then)
        return condition
    }

    mutating func parseElseIfHeaderCondition() throws -> Expr {
        _ = takeLineNumber()
        try consumeKeyword(.elseif)
        let condition = try parseExpression()
        try consumeKeyword(.then)
        return condition
    }

    mutating func parseSelectCaseHeader() throws -> Expr {
        _ = takeLineNumber()
        try consumeKeyword(.select)
        try consumeKeyword(.case)
        return try parseExpression()
    }

    mutating func skipElse() throws {
        _ = takeLineNumber()
        advance()
        if peek()?.kind == .keyword(.if), tokens.last?.kind == .keyword(.then) {
            throw QBError.syntax("Write ELSEIF as one word")
        }
    }

    /// The tests after CASE: values, `a TO b` ranges and `IS >= n` comparisons.
    mutating func parseCaseHeader() throws -> (tests: [CaseTest], isElse: Bool) {
        _ = takeLineNumber()
        try consumeKeyword(.case)
        if matchKeyword(.else) { return ([], true) }
        var tests: [CaseTest] = []
        repeat {
            if case .identifier(let raw)? = peek()?.kind, raw.uppercased() == "IS" {
                advance()
                tests.append(.compare(try parseComparisonOperator(), try parseExpression()))
                continue
            }
            let first = try parseExpression()
            tests.append(matchKeyword(.to) ? .range(first, try parseExpression()) : .value(first))
        } while match(.comma)
        return (tests, false)
    }

    private mutating func parseComparisonOperator() throws -> BinaryOp {
        let operators: [(TokenKind, BinaryOp)] = [
            (.equals, .eq), (.notEquals, .ne), (.lessEquals, .le),
            (.greaterEquals, .ge), (.less, .lt), (.greater, .gt)
        ]
        for (token, op) in operators where match(token) { return op }
        throw QBError.syntax("Expected comparison operator after CASE IS")
    }

    private mutating func parsePrintList() throws -> [PrintItem] {
        if isAtEnd() || check(.colon) || isElseClause() {
            return [.expression(.string(""))]
        }

        var items: [PrintItem] = []
        while !isAtEnd() && !check(.colon) && !isElseClause() {
            if match(.semicolon) {
                items.append(.separator(.semicolon))
                continue
            }
            if match(.comma) {
                items.append(.separator(.comma))
                continue
            }
            if matchKeyword(.tab) {
                if match(.lparen) {
                    let arg = try parseExpression()
                    try consume(.rparen, message: "Expected ')' after TAB")
                    items.append(.tab(arg))
                } else {
                    items.append(.tab(nil))
                }
                continue
            }
            if matchKeyword(.spc) {
                try consume(.lparen, message: "Expected '(' after SPC")
                let count = try parseExpression()
                try consume(.rparen, message: "Expected ')' after SPC")
                if case .integer(let n) = count {
                    items.append(.spc(n))
                } else {
                    items.append(.spc(1))
                }
                continue
            }
            items.append(.expression(try parseExpression()))
        }

        return items
    }

    /// DATA items are read from the raw text, because unquoted words are legal strings there.
    private mutating func parseDataList() throws -> [Expr] {
        let text = source.dropFirst(pos > 0 ? tokens[pos - 1].column - 1 + "DATA".count : 0)
        var items: [String] = [""]
        var index = text.startIndex
        while index < text.endIndex, text[index] != ":", !Lexer.startsComment(text[index]) {
            let next = Lexer.startsString(text[index])
                ? Lexer.endOfString(in: text, from: index)
                : text.index(after: index)
            if text[index] == "," {
                items.append("")
            } else {
                items[items.count - 1] += text[index..<next]
            }
            index = next
        }
        // Statements after a colon belong to the program again.
        let end = source.distance(from: source.startIndex, to: index)
        pos = tokens.firstIndex { $0.column > end } ?? tokens.count
        return try items.map { item in
            let text = item.trimmingCharacters(in: .whitespaces)
            let tokens = Lexer.lineTokens(text)
            if text.first.map(Lexer.startsString) == true {
                if case .string(let value)? = tokens.first?.kind { return .string(value) }
                return .string(String(text.dropFirst()))
            }
            let digits = tokens.first?.kind == .minus || tokens.first?.kind == .plus ? Array(tokens.dropFirst()) : tokens
            if digits.count == 1 {
                switch digits[0].kind {
                case .integer, .float:
                    var parser = ExpressionParser(tokens: tokens)
                    return try parser.parseExpression()
                default: break
                }
            }
            return .string(text)
        }
    }

    private mutating func parseVariableList() throws -> [Expr] {
        var vars: [Expr] = []
        repeat {
            vars.append(try parseAssignable())
        } while match(.comma)
        return vars
    }

    private mutating func parseProcedureCall() throws -> Statement {
        guard case .identifier(let rawName)? = peek()?.kind else {
            throw QBError.syntax("Expected procedure name after CALL at line \(sourceLine)")
        }
        advance()
        let (name, _) = splitTypeSuffix(rawName)
        let args = try parseProcedureArguments(isCall: true)
        return .callProcedure(name, args)
    }

    /// `CALL Foo(a, b)` wraps its arguments in parentheses. `Foo (a), b` does not:
    /// there the parentheses belong to the first argument.
    private mutating func parseProcedureArguments(isCall: Bool) throws -> [Expr] {
        var args: [Expr] = []
        if check(.lparen), isCall || parenthesesSpanStatement() {
            advance()
            if !check(.rparen) {
                repeat {
                    args.append(try parseExpression())
                } while match(.comma)
            }
            try consume(.rparen, message: "Expected ')' after arguments")
        } else if !isAtEnd() && !check(.colon) && !isElseClause() {
            repeat {
                args.append(try parseExpression())
            } while match(.comma)
        }
        return args
    }

    private func parenthesesSpanStatement() -> Bool {
        var depth = 0
        for index in pos..<tokens.count {
            if tokens[index].kind == .lparen { depth += 1 }
            if tokens[index].kind == .rparen { depth -= 1 }
            guard depth == 0 else { continue }
            guard let next = tokens[safe: index + 1]?.kind else { return true }
            return next == .colon || next == .keyword(.else)
        }
        return false
    }

    /// Comma-separated arguments where any position may be left out: `SCREEN 7, , 1, 0`.
    private mutating func parseOptionalArguments() throws -> [Expr?] {
        var args: [Expr?] = []
        guard !isAtEnd(), !check(.colon), !isElseClause() else { return args }
        while true {
            let isOmitted = check(.comma) || isAtEnd() || check(.colon) || isElseClause()
            args.append(isOmitted ? nil : try parseExpression())
            if !match(.comma) { return args }
        }
    }

    private mutating func parsePoint(after statement: String) throws -> PointExpr {
        let isStep = matchKeyword(.step)
        try consume(.lparen, message: "Expected '(' after \(statement)")
        let x = try parseExpression()
        try consume(.comma, message: "Expected ',' between coordinates")
        let y = try parseExpression()
        try consume(.rparen, message: "Expected ')' after coordinates")
        return PointExpr(x: x, y: y, isStep: isStep)
    }

    private mutating func parseSpriteName(after statement: String) throws -> String {
        guard case .identifier(let rawName)? = peek()?.kind else {
            throw QBError.syntax("Expected sprite name in \(statement)")
        }
        advance()
        if match(.lparen) {
            while !isAtEnd(), !check(.rparen) { advance() }
            try consume(.rparen, message: "Expected ')' after array name")
        }
        return splitTypeSuffix(rawName).0
    }

    private mutating func parseAssignable() throws -> Expr {
        guard case .identifier(let rawName)? = peek()?.kind else {
            throw QBError.syntax("Expected variable name at line \(sourceLine)")
        }
        advance()
        let (name, qbType) = splitTypeSuffix(rawName)
        var expr: Expr = .variable(name, qbType)
        if match(.lparen) {
            var indices: [Expr] = []
            if !check(.rparen) {
                repeat {
                    indices.append(try parseExpression())
                } while match(.comma)
            }
            try consume(.rparen, message: "Expected ')' after array index")
            expr = .arrayElement(name, qbType, indices)
        }
        while match(.dot) {
            guard case .identifier(let fieldRaw)? = peek()?.kind else {
                throw QBError.syntax("Expected field name after '.'")
            }
            advance()
            let (field, _) = splitTypeSuffix(fieldRaw)
            expr = .fieldAccess(expr, field)
        }
        return expr
    }

    private mutating func parsePointStatement(preset: Bool) throws -> Statement {
        let point = try parsePoint(after: preset ? "PRESET" : "PSET")
        var color: Expr?
        if match(.comma) {
            color = try parseExpression()
        }
        return preset ? .preset(point, color) : .pset(point, color)
    }

    private mutating func parseLineStatement() throws -> Statement {
        var from: PointExpr?
        if !check(.minus) {
            from = try parsePoint(after: "LINE")
        }
        guard match(.minus) || matchKeyword(.to) else {
            throw QBError.syntax("Expected '-' between the points of LINE")
        }
        let to = try parsePoint(after: "LINE")
        var color: Expr?
        var style: LineBoxStyle = .none
        if match(.comma) {
            // `LINE (..)-(..), B` without a color is accepted as a shorthand for `, , B`
            if let box = takeBoxStyle() {
                style = box
            } else {
                if !check(.comma) { color = try parseExpression() }
                if match(.comma) {
                    guard let box = takeBoxStyle() else {
                        throw QBError.syntax("Expected B or BF after the LINE color")
                    }
                    style = box
                }
            }
        }
        return .line(from, to, color, style)
    }

    private mutating func takeBoxStyle() -> LineBoxStyle? {
        guard case .identifier(let raw)? = peek()?.kind else { return nil }
        let next = tokens[safe: pos + 1]?.kind
        guard next == nil || next == .colon || next == .keyword(.else) else { return nil }
        switch raw.uppercased() {
        case "B": advance(); return .box
        case "BF": advance(); return .filled
        default: return nil
        }
    }

    private mutating func parseCircle() throws -> Statement {
        let center = try parsePoint(after: "CIRCLE")
        try consume(.comma, message: "Expected ',' before radius")
        let radius = try parseExpression()
        let rest = match(.comma) ? try parseOptionalArguments() : []
        return .circle(
            center: center,
            radius: radius,
            color: rest[safe: 0] ?? nil,
            start: rest[safe: 1] ?? nil,
            end: rest[safe: 2] ?? nil,
            aspect: rest[safe: 3] ?? nil
        )
    }

    private mutating func parseJumpTarget() throws -> JumpTarget {
        guard let token = peek() else {
            throw QBError.syntax("Expected line number or label")
        }
        if case .lineNumber(let num) = token.kind {
            advance()
            return .lineNumber(num)
        }
        if case .integer(let num) = token.kind {
            advance()
            return .lineNumber(num)
        }
        if case .identifier(let raw) = token.kind {
            advance()
            let (name, _) = splitTypeSuffix(raw)
            return .label(name)
        }
        throw QBError.syntax("Expected line number or label, got \(token.kind)")
    }

    private mutating func tryOptionalJumpTarget() -> JumpTarget? {
        guard let token = peek() else { return nil }
        switch token.kind {
        case .lineNumber(let num):
            advance()
            return .lineNumber(num)
        case .integer(let num):
            if let next = tokens[safe: pos + 1], !isStatementStart(next) {
                return nil
            }
            advance()
            return .lineNumber(num)
        default:
            // Identifiers are statements (PRINT, etc.), not optional THEN targets
            return nil
        }
    }

    private mutating func parseExpression() throws -> Expr {
        var parser = ExpressionParser(
            tokens: Array(tokens.dropFirst(pos)),
            knownFunctions: knownFunctions
        )
        let expr = try parser.parseExpression()
        let consumed = parser.consumedCount
        pos += consumed
        return expr
    }

    private mutating func consumeEquals() throws {
        try consume(.equals, message: "Expected '='")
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
            throw QBError.syntax("\(message) at line \(sourceLine)")
        }
    }

    private mutating func consumeKeyword(_ keyword: Keyword) throws {
        guard matchKeyword(keyword) else {
            throw QBError.syntax("Expected \(keyword.rawValue.uppercased()) at line \(sourceLine)")
        }
    }

    private func check(_ kind: TokenKind) -> Bool {
        peek()?.kind == kind
    }

    private func check(anyIdentifier: Bool) -> Bool {
        if case .identifier? = peek()?.kind { return anyIdentifier }
        return false
    }

    private func isAtEnd() -> Bool {
        pos >= tokens.count
    }

    private func isElseClause() -> Bool {
        peek()?.kind == .keyword(.else)
    }
}

extension ExpressionParser {
    var consumedCount: Int { pos }
}

private func isStatementStart(_ token: Token) -> Bool {
    if case .keyword = token.kind { return true }
    if case .identifier = token.kind { return true }
    return false
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        guard indices.contains(index) else { return nil }
        return self[index]
    }
}

func splitTypeSuffix(_ rawName: String) -> (String, QBType) {
    guard let last = rawName.last, let suffix = TypeSuffix(rawValue: String(last)) else {
        return (rawName.uppercased(), .variant)
    }
    let base = String(rawName.dropLast()).uppercased()
    let type: QBType
    switch suffix {
    case .integer: type = .integer
    case .long: type = .long
    case .single: type = .single
    case .double: type = .double
    // Text variables keep their `$`, so NAME$ and NAME stay separate variables.
    case .string: return (base + "$", .string)
    }
    return (base, type)
}