import Foundation

/// One step of a flattened program. Jump targets are indices into `CompiledCode.ops`.
struct CompiledOp: Sendable {
    let kind: OpKind
    let sourceLine: Int
    /// True for the first op of an editor line: the debugger pauses there.
    let startsLine: Bool
}

enum OpKind: Sendable {
    case statement(Statement)
    case jump(Int)
    case jumpUnless(Expr, Int)
    case forInit(ForLoop, exit: Int)
    case forNext(ForLoop, body: Int)
    case selectBegin(Expr, slot: Int)
    case caseTest([CaseTest], slot: Int, miss: Int)
    case gosub(Int)
    case onJump(Expr, targets: [Int], isGosub: Bool)
    case returnFromGosub
}

struct ForLoop: Sendable {
    let variable: String
    let type: QBType
    let start: Expr
    let end: Expr
    let step: Expr?
    /// Where the running loop keeps its limit and step.
    let slot: Int
}

struct CompiledCode: Sendable {
    let ops: [CompiledOp]
    let loopCount: Int
    let selectCount: Int
}

/// DATA values in program order, with the positions RESTORE can jump to.
struct DataSection: Sendable {
    var items: [Expr] = []
    var lineStarts: [(line: Int, index: Int)] = []
    var labelStarts: [String: Int] = [:]
}
