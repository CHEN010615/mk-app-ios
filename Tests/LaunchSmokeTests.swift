import XCTest

final class LaunchSmokeTests: XCTestCase {
    @MainActor
    func testDisplaysLinkedFakeCoreVersion() {
        let app = XCUIApplication()
        app.launch()

        let version = app.staticTexts["mkcore.version"]
        XCTAssertTrue(version.waitForExistence(timeout: 15))
        XCTAssertEqual(version.label, "0.2.0")
    }
}
