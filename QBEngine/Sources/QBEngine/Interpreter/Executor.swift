import Foundation

public final class Executor: @unchecked Sendable {
    public let environment = Environment()
    public let screen = ScreenBuffer()
    public weak var output: QBOutputHandler?
    public var input: QBInputHandler?

    private var procedures: [String: CompiledProcedure] = [:]
    private var frame = Frame(code: CompiledCode(ops: [], loopCount: 0, selectCount: 0), procedure: nil)
    private var stepCount = 0

    /// Stops runaway programs, for example when checking a learner's answer. Nil means no limit.
    public var stepLimit: Int?
    /// Tests and lesson checks turn this off so SLEEP does not wait.
    public var isSleepEnabled = true

    private static let maximumCallDepth = 500

    // Control / debug
    public var shouldStop = false
    public var breakpoints: Set<Int> = []
    public var stepMode = false
    public var isPaused = false
    public private(set) var currentSourceLine: Int = 0
    public var watches: [String] = []
    public private(set) var lastWatchSnapshot: [String: String] = [:]
    /// When true, hits breakpoint/step and waits for resumeStep()/continueRunning().
    public var debugEnabled = false
    private var stepResumeContinuation: CheckedContinuation<Void, Never>?
    /// Set when resume arrives before the pause continuation is registered (race-safe).
    private var resumeRequested = false
    private var pauseReason: String?
    private let pauseLock = NSLock()

    public init() {}

    public func requestStop() {
        shouldStop = true
        // Only wake a parked pause; do not sticky-set resumeRequested when not paused
        // (that would skip the next run's first breakpoint).
        pauseLock.lock()
        if let cont = stepResumeContinuation {
            stepResumeContinuation = nil
            resumeRequested = false
            pauseLock.unlock()
            isPaused = false
            cont.resume()
        } else {
            pauseLock.unlock()
            isPaused = false
        }
    }

    public func injectKey(_ key: String) {
        environment.injectKey(key)
    }

    /// Clears pause/resume control state so a new run never inherits a sticky resume.
    public func resetDebugControlState() {
        pauseLock.lock()
        stepResumeContinuation = nil
        resumeRequested = false
        pauseLock.unlock()
        isPaused = false
        pauseReason = nil
    }

    public func clearStopRequest() {
        shouldStop = false
    }

    public func resumeStep() {
        pauseLock.lock()
        if let cont = stepResumeContinuation {
            stepResumeContinuation = nil
            resumeRequested = false
            pauseLock.unlock()
            isPaused = false
            cont.resume()
        } else {
            // Continuation not registered yet — mark so waitForDebugPause resumes immediately
            resumeRequested = true
            pauseLock.unlock()
            isPaused = false
        }
    }

    public func continueRunning() {
        stepMode = false
        resumeStep()
    }

