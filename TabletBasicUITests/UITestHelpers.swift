import XCTest

extension XCUIApplication {
    func tapMenuItem(menu: String, item: String) {
        let menuButton = buttons["menu\(menu)"]
        XCTAssertTrue(menuButton.waitForExistence(timeout: 3), "Missing menu \(menu)")
        menuButton.tap()
        let itemButton = buttons["menuItem_\(menu)_\(item)"].firstMatch
        XCTAssertTrue(itemButton.waitForExistence(timeout: 3), "Missing menu item \(menu) > \(item)")
        tapWhenReady(itemButton)
    }

    private func tapWhenReady(_ element: XCUIElement) {
        if element.isHittable {
            element.tap()
        } else {
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }
}
