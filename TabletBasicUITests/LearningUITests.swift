import XCTest

/// Walks through an exercise the way a learner does.
@MainActor
final class LearningUITests: XCTestCase {
    private var app: XCUIApplication!

    @MainActor
    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["UI_TESTING"]
        app.launch()
    }

    func testSolveTheFirstExercise() throws {
        app.buttons["welcomeLearn"].tap()
        let start = app.buttons["startExercise"]
        if !start.waitForExistence(timeout: 3) {
            app.staticTexts["Hello, World!"].firstMatch.tap()
            XCTAssertTrue(start.waitForExistence(timeout: 3))
        }
        while !start.isHittable { app.swipeUp() }
        start.tap()

        let check = app.buttons["exerciseCheck"]
        XCTAssertTrue(check.waitForExistence(timeout: 5))
        app.buttons["exerciseReset"].tap()
        check.tap()
        let result = app.staticTexts["exerciseResult"]
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        XCTAssertTrue(result.label.contains("Goodbye!"), result.label)

        let editor = app.textViews["sourceEditor"]
        editor.tap()
        // The first tap of a test may only bring up the keyboard; below the text it goes to the end.
        let lastLine = app.staticTexts["Line 4, column 1"]
        if !lastLine.waitForExistence(timeout: 2) {
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        }
        XCTAssertTrue(lastLine.waitForExistence(timeout: 3))
        editor.typeText("print \"Goodbye!\"\n")
        XCTAssertTrue((editor.value as? String)?.contains("PRINT \"Goodbye!\"") == true, "keywords become capitals")
        check.tap()
        XCTAssertTrue(app.buttons["exerciseNext"].waitForExistence(timeout: 5), result.label)
        app.buttons["exerciseNext"].tap()
        XCTAssertTrue(app.staticTexts["CHAPTER 2"].waitForExistence(timeout: 5))
    }

    func testTorusDemoFromWelcome() throws {
        app.buttons["welcomeDemo"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["graphicsScreen"].waitForExistence(timeout: 10))
        let output = app.staticTexts["programOutput"]
        XCTAssertTrue(output.waitForExistence(timeout: 20))
        XCTAssertTrue(output.label.contains("Torus complete"), output.label)
        app.buttons["returnToEditor"].tap()
        XCTAssertTrue(app.textViews["sourceEditor"].waitForExistence(timeout: 3))
    }
}
