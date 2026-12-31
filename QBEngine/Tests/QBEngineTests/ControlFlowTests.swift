import XCTest
@testable import QBEngine

/// Runs `source` and returns printed lines without surrounding blanks.
func runBasic(
    _ source: String,
    inputs: [String] = [],
    stepLimit: Int? = 200_000
) async -> (lines: [String], error: String?, interpreter: QBInterpreter) {
    let interpreter = QBInterpreter()
    let output = ConsoleOutputHandler()
    let input = QueueInputHandler(responses: inputs)
    interpreter.output = output
    interpreter.input = input
    interpreter.executor.stepLimit = stepLimit
    interpreter.executor.isSleepEnabled = false
    await interpreter.run(source)
    let lines = output.buffer
        .split(separator: "\n")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
    return (lines, interpreter.lastError, interpreter)
}

extension XCTestCase {
    func assertOutput(
        _ source: String, _ expected: [String], inputs: [String] = [],
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        let result = await runBasic(source, inputs: inputs)
        XCTAssertNil(result.error, file: file, line: line)
        XCTAssertEqual(result.lines, expected, file: file, line: line)
    }

    func assertError(
        _ source: String, contains text: String, atLine expectedLine: Int? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) async {
        let result = await runBasic(source)
        XCTAssertTrue(result.error?.contains(text) == true, result.error ?? "no error", file: file, line: line)
        if let expectedLine {
            XCTAssertEqual(result.interpreter.lastErrorLine, expectedLine, file: file, line: line)
        }
    }
}

final class ControlFlowTests: XCTestCase {
    func testPrintStartingWithNumberIsNotAFile() async {
        await assertOutput("PRINT 2 + 2\nPRINT 42\n? 7", ["4", "42", "7"])
    }

    func testLoopInsideSubRunsEveryIteration() async {
        await assertOutput("""
        Show
        SUB Show
          FOR I = 1 TO 3
            PRINT I;
          NEXT I
        END SUB
        """, ["1  2  3"])
    }

    func testLoopInsideBlockIf() async {
        await assertOutput("""
        A = 1
        IF A = 1 THEN
          FOR I = 1 TO 3
            PRINT I;
          NEXT I
        END IF
        """, ["1  2  3"])
    }

    func testLoopOnOneLine() async {
        await assertOutput("FOR I = 1 TO 3: PRINT I;: NEXT I", ["1  2  3"])
    }

    func testNestedBlockIfInsideLoopAndElseIf() async {
        await assertOutput("""
        FOR N = 1 TO 4
          IF N < 3 THEN
            IF N = 1 THEN
              PRINT "one"
            ELSE
              PRINT "two"
            END IF
          ELSEIF N = 3 THEN
            PRINT "three"
          ELSE
            PRINT "many"
          END IF
        NEXT N
        """, ["one", "two", "three", "many"])
    }

    func testExitForLeavesOnlyInnerLoop() async {
        await assertOutput("""
        FOR J = 1 TO 2
          FOR I = 1 TO 3
            IF I = 2 THEN EXIT FOR
          NEXT I
          PRINT J; I
        NEXT J
        """, ["1  2", "2  2"])
    }

    func testLoopsThatNeverStart() async {
        await assertOutput("""
        FOR I = 5 TO 1
          PRINT "bad"
        NEXT I
        WHILE 0
          PRINT "bad"
        WEND
        DO WHILE 0
          PRINT "bad"
        LOOP
        """, [])
    }

    func testNextClosesSeveralLoops() async {
        await assertOutput("""
        FOR A = 1 TO 2
          FOR B = 1 TO 2
            PRINT A * B;
        NEXT B, A
        """, ["1  2  2  4"])
    }

    func testLineNumbersDoNotCollideWithPositions() async {
        await assertOutput("""
        PRINT "a"
        FOR I = 1 TO 2
          PRINT I
        NEXT I
        END
        1 PRINT "bad"
        """, ["a", "1", "2"])
    }

    func testSelectCaseRangesComparisonsAndNesting() async {
        await assertOutput("""
        FOR N = 1 TO 12 STEP 5
          SELECT CASE N
            CASE 1 TO 5
              SELECT CASE N
                CASE 1: PRINT "one"
              END SELECT
            CASE 7, 8, IS = 6
              PRINT "six"
            CASE IS > 10
              PRINT "big"
            CASE ELSE
              PRINT "bad"
          END SELECT
        NEXT N
        """, ["one", "six", "big"])
    }

