import Foundation

/// Variables of the main program or of one running procedure.
private struct VariableScope {
    struct Alias {
        let name: String
        /// Index into the scope stack, or `Environment.globalDepth`.
        let depth: Int
    }

    var values: [String: QBValue] = [:]
    var types: [String: QBType] = [:]
    var arrays: [String: QBArray] = [:]
    /// By-reference parameters, SHARED and STATIC names.
    var aliases: [String: Alias] = [:]
    /// Parameters passed by value or as arrays. They hide DIM SHARED variables of the same name.
    var parameters: Set<String> = []
}

/// Program state. Names are expected in the parser's canonical form: uppercase, `$` kept for text.
public final class Environment: @unchecked Sendable {
    fileprivate static let globalDepth = -1

    private var globals = VariableScope()
    private var scopes: [VariableScope] = []
    /// Names declared with DIM SHARED: visible in every procedure.
    private var sharedNames: Set<String> = []
    private var constants: [String: QBValue] = [:]
    private var defaultTypes: [Character: QBType] = [:]
    private var typeDefs: [String: TypeDef] = [:]
    private var dataItems: [QBValue] = []
    private var dataPointer = 0
    private var dataLineStarts: [(line: Int, index: Int)] = []
    private var dataLabelStarts: [String: Int] = [:]
    public var optionBase = 0
    public var randomSeed: UInt64 = 1
    public private(set) var lastRandom: Double = 0
    public let fileStore = FileStore()
    private var keyQueue: [String] = []
    private let keyLock = NSLock()

    public init() {
        seedRandom()
    }

    public func resetSession() {
        globals = VariableScope()
        scopes.removeAll()
        sharedNames.removeAll()
        constants.removeAll()
        defaultTypes.removeAll()
        typeDefs.removeAll()
        loadData([], lineStarts: [], labelStarts: [:])
        optionBase = 0
        keyLock.withLock { keyQueue.removeAll() }
        fileStore.closeAll()
    }

    // MARK: - Types

    /// Adds types; those of the last program stay known in the immediate window.
    public func registerTypes(_ defs: [String: TypeDef]) {
        typeDefs.merge(defs) { _, new in new }
    }

    public func defaultType(for name: String) -> QBType {
        guard !defaultTypes.isEmpty, let first = name.first else { return .variant }
        return defaultTypes[first] ?? .variant
    }

    public func setDefaultType(_ type: QBType, from start: Character, to end: Character) {
        guard let first = start.asciiValue, let last = end.asciiValue else { return }
        for code in min(first, last)...max(first, last) {
            defaultTypes[Character(UnicodeScalar(code))] = type
        }
    }

    /// - Parameter outer: records being built around this one, to find a type inside itself.
    private func makeRecord(typeName: String, outer: Set<String> = []) throws -> QBValue {
        guard !outer.contains(typeName) else {
            throw QBError.runtime("TYPE \(typeName) contains itself")
        }
        guard let def = typeDefs[typeName] else {
            throw QBError.runtime("Unknown type \(typeName)")
        }
        var fields: [String: QBValue] = [:]
        for field in def.fields {
            fields[field.name] = try initialValue(for: field.type, outer: outer.union([typeName]))
        }
        return .record(typeName: def.name, fields: fields)
    }

    private func initialValue(for type: QBType, outer: Set<String> = []) throws -> QBValue {
        if case .userType(let name) = type { return try makeRecord(typeName: name, outer: outer) }
        return defaultValue(for: type)
    }

    /// Returns `record` with one field replaced, converted to the field's declared type.
    public func updating(_ record: QBValue, field: String, to value: QBValue) throws -> QBValue {
        guard case .record(let typeName, var fields) = record else {
            throw QBError.runtime("Only variables declared AS a TYPE have fields")
        }
        guard let type = typeDefs[typeName]?.fields.first(where: { $0.name == field })?.type else {
            throw QBError.runtime("Unknown field \(field)")
        }
        fields[field] = try coerce(value, to: type, name: field)
        return .record(typeName: typeName, fields: fields)
    }

    // MARK: - Scopes

    public var callDepth: Int { scopes.count }

    public func pushScope() {
        scopes.append(VariableScope())
    }

    public func popScope() {
        _ = scopes.popLast()
    }

    /// Passes a caller's variable by reference. Call after `pushScope()`.
    public func bindParameter(name: String, aliasTo variable: String) {
        guard let current = scopes.indices.last else { return }
        scopes[current].aliases[name] = .init(name: variable, depth: current - 1)
    }

    public func bindParameter(name: String, type: QBType, value: QBValue) throws {
        guard let current = scopes.indices.last else { return }
        scopes[current].parameters.insert(name)
        scopes[current].types[name] = type
        scopes[current].values[name] = try coerce(value, to: type, name: name)
    }

    public func bindParameter(name: String, array: QBArray) {
        guard let current = scopes.indices.last else { return }
        scopes[current].parameters.insert(name)
        scopes[current].arrays[name] = array
    }

    public func bindShared(_ name: String) {
        guard let current = scopes.indices.last else { return }
        scopes[current].aliases[name] = .init(name: name, depth: Self.globalDepth)
    }

