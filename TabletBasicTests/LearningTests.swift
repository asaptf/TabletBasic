import XCTest
@testable import QBEngine
@testable import TabletBasic

final class LearningTests: XCTestCase {
    private var suiteName = ""
    private var defaults = UserDefaults.standard

    override func setUp() {
        super.setUp()
        suiteName = "tabletbasic.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func lesson(_ id: String) throws -> Lesson {
        try XCTUnwrap(LessonCatalog.all.first { $0.id == id })
    }

    // MARK: - Exercises

    func testEveryChapterHasAnExerciseThatOnlyItsSolutionPasses() async {
        XCTAssertEqual(Set(ExerciseCatalog.exercises.keys), Set(LessonCatalog.all.map(\.id)))
        for lesson in LessonCatalog.all {
            let starter = await ExerciseChecker.check(lesson.exercise.starter, for: lesson.exercise)
            XCTAssertFalse(starter.passed, "\(lesson.id) is solved before the learner starts")
            XCTAssertNil(starter.errorLine, "\(lesson.id) starter does not run: \(starter.message)")

            let solution = await ExerciseChecker.check(lesson.exercise.solution, for: lesson.exercise)
            XCTAssertTrue(solution.passed, "\(lesson.id): \(solution.message)")

            let empty = await ExerciseChecker.check("", for: lesson.exercise)
            XCTAssertFalse(empty.passed, "\(lesson.id) accepts an empty program")
            XCTAssertFalse(lesson.exercise.hints.isEmpty, lesson.id)
        }
    }

    func testCheckIgnoresLetterCaseAndSpacing() async throws {
        let result = await ExerciseChecker.check(
            "PRINT \"hello, basic!\"\nPRINT\nPRINT \"  GOODBYE! \"",
            for: try lesson("01-hello").exercise
        )
        XCTAssertTrue(result.passed, result.message)
    }

    func testFixedAnswerFailsTheSecondCase() async throws {
        let result = await ExerciseChecker.check(
            "INPUT W\nINPUT L\nPRINT \"Area: 12\"",
            for: try lesson("03-math").exercise
        )
        XCTAssertFalse(result.passed)
        XCTAssertTrue(result.message.contains("When I type 2.5, 6"), result.message)
        XCTAssertTrue(result.message.contains("Area: 15"), result.message)
        XCTAssertFalse(result.isError)
        XCTAssertEqual(result.printed, "Area: 12\n", "the learner sees what the program printed")
    }

    func testRightResultWithoutTheTopicIsNotEnough() async throws {
        for comment in ["' FOR", "\u{2019} FOR"] {
            let source = "PRINT 5: PRINT 4: PRINT 3: PRINT 2: PRINT 1\nPRINT \"Liftoff!\" \(comment)"
            let result = await ExerciseChecker.check(source, for: try lesson("05-for").exercise)
            XCTAssertFalse(result.passed)
            XCTAssertTrue(result.message.contains("FOR"), result.message)
        }
    }

    func testEndlessLoopAndEndlessInputAreReported() async throws {
        let loop = await ExerciseChecker.check("DO\nLOOP", for: try lesson("05-for").exercise)
        XCTAssertTrue(loop.message.contains("did not finish"), loop.message)
        let input = await ExerciseChecker.check("DO\nINPUT N\nLOOP", for: try lesson("07-do").exercise)
        XCTAssertTrue(input.message.contains("asked for INPUT more often"), input.message)
    }

    func testErrorsNameTheLine() async throws {
        let result = await ExerciseChecker.check(
            "PRINT \"Hello, BASIC!\"\nPRIMT \"Goodbye!\"",
            for: try lesson("01-hello").exercise
        )
        XCTAssertEqual(result.errorLine, 2)
        XCTAssertTrue(result.isError)
        XCTAssertTrue(result.message.contains("PRINT"), result.message)
    }

    // MARK: - Learning flow

