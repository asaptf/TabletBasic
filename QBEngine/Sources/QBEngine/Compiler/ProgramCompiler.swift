import Foundation

/// Flattens parsed lines into a linear list of ops, so loops, branches and jumps behave the same
/// at the top level, inside IF / SELECT CASE blocks, inside procedures and on a single line.
struct ProgramCompiler {
    private struct OpenLoop {
        enum Kind {
            case `for`(ForLoop), `while`, `do`
        }
        let kind: Kind
        /// Repeat target: the loop body for FOR, the condition check for WHILE and DO.
        let top: Int
        let exit: Int
        let sourceLine: Int
    }

    private struct JumpUse {
        let label: Int
        let description: String
        let sourceLine: Int
    }

    private var ops: [CompiledOp] = []
    /// Label id → op index. Ids are handed out before the position is known.
    private var labelPositions: [Int?] = []
    private var lineLabels: [Int: Int] = [:]
    private var namedLabels: [String: Int] = [:]
    private var jumpUses: [JumpUse] = []
    private var loops: [OpenLoop] = []
    private var loopCount = 0
    private var selectCount = 0
    private var sourceLine = 0
    private var startsLine = false
    private(set) var data = DataSection()

    static func compile(_ lines: [ProgramLine]) throws -> (code: CompiledCode, data: DataSection) {
        var compiler = ProgramCompiler()
        for line in lines {
            compiler.beginLine(sourceLine: line.sourceLine, lineNumber: line.lineNumber)
            try compiler.emit(line.statements)
        }
        return (try compiler.finish(), compiler.data)
    }

    // MARK: - Lines and labels

    private mutating func beginLine(sourceLine: Int, lineNumber: Int?) {
        // A body on the line of its own ELSEIF or CASE does not start that line again.
        if sourceLine != self.sourceLine { startsLine = true }
        self.sourceLine = sourceLine
        guard let lineNumber else { return }
        place(label(forLine: lineNumber))
        data.lineStarts.append((line: lineNumber, index: data.items.count))
    }

    private mutating func newLabel() -> Int {
        labelPositions.append(nil)
        return labelPositions.count - 1
    }

    private mutating func place(_ label: Int) {
        labelPositions[label] = ops.count
    }

    private mutating func label(forLine number: Int) -> Int {
        if let existing = lineLabels[number] { return existing }
        let label = newLabel()
        lineLabels[number] = label
        return label
    }

    private mutating func label(named name: String) -> Int {
        if let existing = namedLabels[name] { return existing }
        let label = newLabel()
        namedLabels[name] = label
        return label
    }

    private mutating func label(for target: JumpTarget) -> Int {
        let label: Int
        let description: String
        switch target {
        case .lineNumber(let number):
            label = self.label(forLine: number)
            description = "Line \(number)"
        case .label(let name):
            label = self.label(named: name)
            description = "Label \(name)"
        }
        jumpUses.append(JumpUse(label: label, description: description, sourceLine: sourceLine))
        return label
    }

    // MARK: - Statements

    private mutating func emit(_ kind: OpKind) {
        ops.append(CompiledOp(kind: kind, sourceLine: sourceLine, startsLine: startsLine))
        startsLine = false
    }

    private mutating func emit(_ statements: [Statement]) throws {
        for statement in statements {
            try emit(statement)
        }
    }