    func testRecursionReturnsValues() async {
        await assertOutput("""
        PRINT Fact(5)
        FUNCTION Fact (N)
          IF N <= 1 THEN
            Fact = 1
          ELSE
            Fact = N * Fact(N - 1)
          END IF
        END FUNCTION
        """, ["120"])
    }

    func testProcedureVariablesAreLocalUnlessShared() async {
        await assertOutput("""
        DIM SHARED TOTAL
        X = 5
        Change X, 1
        Hide
        PRINT X; TOTAL
        SUB Change (A, B)
          A = A + B
          TOTAL = 9
        END SUB
        SUB Hide
          X = 100
        END SUB
        """, ["6  9"])
    }

    func testArrayParametersAndRecordArrays() async {
        await assertOutput("""
        TYPE Tile
          X AS SINGLE
          TAG AS STRING
        END TYPE
        DIM T(3) AS Tile, N(4)
        Fill T(), N(), 3
        PRINT T(3).X; T(3).TAG; N(3)
        SUB Fill (A() AS Tile, B(), K)
          FOR I = 1 TO K
            A(I).X = I * 1.5
            A(I).TAG = "k"
            B(I) = I
          NEXT I
        END SUB
        """, ["4.5 k 3"])
    }

    func testTextAndNumberVariablesAreSeparate() async {
        await assertOutput("N$ = \"x\"\nN = 5\nPRINT N$; N", ["x 5"])
    }

    func testBitwiseLogicAndPrecedence() async {
        await assertOutput("""
        PRINT 6 AND 3
        PRINT 6 OR 1
        PRINT NOT 5
        PRINT -2 ^ 2
        PRINT 7 MOD 4 * 2
        PRINT &HFF; 1E3; .5
        """, ["2", "7", "-6", "-4", "7", "255  1000  0.5"])
    }

    func testWholeNumbersRoundInsteadOfTruncating() async {
        await assertOutput("A% = 2.7\nPRINT A%\nPRINT 7.6 \\ 2; INT(-2.5); FIX(-2.5)", ["3", "4 -3 -2"])
    }

    func testMathErrorsAreReportedInsteadOfCrashing() async {
        await assertError("PRINT 1\nX = 1 / 0", contains: "Division by zero", atLine: 2)
        await assertError("X = 5 MOD 0", contains: "Division by zero")
        await assertError("X = SQR(-1)", contains: "SQR")
        await assertError("X = 10 ^ 400", contains: "Overflow")
        await assertError("PRINT ABS()", contains: "ABS needs")
        await assertError("PRINT \"a\" + 5", contains: "Type mismatch")
        await assertOutput("PRINT 2 ^ 100", ["1.267651E+30"])
    }

    func testUnquotedDataEofAndMultipleInput() async {
        await assertOutput("""
        READ A$, B, C$
        PRINT A$; B; C$
        INPUT X, Y
        PRINT X + Y
        DATA New York, 5, "a, b"
        """, ["New York 5 a, b", "? 3, 4", "7"], inputs: ["3, 4"])
    }

    func testHelpfulSyntaxErrorsNameTheEditorLine() async {
        await assertError("PRINT 1\nPIRNT 2", contains: "Did you mean PRINT?", atLine: 2)
        await assertError("PRINT 1\n\nX = 5 6", contains: "Unexpected '6'", atLine: 3)
        await assertError("PRINT 1\nX = )", contains: "line 2", atLine: 2)
        await assertError("FOR I = 1 TO 3\nPRINT I", contains: "FOR without NEXT", atLine: 1)
        await assertError("IF 1 THEN\nPRINT I", contains: "without END IF", atLine: 1)
        await assertError("GOTO Nowhere", contains: "NOWHERE not found", atLine: 1)
        await assertError("A\nSUB A\nEND SUB\nSUB A\nEND SUB", contains: "Duplicate", atLine: 4)
    }

    func testNumbersArePrintedWithRoomForTheSign() async {
        let interpreter = QBInterpreter()
        let output = ConsoleOutputHandler()
        interpreter.output = output
        await interpreter.run("PRINT \"Age:\"; 16; \"years\"\nPRINT -5; \"C\"\nPRINT STR$(7); \"!\"")
        XCTAssertEqual(output.buffer, "Age: 16 years\n-5 C\n 7!\n")
    }

    func testCurlyQuotesFromTheKeyboardWork() async {
        await assertOutput("PRINT \u{201C}Hello: it\u{2019}s\u{201D}; 5 \u{2019} note", ["Hello: it\u{2019}s 5"])
        await assertOutput("PRINT \"a \u{201C}b\u{201D}\"", ["a \u{201C}b\u{201D}"])
        await assertOutput("INPUT \u{201C}Age\u{201D}; A: PRINT A", ["Age? 16", "16"], inputs: ["16"])
    }