    /// STATIC variables live in the global scope under a name no program can spell.
    public func bindStatic(procedure: String, name: String) {
        guard let current = scopes.indices.last else { return }
        scopes[current].aliases[name] = .init(name: "\(procedure).\(name)", depth: Self.globalDepth)
    }

    /// Follows references to the scope that really stores the variable.
    private func resolve(_ name: String) -> VariableScope.Alias {
        var target = VariableScope.Alias(name: name, depth: scopes.count - 1)
        while target.depth >= 0 {
            if let alias = scopes[target.depth].aliases[target.name] {
                target = alias
            } else if sharedNames.contains(target.name), !scopes[target.depth].parameters.contains(target.name) {
                return .init(name: target.name, depth: Self.globalDepth)
            } else {
                break
            }
        }
        return target
    }

    private func withScope<T>(_ depth: Int, _ body: (inout VariableScope) throws -> T) rethrows -> T {
        depth < 0 ? try body(&globals) : try body(&scopes[depth])
    }

    // MARK: - Scalars

    public func defineConstant(_ name: String, value: QBValue) throws {
        guard constants.updateValue(value, forKey: name) == nil else {
            throw QBError.runtime("Constant \(name) already defined")
        }
    }

    public func isConstant(_ name: String) -> Bool { constants[name] != nil }

    /// The type given by DIM ... AS, or the DEFxxx default.
    public func declaredType(of name: String) -> QBType {
        let target = resolve(name)
        return withScope(target.depth) { $0.types[target.name] }
            ?? array(named: name)?.type
            ?? defaultType(for: name)
    }

    public func getVariable(_ name: String) throws -> QBValue {
        if let constant = constants[name] { return constant }
        let target = resolve(name)
        let stored = withScope(target.depth) { $0.values[target.name] }
        return stored ?? defaultValue(for: name.hasSuffix("$") ? .string : defaultType(for: name))
    }

    public func setVariable(_ name: String, value: QBValue, type: QBType) throws {
        guard constants[name] == nil else {
            throw QBError.runtime("Cannot assign to constant \(name)")
        }
        let target = resolve(name)
        let declared = withScope(target.depth) { $0.types[target.name] }
        let effective = declared ?? (type == .variant ? defaultType(for: name) : type)
        let converted = try coerce(value, to: effective, name: name)
        withScope(target.depth) { $0.values[target.name] = converted }
    }

    public func declare(_ name: String, type: QBType, shared: Bool) throws {
        if shared { sharedNames.insert(name) }
        let target = resolve(name)
        let value = try initialValue(for: type)
        withScope(target.depth) { scope in
            scope.types[target.name] = type == .variant ? nil : type
            scope.values[target.name] = value
        }
    }

    // MARK: - Arrays

    /// Arrays of the main program are also visible in procedures that have no array of that name.
    public func array(named name: String) -> QBArray? {
        let target = resolve(name)
        return withScope(target.depth) { $0.arrays[target.name] } ?? globals.arrays[name]
    }

    public func getArray(_ name: String, indices: [Int]) throws -> QBValue {
        guard let array = array(named: name) else {
            throw QBError.runtime("\(name)( ) is not a known function or a DIMensioned array")
        }
        return try array.get(indices)
    }

    public func setArray(_ name: String, indices: [Int], value: QBValue, type: QBType) throws {
        if array(named: name) == nil {
            // Using an array without DIM gives it subscripts up to 10, as in classic BASIC.
            try dimension(name, type: type, bounds: indices.flatMap { _ in [optionBase, 10] }, shared: false)
        }
        guard let array = array(named: name) else { return }
        try array.set(indices, value: try coerce(value, to: array.type, name: name))
    }

    public func dimension(_ name: String, type: QBType, bounds: [Int], shared: Bool) throws {
        if shared { sharedNames.insert(name) }
        let resolved = type == .variant ? defaultType(for: name) : type
        let array = try QBArray(type: resolved, bounds: bounds, initialValue: try initialValue(for: resolved))
        let target = resolve(name)
        withScope(target.depth) { $0.arrays[target.name] = array }
    }

    public func eraseArray(_ name: String) {
        let target = resolve(name)
        withScope(target.depth) { $0.arrays[target.name] = nil }
    }

    // MARK: - Keys

    public func injectKey(_ key: String) {
        keyLock.withLock { keyQueue.append(key) }
    }

    public func pollKey() -> String {
        keyLock.withLock { keyQueue.isEmpty ? "" : keyQueue.removeFirst() }
    }

    // MARK: - DATA

    public func loadData(_ items: [QBValue], lineStarts: [(line: Int, index: Int)], labelStarts: [String: Int]) {
        dataItems = items
        dataPointer = 0
        dataLineStarts = lineStarts
        dataLabelStarts = labelStarts
    }

    public func readNext() throws -> QBValue {
        guard dataPointer < dataItems.count else {
            throw QBError.runtime("Out of DATA")
        }
        defer { dataPointer += 1 }
        return dataItems[dataPointer]
    }