    private mutating func emit(_ statement: Statement) throws {
        switch statement {
        case .lineMark(let line, let number):
            beginLine(sourceLine: line, lineNumber: number)

        case .label(let name):
            place(label(named: name))
            data.labelStarts[name] = data.items.count

        case .data(let items):
            data.items += items

        case .ifStmt(let condition, let thenBranch, let elseBranch):
            let otherwise = newLabel()
            emit(.jumpUnless(condition, otherwise))
            try emit(thenBranch)
            if let elseBranch {
                let done = newLabel()
                emit(.jump(done))
                place(otherwise)
                try emit(elseBranch)
                place(done)
            } else {
                place(otherwise)
            }

        case .selectCase(let selector, let clauses):
            let slot = selectCount
            selectCount += 1
            let done = newLabel()
            emit(.selectBegin(selector, slot: slot))
            for clause in clauses {
                let next = newLabel()
                beginLine(sourceLine: clause.sourceLine, lineNumber: nil)
                if !clause.isElse {
                    emit(.caseTest(clause.tests, slot: slot, miss: next))
                }
                try emit(clause.statements)
                emit(.jump(done))
                place(next)
            }
            place(done)

        case .forLoop(let name, let type, let start, let end, let step, _):
            let loop = ForLoop(variable: name, type: type, start: start, end: end, step: step, slot: loopCount)
            loopCount += 1
            let body = newLabel()
            let exit = newLabel()
            emit(.forInit(loop, exit: exit))
            place(body)
            loops.append(OpenLoop(kind: .for(loop), top: body, exit: exit, sourceLine: sourceLine))

        case .next(let names):
            for name in names.isEmpty ? [nil] : names.map(Optional.some) {
                guard let open = loops.last, case .for(let loop) = open.kind else {
                    throw QBError.syntax("NEXT without FOR at line \(sourceLine)")
                }
                if let name, name != loop.variable {
                    throw QBError.syntax("NEXT \(name) does not match FOR \(loop.variable) at line \(sourceLine)")
                }
                emit(.forNext(loop, body: open.top))
                place(open.exit)
                loops.removeLast()
            }

        case .whileLoop(let condition, _):
            openConditionLoop(.while, exitUnless: condition)
        case .wend:
            guard let open = loops.last, case .while = open.kind else {
                throw QBError.syntax("WEND without WHILE at line \(sourceLine)")
            }
            emit(.jump(open.top))
            place(open.exit)
            loops.removeLast()

        case .doLoop(let mode, _, _):
            let condition = Self.continueCondition(mode)
            // A bare DO does nothing, but the debugger can still stop on its line.
            if condition == nil, startsLine { emit(.statement(.rem(""))) }
            openConditionLoop(.do, exitUnless: condition)
        case .loop(let bottomMode):
            guard let open = loops.last, case .do = open.kind else {
                throw QBError.syntax("LOOP without DO at line \(sourceLine)")
            }
            if let bottomMode, let condition = Self.continueCondition(bottomMode) {
                emit(.jumpUnless(condition, open.exit))
            }
            emit(.jump(open.top))
            place(open.exit)
            loops.removeLast()

        case .exitFor:
            try emitExit("FOR") { if case .for = $0 { true } else { false } }
        case .exitDo:
            try emitExit("DO") { if case .do = $0 { true } else { false } }
        case .exitWhile:
            try emitExit("WHILE") { if case .while = $0 { true } else { false } }

        case .goto(let target):
            emit(.jump(label(for: target)))
        case .gosub(let target):
            emit(.gosub(label(for: target)))
        case .onGoto(let expr, let targets):
            emit(.onJump(expr, targets: targets.map { label(for: $0) }, isGosub: false))
        case .onGosub(let expr, let targets):
            emit(.onJump(expr, targets: targets.map { label(for: $0) }, isGosub: true))
        case .return:
            emit(.returnFromGosub)

        default:
            emit(.statement(statement))
        }
    }

    private mutating func openConditionLoop(_ kind: OpenLoop.Kind, exitUnless condition: Expr?) {
        let top = newLabel()
        let exit = newLabel()
        place(top)
        if let condition {
            emit(.jumpUnless(condition, exit))
        }
        loops.append(OpenLoop(kind: kind, top: top, exit: exit, sourceLine: sourceLine))
    }

    private static func continueCondition(_ mode: DoMode) -> Expr? {
        switch mode {
        case .while(let condition): return condition
        // `= 0` rather than NOT: NOT is bitwise, so NOT 5 would still count as true.
        case .until(let condition): return .binary(.eq, condition, .integer(0))
        case .top, .bottom: return nil
        }
    }

    private mutating func emitExit(_ name: String, matches: (OpenLoop.Kind) -> Bool) throws {
        guard let open = loops.last(where: { matches($0.kind) }) else {
            throw QBError.syntax("EXIT \(name) outside a \(name) loop at line \(sourceLine)")
        }
        emit(.jump(open.exit))
    }

    // MARK: - Linking

    private func finish() throws -> CompiledCode {
        if let open = loops.last {
            let message = switch open.kind {
            case .for: "FOR without NEXT"
            case .while: "WHILE without WEND"
            case .do: "DO without LOOP"
            }
            throw QBError.syntax("\(message) at line \(open.sourceLine)")
        }
        for use in jumpUses where labelPositions[use.label] == nil {
            throw QBError.syntax("\(use.description) not found (used at line \(use.sourceLine))")
        }
        func position(_ label: Int) -> Int { labelPositions[label] ?? ops.count }

        let linked = ops.map { op in
            let kind: OpKind = switch op.kind {
            case .jump(let target): .jump(position(target))
            case .jumpUnless(let condition, let target): .jumpUnless(condition, position(target))
            case .forInit(let loop, let exit): .forInit(loop, exit: position(exit))
            case .forNext(let loop, let body): .forNext(loop, body: position(body))
            case .caseTest(let tests, let slot, let miss): .caseTest(tests, slot: slot, miss: position(miss))
            case .gosub(let target): .gosub(position(target))
            case .onJump(let expr, let targets, let isGosub):
                .onJump(expr, targets: targets.map(position), isGosub: isGosub)
            case .statement, .selectBegin, .returnFromGosub: op.kind
            }
            return CompiledOp(kind: kind, sourceLine: op.sourceLine, startsLine: op.startsLine)
        }
        return CompiledCode(ops: linked, loopCount: loopCount, selectCount: selectCount)
    }
}