    func testStepLimitStopsEndlessLoops() async {
        await assertError("DO\nLOOP", contains: "did not finish")
        await assertError("F\nSUB F\nF\nEND SUB", contains: "keeps calling itself")
    }

    func testImmediateModeSeesTheLastProgramsVariables() async {
        let interpreter = QBInterpreter()
        let output = ConsoleOutputHandler()
        interpreter.output = output
        await interpreter.run("TOTAL = 42\nDIM A(3)\nA(2) = 7")
        await interpreter.runImmediate("? TOTAL + A(2)")
        XCTAssertNil(interpreter.lastError)
        XCTAssertEqual(output.buffer, " 49 \n")
        await interpreter.run("PRINT TOTAL")
        XCTAssertEqual(output.buffer, " 49 \n 0 \n")
    }

    func testBreakpointInsideIfBlock() async {
        let interpreter = QBInterpreter()
        let output = ConsoleOutputHandler()
        interpreter.output = output
        interpreter.debugEnabled = true
        interpreter.breakpoints = [3]
        let task = Task { await interpreter.run("IF 1 THEN\nPRINT \"a\"\nPRINT \"b\"\nEND IF") }
        for _ in 0..<200 where !interpreter.isPaused {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(interpreter.isPaused)
        XCTAssertEqual(output.buffer, "a\n")
        interpreter.continueRunning()
        await task.value
        XCTAssertEqual(output.buffer, "a\nb\n")
    }

    // MARK: - Graphics

    func testScreenModesPaletteAndWindow() async {
        let result = await runBasic("""
        SCREEN 12
        WINDOW (-1, -1)-(1, 1)
        PSET (1, 1), 3
        PSET (-1, -1), 2
        WINDOW
        PALETTE 3, 63
        """)
        XCTAssertNil(result.error)
        let screen = result.interpreter.screen
        XCTAssertEqual(screen.width, 640)
        XCTAssertEqual(screen.height, 480)
        XCTAssertEqual(screen.point(x: 639, y: 0), 3)
        XCTAssertEqual(screen.point(x: 0, y: 479), 2)
        XCTAssertEqual(screen.colorAt(index: 3), QBColor(red: 255, green: 0, blue: 0))
        XCTAssertEqual(Array(screen.snapshot().rgba[(639 * 4)..<(640 * 4)]), [255, 0, 0, 255])
    }

    func testRelativeLinesBoxesAndArcs() async {
        let result = await runBasic("""
        SCREEN 13
        PSET (10, 10), 1
        LINE -(20, 10), 4
        LINE -STEP(0, 5), 5
        LINE (30, 30)-(40, 40), , B
        CIRCLE (100, 100), 20, 6, 0, 1.5708
        """)
        XCTAssertNil(result.error)
        let screen = result.interpreter.screen
        XCTAssertEqual(screen.point(x: 15, y: 10), 4)
        XCTAssertEqual(screen.point(x: 20, y: 14), 5)
        XCTAssertEqual(screen.point(x: 35, y: 30), 15)
        XCTAssertEqual(screen.point(x: 120, y: 100), 6)
        XCTAssertEqual(screen.point(x: 100, y: 80), 6)
        XCTAssertEqual(screen.point(x: 80, y: 100), 0, "a quarter arc must not reach the left side")
    }

    func testPagesDrawHiddenAndCopy() async {
        let result = await runBasic("""
        SCREEN 7, , 1, 0
        PSET (5, 5), 9
        """)
        let screen = result.interpreter.screen
        XCTAssertNil(result.error)
        XCTAssertEqual(screen.pixels[5 * 320 + 5], screen.colorAt(index: 0))
        screen.copyPage(from: 1, to: 0)
        XCTAssertEqual(screen.pixels[5 * 320 + 5], screen.colorAt(index: 9))
    }

    func testPutXorTwiceRestoresBackground() async {
        let result = await runBasic("""
        SCREEN 13
        LINE (0, 0)-(3, 3), 7, BF
        GET (0, 0)-(3, 3), S
        LINE (50, 50)-(60, 60), 2, BF
        PUT (52, 52), S
        PUT (52, 52), S
        LINE (700, 700)-(900, 900), 2, BF
        """)
        XCTAssertNil(result.error)
        XCTAssertEqual(result.interpreter.screen.point(x: 53, y: 53), 2)
    }

    func testUnsupportedScreenModeIsAnError() async {
        await assertError("SCREEN 42", contains: "SCREEN 42 is not available")
    }
}