    @MainActor
    func testSolvingAnExerciseIsRememberedAndLeadsToTheNextChapter() async throws {
        let progress = LessonProgressStore(defaults: defaults)
        let viewModel = IDEViewModel(session: SessionStore(defaults: defaults), progress: progress)
        let first = try lesson("01-hello")

        viewModel.startExercise(first)
        XCTAssertEqual(viewModel.documentName, "EXER01.BAS")
        await viewModel.checkExercise()
        XCTAssertEqual(viewModel.exerciseResult?.passed, false)
        XCTAssertEqual(viewModel.outputText, "Hello, BASIC!\n")
        XCTAssertFalse(progress.solvedIDs.contains(first.id))

        viewModel.sourceCode = first.exercise.solution
        await viewModel.checkExercise()
        XCTAssertEqual(viewModel.exerciseResult?.passed, true)
        XCTAssertTrue(progress.solvedIDs.contains(first.id))
        XCTAssertEqual(progress.nextLesson?.id, "02-variables")

        viewModel.openNextChapter()
        XCTAssertTrue(viewModel.showSurvivalGuide)
        XCTAssertEqual(viewModel.guideLessonID, "02-variables")
        viewModel.startExercise(try lesson("02-variables"))
        XCTAssertEqual(viewModel.outputText, "", "the last answer does not linger")
    }

    @MainActor
    func testUnfinishedAnswerComesBack() throws {
        let progress = LessonProgressStore(defaults: defaults)
        let viewModel = IDEViewModel(progress: progress)
        let first = try lesson("01-hello")

        viewModel.startExercise(first)
        viewModel.sourceCode = "PRINT \"half done\""
        viewModel.startExercise(try lesson("02-variables"))
        XCTAssertFalse(viewModel.canRestoreProgram, "answers are drafts, not lost programs")
        viewModel.startExercise(first)
        XCTAssertEqual(viewModel.sourceCode, "PRINT \"half done\"")

        viewModel.resetExercise()
        XCTAssertEqual(viewModel.sourceCode, first.exercise.starter)
        viewModel.undoEdit()
        XCTAssertEqual(viewModel.sourceCode, "PRINT \"half done\"")
    }

    func testChaptersDoneInOlderVersionsAreNotCountedAsSolved() {
        defaults.set(["01-hello"], forKey: LessonProgressStore.openedKey)
        let progress = LessonProgressStore(defaults: defaults)
        XCTAssertEqual(progress.openedIDs, ["01-hello"])
        XCTAssertTrue(progress.solvedIDs.isEmpty)
        XCTAssertEqual(progress.nextLesson?.id, "01-hello")
    }

    // MARK: - Keeping the user's work

    @MainActor
    func testReplacedUnsavedProgramCanBeRestored() throws {
        let store = SessionStore(defaults: defaults)
        let viewModel = IDEViewModel(session: store)
        viewModel.newFile()
        viewModel.sourceCode = "PRINT \"my work\""
        viewModel.loadSampleProgram(try XCTUnwrap(SampleProgramLibrary.all.first))
        XCTAssertTrue(viewModel.canRestoreProgram)

        // Also after the app was closed.
        let relaunched = IDEViewModel(session: store)
        relaunched.handleShortcut(.restorePrevious)
        XCTAssertEqual(relaunched.sourceCode, "PRINT \"my work\"")
        XCTAssertTrue(relaunched.isDocumentDirty)
        XCTAssertFalse(relaunched.canRestoreProgram, "the sample was not edited, so nothing is left to restore")
    }

    @MainActor
    func testOpenProgramSurvivesRelaunch() throws {
        let store = SessionStore(defaults: defaults)
        let progress = LessonProgressStore(defaults: defaults)
        let viewModel = IDEViewModel(session: store, progress: progress)
        viewModel.startExercise(try lesson("05-for"))
        viewModel.sourceCode = "PRINT 5"
        viewModel.saveSession()

        let relaunched = IDEViewModel(session: store, progress: progress)
        XCTAssertEqual(relaunched.sourceCode, "PRINT 5")
        XCTAssertEqual(relaunched.activeLesson?.id, "05-for")
        XCTAssertTrue(relaunched.continuesProgram)
    }

    // MARK: - Editor