    /// Race-safe pause used for breakpoints and single-step.
    private func waitForDebugPause(reason: String) async {
        pauseReason = reason
        isPaused = true
        _ = watchSnapshot()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            pauseLock.lock()
            if resumeRequested {
                resumeRequested = false
                pauseLock.unlock()
                cont.resume()
            } else {
                stepResumeContinuation = cont
                pauseLock.unlock()
            }
        }
        isPaused = false
    }

    public func watchSnapshot() -> [String: String] {
        var result: [String: String] = [:]
        for name in watches {
            result[name.uppercased()] = environment.watchValue(name: name)
        }
        lastWatchSnapshot = result
        return result
    }

    public func execute(program: ParsedProgram) async throws {
        environment.registerTypes(program.typeDefs)
        // Drop sticky resume from a prior stop/resume that arrived while not paused
        resetDebugControlState()
        stepCount = 0
        defer { environment.fileStore.closeAll() }

        let main = try ProgramCompiler.compile(program.lines)
        procedures = try program.procedures.mapValues {
            CompiledProcedure(definition: $0, code: try ProgramCompiler.compile($0.body).code)
        }
        var dataValues: [QBValue] = []
        for item in main.data.items {
            dataValues.append(try await evaluate(item))
        }
        environment.loadData(dataValues, lineStarts: main.data.lineStarts, labelStarts: main.data.labelStarts)

        do {
            try await run(Frame(code: main.code, procedure: nil))
        } catch QBError.endProgram, QBError.stopProgram {
            return
        }
    }

    /// Runs the main program or one procedure call until it falls off the end.
    private func run(_ newFrame: Frame) async throws {
        let caller = frame
        frame = newFrame
        defer { frame = caller }

        let ops = newFrame.code.ops
        var pc = 0
        while pc < ops.count {
            if shouldStop { throw QBError.programStopped }
            if let stepLimit {
                stepCount += 1
                if stepCount > stepLimit {
                    throw QBError.runtime("The program did not finish. Check for a loop that never ends")
                }
            }
            let op = ops[pc]
            currentSourceLine = op.sourceLine
            if debugEnabled, op.startsLine, stepMode || breakpoints.contains(op.sourceLine) {
                await waitForDebugPause(reason: stepMode ? "step" : "breakpoint")
                if shouldStop { throw QBError.programStopped }
            }
            pc = try await perform(op.kind, at: pc)
        }
    }

    /// Executes one op and returns the index of the next one.
    private func perform(_ op: OpKind, at pc: Int) async throws -> Int {
        switch op {
        case .statement(let statement):
            try await executeStatement(statement)

        case .jump(let target):
            return target

        case .jumpUnless(let condition, let target):
            return try await evaluate(condition).asBool ? pc + 1 : target

        case .forInit(let loop, let exit):
            let start = try await evaluate(loop.start).asDouble
            let end = try await evaluate(loop.end).asDouble
            let step = if let expr = loop.step { try await evaluate(expr).asDouble } else { 1.0 }
            try environment.setVariable(loop.variable, value: .from(start, type: loop.type), type: loop.type)
            frame.loops[loop.slot] = LoopState(end: end, step: step)
            return Self.isInRange(start, end: end, step: step) ? pc + 1 : exit

        case .forNext(let loop, let body):
            guard let state = frame.loops[loop.slot] else {
                throw QBError.runtime("NEXT without FOR")
            }
            let next = try environment.getVariable(loop.variable).asDouble + state.step
            try environment.setVariable(loop.variable, value: .from(next, type: loop.type), type: loop.type)
            return Self.isInRange(next, end: state.end, step: state.step) ? body : pc + 1

        case .selectBegin(let selector, let slot):
            frame.selectors[slot] = try await evaluate(selector)

        case .caseTest(let tests, let slot, let miss):
            guard let selector = frame.selectors[slot] else {
                throw QBError.runtime("CASE without SELECT CASE")
            }
            for test in tests where try await matches(test, selector) {
                return pc + 1
            }
            return miss

        case .gosub(let target):
            try pushReturn(pc + 1)
            return target

        case .onJump(let expr, let targets, let isGosub):
            let choice = try await evaluate(expr).asInt
            guard choice >= 1, choice <= targets.count else { break }
            if isGosub { try pushReturn(pc + 1) }
            return targets[choice - 1]

        case .returnFromGosub:
            guard let target = frame.returnStack.popLast() else {
                throw QBError.runtime("RETURN without GOSUB")
            }
            return target
        }
        return pc + 1
    }

    private static func isInRange(_ value: Double, end: Double, step: Double) -> Bool {
        step >= 0 ? value <= end : value >= end
    }

    private func pushReturn(_ pc: Int) throws {
        guard frame.returnStack.count < 10_000 else {
            throw QBError.runtime("Out of stack space: GOSUB without RETURN")
        }
        frame.returnStack.append(pc)
    }

    private func matches(_ test: CaseTest, _ selector: QBValue) async throws -> Bool {
        switch test {
        case .value(let expr):
            return try Self.compare(.eq, selector, try await evaluate(expr))
        case .range(let low, let high):
            let aboveLow = try Self.compare(.ge, selector, try await evaluate(low))
            let belowHigh = try Self.compare(.le, selector, try await evaluate(high))
            return aboveLow && belowHigh
        case .compare(let op, let expr):
            return try Self.compare(op, selector, try await evaluate(expr))
        }
    }

    private func executeStatement(_ statement: Statement) async throws {
        switch statement {
        case .rem, .declare, .typeDef:
            break
        case .print(let items):
            try await executePrint(items)
        case .printUsing(let format, let values):
            try await executePrintUsing(format: try await evaluate(format).asString, values: values)
        case .input(let prompts, let variables):
            try await executeInput(prompt: prompts.last ?? "? ", variables: variables ?? [])
        case .lineInput(let prompt, let target):
            try await assign(target, value: .string(try await readLine(prompt: prompt ?? "? ")))
        case .letStmt(let target, let value), .assign(let target, let value):
            try await assign(target, value: try await evaluate(value))
        case .end:
            throw QBError.endProgram
        case .stop:
            throw QBError.stopProgram
        case .dim(let items, let shared):
            for item in items {
                try await dimension(item, shared: shared)
            }
        case .erase(let names):
            names.forEach(environment.eraseArray)
        case .defType(let type, let start, let end):
            environment.setDefaultType(type, from: Character(String(start.prefix(1))), to: Character(String((end ?? start).prefix(1))))
        case .read(let variables):
            for variable in variables {
                try await assign(variable, value: try environment.readNext())
            }
        case .restore(let target):
            try environment.restore(to: target)
        case .randomize(let seed):
            if let seed {
                environment.seedRandom(try await evaluate(seed).asInt)
            } else {
                environment.seedRandom()
            }
        case .constDecl(let items):
            for (name, _, expr) in items {
                try environment.defineConstant(name, value: try await evaluate(expr))
            }
        case .swap(let a, let b):
            let first = try await evaluate(a)
            let second = try await evaluate(b)
            try await assign(a, value: second)
            try await assign(b, value: first)
        case .optionBase(let base):
            environment.optionBase = base
        case .midAssign(let target, let start, let length, let value):
            try await executeMidAssign(target, start: start, length: length, value: value)
        case .shared(let names):
            names.forEach(environment.bindShared)
        case .static(let names):
            guard let procedure = frame.procedure else { break }
            for name in names {
                environment.bindStatic(procedure: procedure.name, name: name)
            }
        case .beep:
            output?.beep()
        case .sleep(let duration):
            try await executeSleep(duration)
        case .callProcedure(let name, let args):
            guard let procedure = procedures[name] else {
                throw QBError.runtime("Unknown procedure \(name)")
            }
            _ = try await call(procedure, args: args)
        case .exitSub:
            throw QBError.exitSub
        case .exitFunction:
            throw QBError.exitFunction

        case .open, .close, .printHash, .inputHash, .lineInputHash:
            try await executeFileStatement(statement)

        case .cls, .screen, .color, .locate, .pset, .preset, .line, .circle, .paint, .draw,
             .getSprite, .putSprite, .palette, .window, .pcopy:
            try await executeScreenStatement(statement)

        case .ifStmt, .forLoop, .next, .whileLoop, .wend, .doLoop, .loop, .exitFor, .exitDo, .exitWhile,
             .goto, .gosub, .return, .onGoto, .onGosub, .selectCase, .label, .data, .lineMark:
            assertionFailure("Control flow is compiled into ops")
        }
    }

    // MARK: - Files

    private func executeFileStatement(_ statement: Statement) async throws {
        let files = environment.fileStore
        switch statement {
        case .open(let path, let mode, let handle):
            try files.open(path: path, mode: mode, handle: handle)
        case .close(let handles):
            guard let handles else { return try files.close(nil) }
            for handle in handles { try files.close(handle) }
        case .printHash(let handle, let items):
            var line = ""
            var endsLine = true
            for item in items {
                switch item {
                case .expression(let expr):
                    line += try await evaluate(expr).asString
                    endsLine = true
                case .separator(let separator):
                    if separator == .comma { line += "," }
                    endsLine = false
                case .tab, .spc, .using:
                    break
                }
            }
            try files.printHash(handle, text: line, newline: endsLine)
        case .inputHash(let handle, let variables):
            for variable in variables {
                try await assign(variable, value: inputValue(try files.inputHash(handle), for: variable))
            }
        case .lineInputHash(let handle, let target):
            try await assign(target, value: .string(try files.lineInputHash(handle)))
        default:
            break
        }
    }

    // MARK: - Screen

    private func executeScreenStatement(_ statement: Statement) async throws {
        switch statement {
        case .cls:
            screen.cls()
        case .screen(let args):
            let values = try await evaluateOptional(args)
            guard let mode = values.first ?? nil else {
                throw QBError.runtime("SCREEN needs a mode number")
            }
            let activePage = values.count > 2 ? values[2] : nil
            let visiblePage = values.count > 3 ? values[3] : nil
            guard screen.setScreen(modeValue: mode, activePage: activePage, visiblePage: visiblePage) else {
                throw QBError.runtime("SCREEN \(mode) is not available. Try 0, 1, 2, 7, 8, 9, 12 or 13")
            }
        case .color(let foreground, let background):
            let values = try await evaluateOptional([foreground, background])
            screen.setColor(foreground: values[0], background: values[1])
        case .locate(let row, let column):
            let values = try await evaluateOptional([row, column])
            screen.locate(row: values[0], col: values[1])
        case .pset(let point, let color):
            let (x, y) = try await pixel(point)
            screen.pset(x: x, y: y, colorIndex: try await colorIndex(color))
            screen.moveTo(x: x, y: y)
        case .preset(let point, let color):
            let (x, y) = try await pixel(point)
            screen.pset(x: x, y: y, colorIndex: try await colorIndex(color, default: screen.background))
            screen.moveTo(x: x, y: y)
        case .line(let from, let to, let color, let style):
            var start = screen.lastPoint
            if let from {
                start = try await pixel(from)
                screen.moveTo(x: start.x, y: start.y)
            }
            let end = try await pixel(to)
            screen.drawLine(
                x1: start.x, y1: start.y, x2: end.x, y2: end.y,
                colorIndex: try await colorIndex(color), style: style
            )
            screen.moveTo(x: end.x, y: end.y)
        case .circle(let center, let radius, let color, let start, let end, let aspect):
            let (x, y) = try await pixel(center)
            screen.drawCircle(
                cx: x, cy: y,
                radius: screen.pixelLength(try await evaluate(radius).asDouble),
                colorIndex: try await colorIndex(color),
                start: try await evaluateIfPresent(start)?.asDouble,
                end: try await evaluateIfPresent(end)?.asDouble,
                aspect: try await evaluateIfPresent(aspect)?.asDouble
            )
            screen.moveTo(x: x, y: y)
        case .paint(let point, let color, let border):
            let (x, y) = try await pixel(point)
            screen.paint(
                x: x, y: y,
                paintColor: try await colorIndex(color),
                borderColor: try await evaluateIfPresent(border)?.asInt
            )
        case .draw(let command):
            screen.drawMacro(try await evaluate(command).asString)
        case .getSprite(let from, let to, let name):
            let start = try await pixel(from)
            screen.moveTo(x: start.x, y: start.y)
            let end = try await pixel(to)
            screen.getSprite(x1: start.x, y1: start.y, x2: end.x, y2: end.y, name: name)
        case .putSprite(let point, let name, let mode):
            let (x, y) = try await pixel(point)
            guard screen.putSprite(x: x, y: y, name: name, mode: mode) else {
                throw QBError.runtime("PUT needs a picture saved with GET in \(name)")
            }
        case .palette(let attribute, let color):
            guard let attribute, let color else { return screen.resetPalette() }
            screen.setPalette(
                attribute: try await evaluate(attribute).asInt,
                color: try await evaluate(color).asInt
            )
        case .window(let flipped, let corners):
            guard corners.count == 4 else { return screen.clearWindow() }
            let values = try await evaluateAll(corners).map(\.asDouble)
            screen.setWindow(x1: values[0], y1: values[1], x2: values[2], y2: values[3], flipped: flipped)
        case .pcopy(let source, let destination):
            screen.copyPage(from: try await evaluate(source).asInt, to: try await evaluate(destination).asInt)
        default:
            break
        }
    }

    private func pixel(_ point: PointExpr) async throws -> (x: Int, y: Int) {
        let x = try await evaluate(point.x).asDouble
        let y = try await evaluate(point.y).asDouble
        return screen.pixel(x: x, y: y, isStep: point.isStep)
    }

    private func colorIndex(_ expr: Expr?, default fallback: Int? = nil) async throws -> Int {
        try await evaluateIfPresent(expr)?.asInt ?? fallback ?? screen.foreground
    }

    private func evaluateIfPresent(_ expr: Expr?) async throws -> QBValue? {
        guard let expr else { return nil }
        return try await evaluate(expr)
    }

    private func evaluateOptional(_ args: [Expr?]) async throws -> [Int?] {
        var values: [Int?] = []
        for arg in args {
            values.append(try await evaluateIfPresent(arg)?.asInt)
        }
        return values
    }

    // MARK: - Other statements

    /// A bare SLEEP is waiting, so a device without a keyboard has to offer keys.
    public private(set) var isWaitingForKey = false

    private func executeSleep(_ duration: Expr?) async throws {
        guard let duration else {
            // SLEEP alone waits for a key.
            isWaitingForKey = true
            defer { isWaitingForKey = false }
            while isSleepEnabled, environment.pollKey().isEmpty {
                if shouldStop { throw QBError.programStopped }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            return
        }
        let seconds = try await evaluate(duration).asDouble
        guard isSleepEnabled, seconds > 0 else { return }
        // Poll stop while sleeping in short slices
        let deadline = ContinuousClock.now + .seconds(min(seconds, 86_400))
        while ContinuousClock.now < deadline {
            if shouldStop { throw QBError.programStopped }
            try await Task.sleep(until: min(deadline, .now + .milliseconds(50)), clock: .continuous)
        }
    }

    private func executeMidAssign(_ target: Expr, start: Expr, length: Expr?, value: Expr) async throws {
        var text = Array(try await evaluate(target).asString)
        let offset = max(1, try await evaluate(start).asInt) - 1
        let replacement = Array(try await evaluate(value).asString)
        let limit = try await evaluateIfPresent(length)?.asInt ?? replacement.count
        // MID$ never changes the length of the text.
        let count = min(max(0, limit), replacement.count, max(0, text.count - offset))
        if count > 0 {
            text.replaceSubrange(offset..<(offset + count), with: replacement.prefix(count))
        }
        try await assign(target, value: .string(String(text)))
    }

    private func dimension(_ item: DimItem, shared: Bool) async throws {
        guard !item.bounds.isEmpty else {
            return try environment.declare(item.name, type: item.type, shared: shared)
        }
        var bounds: [Int] = []
        for bound in item.bounds {
            bounds.append(try await evaluateIfPresent(bound.lower)?.asInt ?? environment.optionBase)
            bounds.append(try await evaluate(bound.upper).asInt)
        }
        try environment.dimension(item.name, type: item.type, bounds: bounds, shared: shared)
    }

    // MARK: - Procedures

    private enum Argument {
        case reference(String)
        case value(QBValue)
        case array(QBArray)
    }

    /// Runs a SUB or FUNCTION and returns the function's value.
    private func call(_ procedure: CompiledProcedure, args: [Expr]) async throws -> QBValue {
        let definition = procedure.definition
        let callerLine = currentSourceLine
        guard definition.params.count == args.count else {
            throw QBError.runtime(
                "\(definition.name) needs \(definition.params.count) argument(s), got \(args.count)"
            )
        }
        guard environment.callDepth < Self.maximumCallDepth else {
            throw QBError.runtime("Out of stack space: \(definition.name) keeps calling itself")
        }
        // Arguments belong to the caller, so evaluate them before entering the new scope.
        var arguments: [Argument] = []
        for (param, arg) in zip(definition.params, args) {
            arguments.append(try await argument(arg, for: param))
        }

        environment.pushScope()
        defer { environment.popScope() }
        for (param, argument) in zip(definition.params, arguments) {
            switch argument {
            case .reference(let name): environment.bindParameter(name: param.name, aliasTo: name)
            case .value(let value): try environment.bindParameter(name: param.name, type: param.type, value: value)
            case .array(let array): environment.bindParameter(name: param.name, array: array)
            }
        }

        let callee = Frame(code: procedure.code, procedure: definition)
        do {
            try await run(callee)
        } catch QBError.exitSub where definition.kind == .sub {
        } catch QBError.exitFunction where definition.kind == .function {
        }
        // An error in the rest of the statement belongs to the caller's line.
        currentSourceLine = callerLine
        return callee.returnValue ?? defaultValue(for: definition.returnType)
    }

    private func argument(_ arg: Expr, for param: ProcedureParam) async throws -> Argument {
        if param.isArray {
            switch arg {
            case .variable(let name, _), .arrayElement(let name, _, _):
                if let array = environment.array(named: name) { return .array(array) }
                throw QBError.runtime("Array \(name) is not DIMensioned")
            default:
                throw QBError.runtime("\(param.name)() needs an array")
            }
        }
        if case .variable(let name, _) = arg, !environment.isConstant(name) {
            return .reference(name)
        }
        return .value(try await evaluate(arg))
    }

    private func executePrint(_ items: [PrintItem]) async throws {
        var line = ""
        var needNewColumn = false
        var currentCol = screen.cursorCol

        for item in items {
            switch item {
            case .expression(let expr):
                line += printed(try await evaluate(expr))
                needNewColumn = false
            case .separator(.semicolon):
                needNewColumn = true
            case .separator(.comma):
                let zone = 14 - ((currentCol - 1) % 14)
                line += String(repeating: " ", count: max(1, zone))
                currentCol += zone
                needNewColumn = true
            case .tab(let columnExpr):
                if let columnExpr {
                    let targetCol = max(1, min(try await evaluate(columnExpr).asInt, screen.textCols))
                    if currentCol > targetCol {
                        line += "\n"
                        currentCol = 1
                    }
                    let spaces = max(0, targetCol - currentCol)
                    line += String(repeating: " ", count: spaces)
                    currentCol = targetCol
                } else {
                    let zone = 14 - ((currentCol - 1) % 14)
                    line += String(repeating: " ", count: max(1, zone))
                    currentCol += zone
                }
            case .spc(let count):
                line += String(repeating: " ", count: max(0, count))
                currentCol += count
            case .using(let format, let values):
                line += try await formatUsing(format: format, values: values)
                needNewColumn = false
            }
            currentCol = screen.cursorCol + line.replacingOccurrences(of: "\n", with: "").count
        }

        let advanceLine = !needNewColumn && !items.isEmpty
        output?.write(line)
        screen.writeText(line + (advanceLine ? "\n" : ""), advanceLine: advanceLine)
        if advanceLine {
            output?.write("\n")
        }
    }

    private func executePrintUsing(format: String, values: [Expr]) async throws {
        let text = try await formatUsing(format: format, values: values)
        output?.write(text)
        output?.write("\n")
        screen.writeText(text + "\n", advanceLine: true)
    }

    private func formatUsing(format: String, values: [Expr]) async throws -> String {
        var result = ""
        var valueIndex = 0
        var i = format.startIndex
        while i < format.endIndex {
            if format[i] == "#" || format[i] == "." || format[i] == "+" || format[i] == "-" || format[i] == "*" || format[i] == "$" || format[i] == "," {
                var mask = ""
                while i < format.endIndex {
                    let ch = format[i]
                    if ch == "#" || ch == "." || ch == "+" || ch == "-" || ch == "*" || ch == "$" || ch == "," || ch == "\\" {
                        mask.append(ch)
                        i = format.index(after: i)
                    } else {
                        break
                    }
                }
                let value: QBValue
                if valueIndex < values.count {
                    value = try await evaluate(values[valueIndex])
                    valueIndex += 1
                } else {
                    value = .integer(0)
                }
                result += applyNumericMask(mask, value: value.asDouble)
            } else if format[i] == "&" {
                i = format.index(after: i)
                let value: QBValue
                if valueIndex < values.count {
                    value = try await evaluate(values[valueIndex])
                    valueIndex += 1
                } else {
                    value = .string("")
                }
                result += value.asString
            } else if format[i] == "\\" {
                // fixed-length string field \...\\
                var width = 2
                i = format.index(after: i)
                while i < format.endIndex && format[i] == " " {
                    width += 1
                    i = format.index(after: i)
                }
                if i < format.endIndex && format[i] == "\\" {
                    i = format.index(after: i)
                }
                let value: String
                if valueIndex < values.count {
                    value = try await evaluate(values[valueIndex]).asString
                    valueIndex += 1
                } else {
                    value = ""
                }
                result += String(value.padding(toLength: width, withPad: " ", startingAt: 0).prefix(width))
            } else {
                result.append(format[i])
                i = format.index(after: i)
            }
        }
        return result
    }

    private func applyNumericMask(_ mask: String, value: Double) -> String {
        let hasDecimal = mask.contains(".")
        if !hasDecimal {
            let width = mask.filter { $0 == "#" || $0 == "*" }.count
            let text = String(format: "%.0f", value.rounded())
            if width <= 0 { return text }
            if text.count >= width { return text }
            return String(repeating: " ", count: width - text.count) + text
        }
        let parts = mask.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let intWidth = parts.first?.filter { $0 == "#" || $0 == "*" }.count ?? 0
        let fracWidth = parts.count > 1 ? parts[1].filter { $0 == "#" || $0 == "*" }.count : 0
        let format = "%\(intWidth + (fracWidth > 0 ? fracWidth + 1 : 0)).\(fracWidth)f"
        var text = String(format: format, value)
        if text.count < intWidth + (fracWidth > 0 ? fracWidth + 1 : 0) {
            text = String(repeating: " ", count: max(0, intWidth + fracWidth + 1 - text.count)) + text
        }
        return text
    }

    private func executeInput(prompt: String, variables: [Expr]) async throws {
        // One line may answer several variables: `INPUT A, B` accepts "3, 4".
        var pending: [String] = []
        for (index, variable) in variables.enumerated() {
            if pending.isEmpty {
                let line = try await readLine(prompt: prompt)
                pending = index + 1 < variables.count
                    ? line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
                    : [line]
            }
            let isLast = index + 1 == variables.count
            let response = isLast ? pending.joined(separator: ",") : pending.removeFirst()
            try await assign(variable, value: inputValue(response, for: variable))
        }
    }

    /// Asks the user, then echoes the question and the answer like a real screen would.
    private func readLine(prompt: String) async throws -> String {
        let response = try await input?.prompt(prompt) ?? ""
        output?.echoInput(prompt: prompt, response: response)
        return response
    }

    private func inputValue(_ response: String, for variable: Expr) -> QBValue {
        let type: QBType = switch variable {
        case .variable(let name, let type), .arrayElement(let name, let type, _):
            type == .variant ? environment.declaredType(of: name) : type
        default: .variant
        }
        let trimmed = response.trimmingCharacters(in: .whitespaces)
        switch type {
        case .string, .userType: return .string(response)
        case .variant: return Double(trimmed).map { .from($0, type: .variant) } ?? .integer(0)
        default: return .from(Double(trimmed) ?? 0, type: type)
        }
    }

    private func assign(_ target: Expr, value: QBValue) async throws {
        switch target {
        case .variable(let name, let type):
            if let procedure = frame.procedure, procedure.kind == .function, name == procedure.name {
                frame.returnValue = try environment.coerce(value, to: procedure.returnType, name: name)
                return
            }
            try environment.setVariable(name, value: value, type: type)
        case .fieldAccess(let base, let field):
            let base = try await withFixedSubscripts(base)
            // Rebuild the record from the inside out, so A(3).POS.X works at any depth.
            let record = try environment.updating(try await evaluate(base), field: field, to: value)
            try await assign(base, value: record)
        case .arrayElement(let name, let type, let indices):
            try environment.setArray(name, indices: try await evaluateIndices(indices), value: value, type: type)
        default:
            throw QBError.runtime("Only a variable can stand left of =")
        }
    }

    /// Subscripts may call functions, so they are worked out once before a record is read and stored.
    private func withFixedSubscripts(_ target: Expr) async throws -> Expr {
        switch target {
        case .fieldAccess(let base, let field):
            return .fieldAccess(try await withFixedSubscripts(base), field)
        case .arrayElement(let name, let type, let indices):
            return .arrayElement(name, type, try await evaluateIndices(indices).map { .integer($0) })
        default:
            return target
        }
    }

    public func evaluate(_ expr: Expr) async throws -> QBValue {
        switch expr {
        case .integer(let v): return .integer(v)
        case .float(let v): return .single(v)
        case .string(let v): return .string(v)
        case .variable(let name, _):
            return try environment.getVariable(name)
        case .arrayElement(let name, _, let args):
            return try environment.getArray(name, indices: try await evaluateIndices(args))
        case .fieldAccess(let base, let field):
            guard case .record(_, let fields) = try await evaluate(base) else {
                throw QBError.runtime("Only variables declared AS a TYPE have fields")
            }
            guard let value = fields[field] else {
                throw QBError.runtime("Unknown field \(field)")
            }
            return value
        case .unary(let op, let rhs):
            let value = try await evaluate(rhs)
            switch op {
            case .neg:
                if case .double(let number) = value { return .double(-number) }
                return .from(-(try Self.number(value)), type: .variant)
            case .not:
                if case .bool(let flag) = value { return .bool(!flag) }
                return .integer(~value.asInt)
            }
        case .binary(let op, let lhs, let rhs):
            return try Self.apply(op, try await evaluate(lhs), try await evaluate(rhs))
        case .function(let name, let args):
            return try await evaluateFunction(name, args: args)
        case .functionName(let name):
            if let current = frame.procedure, current.kind == .function, current.name == name {
                return frame.returnValue ?? defaultValue(for: current.returnType)
            }
            return try await evaluateFunction(name, args: [])
        }
    }

    private static func number(_ value: QBValue) throws -> Double {
        switch value {
        case .string: throw QBError.runtime("Type mismatch: text cannot be used as a number")
        case .record: throw QBError.runtime("Type mismatch: use a field of the record")
        default: return value.asDouble
        }
    }

    private static func apply(_ op: BinaryOp, _ left: QBValue, _ right: QBValue) throws -> QBValue {
        switch op {
        case .eq, .ne, .lt, .le, .gt, .ge:
            return .bool(try compare(op, left, right))
        case .and, .or, .xor, .eqv, .imp:
            return try applyLogical(op, left, right)
        case .add:
            if case .string(let l) = left, case .string(let r) = right { return .string(l + r) }
        default:
            break
        }

        let l = try number(left)
        let r = try number(right)
        let result: Double
        switch op {
        case .add: result = l + r
        case .sub: result = l - r
        case .mul: result = l * r
        case .div:
            guard r != 0 else { throw QBError.runtime("Division by zero") }
            result = l / r
        case .pow:
            guard l != 0 || r >= 0 else { throw QBError.runtime("Division by zero") }
            result = pow(l, r)
            guard !result.isNaN else { throw QBError.runtime("Illegal function call: root of a negative number") }
        case .intDiv, .mod:
            // Both round their operands to whole numbers first.
            let divisor = right.asInt
            guard divisor != 0 else { throw QBError.runtime("Division by zero") }
            if op == .mod { return .integer(left.asInt.remainderReportingOverflow(dividingBy: divisor).partialValue) }
            let (quotient, overflow) = left.asInt.dividedReportingOverflow(by: divisor)
            guard !overflow else { throw QBError.runtime("Overflow: the number is too large") }
            return .integer(quotient)
        default: result = 0
        }
        guard result.isFinite else { throw QBError.runtime("Overflow: the number is too large") }
        if case .double = left { return .double(result) }
        if case .double = right { return .double(result) }
        return .from(result, type: .variant)
    }

    private static func compare(_ op: BinaryOp, _ left: QBValue, _ right: QBValue) throws -> Bool {
        if case .string(let l) = left, case .string(let r) = right {
            // Plain character order, as in QuickBASIC
            return ordered(op, l == r, l.unicodeScalars.lexicographicallyPrecedes(r.unicodeScalars))
        }
        if case .string = left, op != .eq, op != .ne { _ = try number(left) }
        if case .string = right, op != .eq, op != .ne { _ = try number(right) }
        // Mixed text and number equality is tolerated: "5" = 5
        let l = left.asDouble
        let r = right.asDouble
        return ordered(op, l == r, l < r)
    }

    private static func ordered(_ op: BinaryOp, _ isEqual: Bool, _ isLess: Bool) -> Bool {
        switch op {
        case .eq: isEqual
        case .ne: !isEqual
        case .lt: isLess
        case .le: isLess || isEqual
        case .gt: !isLess && !isEqual
        default: !isLess
        }
    }

    /// Logical operators work on bits. True is -1 (all bits set), so they combine conditions too.
    private static func applyLogical(_ op: BinaryOp, _ left: QBValue, _ right: QBValue) throws -> QBValue {
        _ = try number(left)
        _ = try number(right)
        let l = left.asInt
        let r = right.asInt
        let bits = switch op {
        case .and: l & r
        case .or: l | r
        case .xor: l ^ r
        case .eqv: ~(l ^ r)
        default: ~l | r
        }
        if case .bool = left, case .bool = right { return .bool(bits != 0) }
        return .integer(bits)
    }

    private func evaluateFunction(_ name: String, args: [Expr]) async throws -> QBValue {
        let upper = name
        if let procedure = procedures[upper], procedure.definition.kind == .function {
            return try await call(procedure, args: args)
        }

        // Zero-arg builtins may not evaluate args
        switch upper {
        case "TIMER":
            return .double(environment.timerSeconds())
        case "DATE", "DATE$":
            let f = DateFormatter()
            f.dateFormat = "MM-dd-yyyy"
            return .string(f.string(from: Date()))
        case "TIME", "TIME$":
            let f = DateFormatter()
            f.dateFormat = "HH:mm:ss"
            return .string(f.string(from: Date()))
        case "INKEY", "INKEY$":
            return .string(environment.pollKey())
        default:
            break
        }

        let evaluated = try await evaluateAll(args)
        let required = Self.requiredArguments[upper] ?? 1
        guard evaluated.count >= required || upper == "RND" else {
            throw QBError.runtime("\(upper) needs \(required) argument(s)")
        }
        if Self.numericFunctions.contains(upper) { _ = try Self.number(evaluated[0]) }
        switch upper {
        case "ABS":
            if case .double(let v) = evaluated[0] { return .double(abs(v)) }
            return QBValue.from(abs(evaluated[0].asDouble), type: .variant)
        case "INT": return QBValue.from(floor(evaluated[0].asDouble), type: .variant)
        case "SGN":
            let v = evaluated[0].asDouble
            return .integer(v > 0 ? 1 : (v < 0 ? -1 : 0))
        case "SQR":
            guard evaluated[0].asDouble >= 0 else {
                throw QBError.runtime("Illegal function call: SQR of a negative number")
            }
            return QBValue.from(sqrt(evaluated[0].asDouble), type: .variant)
        case "SIN": return QBValue.from(sin(evaluated[0].asDouble), type: .variant)
        case "COS": return QBValue.from(cos(evaluated[0].asDouble), type: .variant)
        case "TAN": return QBValue.from(tan(evaluated[0].asDouble), type: .variant)
        case "RND":
            if evaluated.isEmpty {
                return .single(environment.nextRandom())
            }
            let n = evaluated[0].asDouble
            if n == 0 {
                return .single(environment.lastRandom)
            }
            if n < 0 {
                environment.seedRandom(evaluated[0].asInt)
                return .single(environment.nextRandom())
            }
            // RND(1) is the usual fraction; RND(6) is an extension that rolls 1 to 6.
            guard n > 1 else { return .single(environment.nextRandom()) }
            return .integer(Int(environment.nextRandom() * Double(evaluated[0].asInt)) + 1)
        case "EXP":
            let result = exp(evaluated[0].asDouble)
            guard result.isFinite else { throw QBError.runtime("Overflow: the number is too large") }
            return QBValue.from(result, type: .variant)
        case "LOG":
            guard evaluated[0].asDouble > 0 else {
                throw QBError.runtime("Illegal function call: LOG needs a number above zero")
            }
            return QBValue.from(log(evaluated[0].asDouble), type: .variant)
        case "ATN": return QBValue.from(atan(evaluated[0].asDouble), type: .variant)
        case "FIX": return QBValue.from(evaluated[0].asDouble.rounded(.towardZero), type: .variant)
        case "CINT": return .integer(evaluated[0].asInt)
        case "CDBL": return .double(evaluated[0].asDouble)
        case "CSNG": return .single(evaluated[0].asDouble)
        case "CLNG": return .long(evaluated[0].asInt)
        case "ASC":
            let s = evaluated[0].asString
            guard let first = s.unicodeScalars.first else { return .integer(0) }
            return .integer(Int(first.value))
        case "CHR", "CHR$":
            let code = ((evaluated[0].asInt % 256) + 256) % 256
            if let scalar = UnicodeScalar(code) {
                return .string(String(Character(scalar)))
            }
            return .string("")
        case "STR", "STR$": return .string(formatStr(evaluated[0]))
        case "VAL": return QBValue.from(Self.leadingNumber(in: evaluated[0].asString), type: .variant)
        case "LEN": return .integer(evaluated[0].asString.count)
        case "LEFT", "LEFT$":
            let s = evaluated[0].asString
            let n = max(0, evaluated[1].asInt)
            return .string(String(s.prefix(n)))
        case "RIGHT", "RIGHT$":
            let s = evaluated[0].asString
            let n = max(0, evaluated[1].asInt)
            return .string(String(s.suffix(n)))
        case "MID", "MID$":
            let s = evaluated[0].asString
            let start = max(1, evaluated[1].asInt)
            let length = evaluated.count > 2 ? max(0, evaluated[2].asInt) : s.count - start + 1
            let offset = start - 1
            guard offset < s.count else { return .string("") }
            let end = offset + min(length, s.count - offset)
            return .string(String(s[s.index(s.startIndex, offsetBy: offset)..<s.index(s.startIndex, offsetBy: end)]))
        case "UCASE", "UCASE$": return .string(evaluated[0].asString.uppercased())
        case "LCASE", "LCASE$": return .string(evaluated[0].asString.lowercased())
        case "LTRIM", "LTRIM$":
            return .string(evaluated[0].asString.replacingOccurrences(of: "^\\s+", with: "", options: .regularExpression))
        case "RTRIM", "RTRIM$":
            return .string(evaluated[0].asString.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression))
        case "SPACE", "SPACE$":
            let n = max(0, evaluated[0].asInt)
            return .string(String(repeating: " ", count: min(n, Self.maximumTextLength)))
        case "HEX", "HEX$":
            return .string(String(evaluated[0].asInt, radix: 16).uppercased())
        case "OCT", "OCT$":
            return .string(String(evaluated[0].asInt, radix: 8))
        case "INSTR":
            if evaluated.count == 2 {
                let start = evaluated[0].asString
                let needle = evaluated[1].asString
                if let range = start.range(of: needle) {
                    return .integer(start.distance(from: start.startIndex, to: range.lowerBound) + 1)
                }
                return .integer(0)
            }
            // INSTR(start, haystack, needle) or INSTR(haystack, needle) already handled
            if evaluated.count >= 3 {
                // QB: INSTR([start,] string1, string2)
                let maybeStart = evaluated[0]
                // Heuristic: if first is numeric-ish and second is string
                let startAt = max(1, maybeStart.asInt)
                let haystack = evaluated[1].asString
                let needle = evaluated[2].asString
                let offset = startAt - 1
                guard offset < haystack.count else { return .integer(0) }
                let slice = String(haystack[haystack.index(haystack.startIndex, offsetBy: offset)...])
                if let range = slice.range(of: needle) {
                    return .integer(offset + slice.distance(from: slice.startIndex, to: range.lowerBound) + 1)
                }
                return .integer(0)
            }
            return .integer(0)
        case "STRING", "STRING$":
            let count = max(0, evaluated[0].asInt)
            let ch: String
            if evaluated.count > 1 {
                if case .string = evaluated[1] {
                    ch = evaluated[1].asString.first.map(String.init) ?? " "
                } else {
                    let code = ((evaluated[1].asInt % 256) + 256) % 256
                    ch = UnicodeScalar(code).map { String(Character($0)) } ?? " "
                }
            } else {
                ch = " "
            }
            return .string(String(repeating: ch, count: min(count, Self.maximumTextLength)))
        case "LBOUND":
            return .integer(try arrayArgument(args[0]).lbound(dimension: evaluated.count > 1 ? evaluated[1].asInt : 1))
        case "UBOUND":
            return .integer(try arrayArgument(args[0]).ubound(dimension: evaluated.count > 1 ? evaluated[1].asInt : 1))
        case "EOF":
            return .bool(try environment.fileStore.isAtEnd(evaluated[0].asInt))
        case "POINT":
            let (x, y) = screen.pixel(x: evaluated[0].asDouble, y: evaluated[1].asDouble)
            return .integer(screen.point(x: x, y: y))
        default:
            throw QBError.runtime("Unknown function \(upper)")
        }
    }

    private static let maximumTextLength = 1_000_000

    private static let requiredArguments: [String: Int] = [
        "LEFT": 2, "LEFT$": 2, "RIGHT": 2, "RIGHT$": 2, "MID": 2, "MID$": 2,
        "INSTR": 2, "STRING": 1, "STRING$": 1, "POINT": 2
    ]

    private static let numericFunctions: Set<String> = [
        "ABS", "INT", "SGN", "SQR", "SIN", "COS", "TAN", "EXP", "LOG", "ATN", "FIX",
        "CINT", "CDBL", "CSNG", "CLNG"
    ]

    /// VAL reads as much of the text as looks like a number: VAL("12 apples") is 12.
    private static func leadingNumber(in text: String) -> Double {
        let compact = text.filter { !$0.isWhitespace }
        guard let match = compact.firstMatch(of: /^[+-]?(\d+\.?\d*|\.\d+)([eEdD][+-]?\d+)?/) else { return 0 }
        let number = match.output.0.uppercased().replacingOccurrences(of: "D", with: "E")
        return Double(number) ?? Double(number + "0") ?? 0
    }

    private func arrayArgument(_ expr: Expr) throws -> QBArray {
        switch expr {
        case .variable(let name, _), .arrayElement(let name, _, _):
            if let array = environment.array(named: name) { return array }
            throw QBError.runtime("Array \(name) is not DIMensioned")
        default:
            throw QBError.runtime("LBOUND and UBOUND need an array")
        }
    }

    /// PRINT keeps room for the sign and leaves a space after every number.
    private func printed(_ value: QBValue) -> String {
        if case .string(let text) = value { return text }
        return formatStr(value) + " "
    }

    /// STR$ keeps a leading space where a minus sign would be.
    private func formatStr(_ value: QBValue) -> String {
        if case .string(let text) = value { return text }
        return value.asDouble >= 0 ? " \(value.asString)" : value.asString
    }

    private func evaluateIndices(_ indices: [Expr]) async throws -> [Int] {
        try await evaluateAll(indices).map(\.asInt)
    }

    private func evaluateAll(_ args: [Expr]) async throws -> [QBValue] {
        var result: [QBValue] = []
        for arg in args {
            result.append(try await evaluate(arg))
        }
        return result
    }
}

/// The running state of the main program or of one procedure call.
private final class Frame {
    let code: CompiledCode
    let procedure: ProcedureDef?
    var loops: [LoopState?]
    var selectors: [QBValue?]
    var returnStack: [Int] = []
    var returnValue: QBValue?

    init(code: CompiledCode, procedure: ProcedureDef?) {
        self.code = code
        self.procedure = procedure
        loops = Array(repeating: nil, count: code.loopCount)
        selectors = Array(repeating: nil, count: code.selectCount)
    }
}

private struct LoopState {
    let end: Double
    let step: Double
}

private struct CompiledProcedure {
    let definition: ProcedureDef
    let code: CompiledCode
}