    public func restore(to target: JumpTarget?) throws {
        switch target {
        case nil:
            dataPointer = 0
        case .lineNumber(let line)?:
            dataPointer = dataLineStarts.first { $0.line >= line }?.index ?? dataItems.count
        case .label(let name)?:
            guard let index = dataLabelStarts[name] else {
                throw QBError.runtime("Label \(name) not found")
            }
            dataPointer = index
        }
    }

    // MARK: - Random numbers and time

    public func seedRandom(_ seed: Int? = nil) {
        if let seed {
            randomSeed = UInt64(truncatingIfNeeded: seed)
        } else {
            randomSeed = UInt64(Date().timeIntervalSince1970 * 1000)
        }
    }

    public func nextRandom() -> Double {
        randomSeed = randomSeed &* 1_103_515_245 &+ 12_345
        let value = Double(randomSeed % 32_768) / 32_768.0
        lastRandom = value
        return value
    }

    /// Seconds since midnight, like TIMER in QuickBASIC.
    public func timerSeconds() -> Double {
        let now = Date()
        return now.timeIntervalSince(Calendar.current.startOfDay(for: now))
    }

    // MARK: - Debugger

    /// `name` is what the user typed, so it may be lowercase or carry a numeric suffix.
    public func watchValue(name: String) -> String {
        let (key, _) = splitTypeSuffix(name)
        return (try? getVariable(key))?.asString ?? "0"
    }

    /// Converts a value to a declared type, or reports a type mismatch naming the variable.
    func coerce(_ value: QBValue, to type: QBType, name: String) throws -> QBValue {
        if case .string(let text) = value, type.isNumeric, Double(text) == nil {
            throw QBError.runtime("Type mismatch: \(name) holds a number, not text")
        }
        switch type {
        case .integer: return .integer(value.asInt)
        case .long: return .long(value.asInt)
        case .single: return .single(value.asDouble)
        case .double: return .double(value.asDouble)
        case .string: return .string(value.asString)
        case .variant: return value
        case .userType(let typeName):
            guard case .record(typeName, _) = value else {
                throw QBError.runtime("Type mismatch: \(name) needs a \(typeName) record")
            }
            return value
        }
    }
}

public final class QBArray: @unchecked Sendable {
    private static let maximumElements = 4_000_000
    public let type: QBType
    private let lowerBounds: [Int]
    private let upperBounds: [Int]
    private var storage: [QBValue]

    public init(type: QBType, bounds: [Int], initialValue: QBValue? = nil) throws {
        guard bounds.count % 2 == 0 else {
            throw QBError.runtime("Invalid DIM bounds")
        }
        self.type = type
        var lowers: [Int] = []
        var uppers: [Int] = []
        for i in stride(from: 0, to: bounds.count, by: 2) {
            guard bounds[i] <= bounds[i + 1] else {
                throw QBError.runtime("Subscript out of range: DIM from \(bounds[i]) TO \(bounds[i + 1])")
            }
            lowers.append(bounds[i])
            uppers.append(bounds[i + 1])
        }
        self.lowerBounds = lowers
        self.upperBounds = uppers
        var count = 1
        for (lower, upper) in zip(lowers, uppers) {
            let (span, isTooWide) = upper.subtractingReportingOverflow(lower)
            guard !isTooWide, span < Self.maximumElements, count * (span + 1) <= Self.maximumElements else {
                throw QBError.runtime("Array is too large")
            }
            count *= span + 1
        }
        self.storage = Array(repeating: initialValue ?? defaultValue(for: type), count: count)
    }

    public func get(_ indices: [Int]) throws -> QBValue {
        let offset = try computeOffset(indices)
        return storage[offset]
    }

    public func set(_ indices: [Int], value: QBValue) throws {
        let offset = try computeOffset(indices)
        storage[offset] = value
    }

    public func lbound(dimension: Int) throws -> Int {
        let index = dimension - 1
        guard index >= 0 && index < lowerBounds.count else {
            throw QBError.runtime("Invalid dimension")
        }
        return lowerBounds[index]
    }

    public func ubound(dimension: Int) throws -> Int {
        let index = dimension - 1
        guard index >= 0 && index < upperBounds.count else {
            throw QBError.runtime("Invalid dimension")
        }
        return upperBounds[index]
    }

    private func computeOffset(_ indices: [Int]) throws -> Int {
        guard indices.count == lowerBounds.count else {
            throw QBError.runtime("Wrong number of dimensions")
        }
        var offset = 0
        var multiplier = 1
        for i in (0..<indices.count).reversed() {
            let index = indices[i]
            let lower = lowerBounds[i]
            let upper = upperBounds[i]
            guard index >= lower && index <= upper else {
                throw QBError.runtime("Subscript out of range: \(index) is not in \(lower) TO \(upper)")
            }
            offset += (index - lower) * multiplier
            multiplier *= (upper - lower + 1)
        }
        return offset
    }
}

func defaultValue(for type: QBType) -> QBValue {
    switch type {
    case .integer: return .integer(0)
    case .long: return .long(0)
    case .single: return .single(0)
    case .double: return .double(0)
    case .string: return .string("")
    case .variant: return .integer(0)
    case .userType(let name): return .record(typeName: name, fields: [:])
    }
}
