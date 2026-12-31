import Foundation

public enum QBType: Sendable, Equatable, Hashable {
    case integer, long, single, double, string, variant
    case userType(String)
}

public enum JumpTarget: Sendable, Equatable {
    case lineNumber(Int)
    case label(String)
}

public indirect enum Expr: Sendable {
    case integer(Int)
    case float(Double)
    case string(String)
    case variable(String, QBType)
    case fieldAccess(Expr, String)
    case unary(UnaryOp, Expr)
    case binary(BinaryOp, Expr, Expr)
    case function(String, [Expr])
    /// A user's function named without parentheses: a call, or inside that function its value so far.
    case functionName(String)
    case arrayElement(String, QBType, [Expr])
}

public enum UnaryOp: String, Sendable {
    case neg, not
}

public enum BinaryOp: String, Sendable {
    case add, sub, mul, div, intDiv, pow, mod
    case eq, ne, lt, le, gt, ge
    case and, or, xor, eqv, imp
}

public enum PrintItem: Sendable {
    case expression(Expr)
    case separator(Separator)
    case tab(Expr?)
    case spc(Int)
    case using(format: String, values: [Expr])
}

public enum Separator: Sendable {
    case semicolon, comma
}

public enum CaseTest: Sendable {
    case value(Expr)
    case range(Expr, Expr)
    case compare(BinaryOp, Expr)
}

public struct CaseClause: Sendable {
    /// Any matching test selects the clause. Empty for `CASE ELSE`.
    public let tests: [CaseTest]
    public let isElse: Bool
    public let statements: [Statement]
    public let sourceLine: Int

    public init(tests: [CaseTest] = [], isElse: Bool = false, statements: [Statement], sourceLine: Int) {
        self.sourceLine = sourceLine
        self.tests = tests
        self.isElse = isElse
        self.statements = statements
    }
}

public struct TypeField: Sendable, Equatable {
    public let name: String
    public let type: QBType

    public init(name: String, type: QBType) {
        self.name = name.uppercased()
        self.type = type
    }
}

public struct TypeDef: Sendable, Equatable {
    public let name: String
    public let fields: [TypeField]

    public init(name: String, fields: [TypeField]) {
        self.name = name.uppercased()
        self.fields = fields
    }
}

/// A graphics coordinate, optionally relative to the last point: `STEP (dx, dy)`.
public struct PointExpr: Sendable {
    public let x: Expr
    public let y: Expr
    public let isStep: Bool

    public init(x: Expr, y: Expr, isStep: Bool = false) {
        self.x = x
        self.y = y
        self.isStep = isStep
    }
}

public struct DimItem: Sendable {
    public let name: String
    public let type: QBType
    /// Empty for scalars. A nil lower bound means "use OPTION BASE".
    public let bounds: [(lower: Expr?, upper: Expr)]

    public init(name: String, type: QBType, bounds: [(lower: Expr?, upper: Expr)]) {
        self.name = name
        self.type = type
        self.bounds = bounds
    }
}

public enum PutMode: Sendable {
    case pset, preset, and, or, xor
}

public enum LineBoxStyle: Sendable, Equatable {
    case none
    case box
    case filled
}

public enum FileMode: String, Sendable {
    case input, output, append, random
}

public indirect enum Statement: Sendable {
    case rem(String)
    case print([PrintItem])
    case printUsing(Expr, [Expr])
    case input([String], [Expr]?)
    case lineInput(String?, Expr)
    case letStmt(Expr, Expr)
    case ifStmt(Expr, [Statement], [Statement]?)
    case forLoop(String, QBType, Expr, Expr, Expr?, [Statement])
    case next([String])
    case whileLoop(Expr, [Statement])
    case wend
    case doLoop(DoMode, Expr?, [Statement])
    case loop(DoMode?)
    case exitFor, exitDo, exitWhile
    case goto(JumpTarget)
    case gosub(JumpTarget)
    case `return`
    case end, stop
    case dim([DimItem], shared: Bool)
    case erase([String])
    case defType(QBType, String, String?)
    case data([Expr])
    case read([Expr])
    case restore(JumpTarget?)
    case onGoto(Expr, [JumpTarget])
    case onGosub(Expr, [JumpTarget])
    case randomize(Expr?)
    case cls
    /// SCREEN mode, colorSwitch, activePage, visiblePage
    case screen([Expr?])
    case color(Expr?, Expr?)
    case locate(Expr?, Expr?)
    case pset(PointExpr, Expr?)
    case preset(PointExpr, Expr?)
    /// A nil start point continues from the last point: `LINE -(x, y)`.
    case line(PointExpr?, PointExpr, Expr?, LineBoxStyle)
    case circle(center: PointExpr, radius: Expr, color: Expr?, start: Expr?, end: Expr?, aspect: Expr?)
    case paint(PointExpr, Expr?, Expr?)
    case draw(Expr)
    case getSprite(PointExpr, PointExpr, String)
    case putSprite(PointExpr, String, PutMode)
    /// PALETTE with no arguments restores the default colors.
    case palette(Expr?, Expr?)
    /// WINDOW with no arguments restores pixel coordinates.
    case window(flipped: Bool, corners: [Expr])
    case pcopy(Expr, Expr)
    case constDecl([(String, QBType, Expr)])
    case swap(Expr, Expr)
    case optionBase(Int)
    case label(String)
    case midAssign(Expr, Expr, Expr?, Expr)
    case open(String, FileMode, Int)
    case close([Int]?)
    case printHash(Int, [PrintItem])
    case inputHash(Int, [Expr])
    case lineInputHash(Int, Expr)
    case shared([String])
    case `static`([String])
    case declare(String, ProcedureKind)
    case typeDef(TypeDef)
    case beep
    case sleep(Expr?)
    case assign(Expr, Expr)
    case selectCase(Expr, [CaseClause])
    case callProcedure(String, [Expr])
    case exitSub
    case exitFunction
    /// Start of an editor line inside a block body (IF / SELECT CASE).
    case lineMark(sourceLine: Int, lineNumber: Int?)
}

public indirect enum DoMode: Sendable {
    case top, bottom
    case until(Expr)
    case `while`(Expr)
}

public struct ProgramLine: Sendable {
    public let lineNumber: Int?
    public let statements: [Statement]
    public let sourceLine: Int

    public init(lineNumber: Int?, statements: [Statement], sourceLine: Int) {
        self.lineNumber = lineNumber
        self.statements = statements
        self.sourceLine = sourceLine
    }
}

public struct ParsedProgram: Sendable {
    public let lines: [ProgramLine]
    public let procedures: [String: ProcedureDef]
    public let typeDefs: [String: TypeDef]

    public init(
        lines: [ProgramLine],
        procedures: [String: ProcedureDef] = [:],
        typeDefs: [String: TypeDef] = [:]
    ) {
        self.lines = lines
        self.procedures = procedures
        self.typeDefs = typeDefs
    }
}
