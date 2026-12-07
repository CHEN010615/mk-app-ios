import XCTest

final class LaunchSmokeTests: XCTestCase {
    @MainActor
    func testDisplaysLinkedFakeCoreVersion() {
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        let settings = app.buttons["home.settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()

        let version = app.staticTexts["mkcore.version"]
        XCTAssertTrue(version.waitForExistence(timeout: 15))
        XCTAssertEqual(version.label, "0.2.0")
    }
}
