import AppKit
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

  @MainActor
  func testHostedNotesBacklinks() throws {
    continueAfterFailure = false
    let environment = ProcessInfo.processInfo.environment
    let hostURL = URL(fileURLWithPath: try XCTUnwrap(environment["FLECK_BACKLINKS_HOST_APP"]))
    let exchange = URL(fileURLWithPath: try XCTUnwrap(environment["FLECK_BACKLINKS_XCUI_EXCHANGE"]))
    let pid = try XCTUnwrap(environment["FLECK_BACKLINKS_HOST_PID"].flatMap { Int32($0) })
    let running = try XCTUnwrap(NSRunningApplication(processIdentifier: pid))
    XCTAssertEqual(running.bundleURL?.resolvingSymlinksInPath(), hostURL.resolvingSymlinksInPath())
    let app = XCUIApplication(url: hostURL)
    XCTAssertEqual(app.state, .runningForeground)

    func waitForFixture(_ name: String) -> URL {
      let file = exchange.appendingPathComponent(name)
      let ready = XCTNSPredicateExpectation(
        predicate: NSPredicate { _, _ in FileManager.default.fileExists(atPath: file.path) },
        object: nil
      )
      XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed, name)
      return file
    }

    func click(_ element: XCUIElement, phase: String) {
      XCTAssertTrue(element.waitForExistence(timeout: 5))
      let hittable = element.isHittable
      print("Backlinks XCTest hit \(phase): frame=\(element.frame) hittable=\(hittable)")
      XCTAssertTrue(hittable)
      XCTAssertEqual(app.state, .runningForeground)
      element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
    }

    click(app.descendants(matching: .any).matching(identifier: "backlinks-native-control").firstMatch,
          phase: "native-control")
    _ = waitForFixture("toolbar-ready")
    click(app.buttons["backlinks-toolbar-button"], phase: "toolbar")
    let rowLabel = try String(contentsOf: waitForFixture("row-ready"), encoding: .utf8)
    let row = app.buttons.matching(NSPredicate(format: "label == %@", rowLabel)).firstMatch
    click(row, phase: "linked-row")
    let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: row)
    XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 8), .completed)
  }
}