    @MainActor
    func testHighlighterHandlesNumbersThatStartWithADot() {
        let font = UIFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        for source in ["X = .5", ".", "X = 1.2.3", "X = ..5", "10 .5"] {
            let result = BasicSyntaxHighlighter.attributedString(from: source, font: font, lineHeight: 18)
            XCTAssertEqual(result.string, source)
        }
    }

    func testKeywordsTurnToCapitalsOutsideTextAndComments() {
        let source = "print \"print me\"; left$(n$, 2) ' then end\nfor i = 1 to 3\nrem for me"
        XCTAssertEqual(
            BasicSyntaxHighlighter.capitalizingKeywords(in: source, line: 1),
            "PRINT \"print me\"; LEFT$(n$, 2) ' then end\nfor i = 1 to 3\nrem for me"
        )
        XCTAssertTrue(BasicSyntaxHighlighter.capitalizingKeywords(in: source, line: 2).contains("FOR i = 1 TO 3"))
        XCTAssertTrue(BasicSyntaxHighlighter.capitalizingKeywords(in: source, line: 3).hasSuffix("REM for me"))
        XCTAssertEqual(BasicSyntaxHighlighter.capitalizingKeywords(in: source, line: 9), source)
    }

    func testCapitalsLeaveTheProgramsOwnWordsAlone() {
        for line in ["PRINT \u{201C}if then\u{201D}", "DATA red, green, next", "PRINT \"a \"\"for\"\" b\"", "X = 1 \u{2019} for me"] {
            XCTAssertEqual(BasicSyntaxHighlighter.capitalizingKeywords(in: line, line: 1), line)
        }
    }

    @MainActor
    func testEditingASolvedAnswerAllowsAnotherCheck() async throws {
        let viewModel = IDEViewModel(progress: LessonProgressStore(defaults: defaults))
        let hello = try lesson("01-hello")
        viewModel.startExercise(hello)
        viewModel.sourceCode = hello.exercise.solution
        await viewModel.checkExercise()
        XCTAssertEqual(viewModel.exerciseResult?.passed, true)

        viewModel.sourceCode += "\nPRINT 1"
        XCTAssertNil(viewModel.exerciseResult)
        XCTAssertTrue(viewModel.solvedIDs.contains(hello.id))
    }

    @MainActor
    func testReopeningTheOpenExerciseKeepsTheLatestEdits() throws {
        let viewModel = IDEViewModel(progress: LessonProgressStore(defaults: defaults))
        let hello = try lesson("01-hello")
        viewModel.startExercise(hello)
        viewModel.sourceCode = "PRINT \"just typed\""
        viewModel.startExercise(hello)
        XCTAssertEqual(viewModel.sourceCode, "PRINT \"just typed\"")
    }

    @MainActor
    func testBareSleepOffersKeysToTap() async throws {
        let viewModel = IDEViewModel(progress: LessonProgressStore(defaults: defaults))
        viewModel.sourceCode = "SLEEP\nPRINT \"Done\""
        viewModel.runProgram()
        for _ in 0..<100 where !viewModel.readsKeys { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(viewModel.readsKeys)
        XCTAssertEqual(viewModel.statusMessage, "Press a key to continue")

        viewModel.injectKey(" ")
        for _ in 0..<100 where viewModel.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(viewModel.outputText, "Done\n")
        XCTAssertEqual(viewModel.statusMessage, "Ready")
    }

    func testNewLineKeepsIndentation() {
        let text = "FOR I = 1 TO 3\n    PRINT I" as NSString
        XCTAssertEqual(EditorAssist.indentation(in: text, at: text.length), "    ")
        XCTAssertEqual(EditorAssist.indentation(in: text, at: 5), "")
        XCTAssertEqual(EditorAssist.indentation(in: text, at: 17), "  ")
    }

    func testOutputHeightFollowsTheDraggedBar() {
        XCTAssertEqual(LayoutMetrics.outputPaneHeight(totalHeight: 500, hasGraphics: false, fraction: 0.7), 350)
        XCTAssertEqual(LayoutMetrics.outputPaneHeight(totalHeight: 500, hasGraphics: true), 250)
        XCTAssertEqual(LayoutMetrics.outputPaneHeight(totalHeight: 500, hasGraphics: false, isEmpty: true), 80)
    }
}
