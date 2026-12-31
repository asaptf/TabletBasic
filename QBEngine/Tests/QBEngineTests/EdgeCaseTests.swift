import XCTest
@testable import QBEngine

/// Programs that once crashed the app, lost statements or blamed the wrong line.
final class EdgeCaseTests: XCTestCase {
    func testTypeThatContainsItselfIsAnError() async {
        await assertError("""
        TYPE Node
            Child AS Node
        END TYPE
        DIM N AS Node
        """, contains: "NODE contains itself")
    }

    func testWholeNumberDivisionOverflowIsAnError() async {
        await assertError("PRINT (NOT &H7FFFFFFFFFFFFFFF) \\ -1", contains: "Overflow")
        await assertOutput("PRINT (NOT &H7FFFFFFFFFFFFFFF) MOD -1", ["0"])
    }

    func testHugeNumbersDoNotCrash() async {
        await assertOutput("PRINT USING \"###\"; 1E+30", ["1000000000000000019884624838656"])
        await assertError("DIM A(NOT &H7FFFFFFFFFFFFFFF TO 5)", contains: "too large")
    }

    func testStatementsAfterDataRun() async {
        await assertOutput("DATA 42: READ A: PRINT A", ["42"])
        await assertOutput("DATA \"A:B\", C D ' note\nREAD A$, B$: PRINT A$; B$", ["A:BC D"])
        await assertOutput("DATA \"A\"\"B\", \u{201C}x, y\u{201D}\nREAD A$, B$: PRINT A$; B$", ["A\"Bx, y"])
    }

    func testLineNumbersBeforeBlocks() async {
        await assertOutput("""
        10 X = 2
        20 IF X = 1 THEN
        30 PRINT "one"
        40 ELSEIF X = 2 THEN
        50 PRINT "two"
        60 END IF
        70 SELECT CASE X
        80 CASE 2
        90 PRINT "case two"
        100 END SELECT
        """, ["two", "case two"])
    }

    func testEOFEndsReadingAFile() async {
        await assertOutput("""
        OPEN "EDGE.TXT" FOR OUTPUT AS #1
        PRINT #1, "one"
        PRINT #1, "two"
        CLOSE #1
        OPEN "EDGE.TXT" FOR INPUT AS #1
        WHILE NOT EOF(1)
            LINE INPUT #1, L$
            PRINT L$
        WEND
        CLOSE #1
        """, ["one", "two"])
    }

    func testParameterHidesSharedVariableOfTheSameName() async {
        await assertOutput("""
        DIM SHARED X
        X = 12
        Show 3
        PRINT X
        SUB Show (X)
            PRINT X
            X = 5
        END SUB
        """, ["3", "12"])
    }

    func testRecordAssignmentEvaluatesTheSubscriptOnce() async {
        await assertOutput("""
        TYPE Spot
            X AS INTEGER
        END TYPE
        DIM SHARED N
        DIM T(3) AS Spot
        T(Idx()).X = 7
        PRINT N; T(1).X; T(2).X
        FUNCTION Idx ()
            N = N + 1
            Idx = N
        END FUNCTION
        """, ["1  7  0"])
    }

    func testFunctionWithoutParametersReadsItsOwnValue() async {
        await assertOutput("""
        PRINT Foo()
        PRINT Foo
        FUNCTION Foo ()
            Foo = 3
            Foo = Foo + 1
        END FUNCTION
        """, ["4", "4"])
    }

    func testImmediateWindowKnowsTheTypesOfTheProgram() async {
        let result = await runBasic("""
        TYPE Spot
            X AS INTEGER
        END TYPE
        DIM F AS Spot
        """)
        await result.interpreter.runImmediate("F.X = 3")
        XCTAssertNil(result.interpreter.lastError)
    }

    func testErrorsNameTheirOwnLine() async {
        let programs: [(source: String, line: Int)] = [
            ("X = 0\nIF X = 1 THEN\nPRINT 1\nELSEIF 1 / X = 2 THEN\nPRINT 2\nEND IF", 4),
            ("X = 0\nSELECT CASE 5\nCASE 1 / X\nPRINT 1\nEND SELECT", 3),
            ("PRINT F(3) / 0\nFUNCTION F (A)\nF = A\nEND FUNCTION", 1),
            ("PRINT F(0)\nFUNCTION F (A)\nF = 1 / A\nEND FUNCTION", 3)
        ]
        for program in programs {
            let result = await runBasic(program.source)
            XCTAssertEqual(result.interpreter.lastErrorLine, program.line, program.source)
        }
    }

    func testEveryStatementLineCanHoldABreakpoint() throws {
        let program = try QBInterpreter().parse("DO\nX = X + 1\nIF X = 1 THEN\nY = 1\nELSEIF X = 2 THEN Y = 2\nELSE\nEXIT DO\nEND IF\nLOOP")
        let starts = try ProgramCompiler.compile(program.lines).code.ops.filter(\.startsLine).map(\.sourceLine)
        XCTAssertEqual(starts, [1, 2, 3, 4, 5, 7, 9])
    }

    func testFractionalRndIsAFraction() async {
        await assertOutput("""
        FOR I = 1 TO 50
            R = RND(.4): IF R < 0 OR R >= 1 THEN PRINT "bad"
            R = RND(1): IF R < 0 OR R >= 1 THEN PRINT "bad"
            IF RND(.6) <> RND(.6) THEN D = 1
            R = RND(6): IF R < 1 OR R > 6 OR R <> INT(R) THEN PRINT "bad"
        NEXT I
        PRINT D
        """, ["1"])
    }
}
