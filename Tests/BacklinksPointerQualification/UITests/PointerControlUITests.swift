import CoreGraphics
import XCTest

final class PointerControlUITests: XCTestCase {
  @MainActor
  func testNativeButtonAcceptsCoordinateClick() {
    continueAfterFailure = false
    let app = XCUIApplication()
    app.launch()
    defer { app.terminate() }

    let button = app.buttons["pointer-input-control"]
    XCTAssertTrue(button.waitForExistence(timeout: 8))
    XCTAssertEqual(app.state, .runningForeground)
    XCTAssertTrue(button.isHittable)
    XCTAssertTrue(app.staticTexts["Pointer control: Off"].exists)
    button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
    XCTAssertTrue(app.staticTexts["Pointer control: On"].waitForExistence(timeout: 5))
    XCTAssertFalse(app.staticTexts["Pointer control: Off"].exists)
  }
}
