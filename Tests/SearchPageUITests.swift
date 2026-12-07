import XCTest

final class SearchPageUITests: XCTestCase {
    @MainActor
    func testOfflineSearchOpensHighlightedPDF() {
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let tab = app.tabBars.buttons["检索"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let input = app.textFields["search.query"]
        input.tap()
        input.typeText("PDF\n")
        let hit = app.buttons.matching(identifier: "search.hit").firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 20))
        capture("不联网检索", app)
        hit.tap()
        XCTAssertTrue(app.otherElements["reader.pdf"].firstMatch.waitForExistence(timeout: 12))
        capture("PDF 原文高亮", app)
    }

    @MainActor
    func testEditingQueryClearsHitsButKeepsSavedSearch() {
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let search = app.tabBars.buttons["检索"]
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()

        let input = app.textFields["search.query"]
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        input.tap()
        input.typeText("PDF\n")
        let hit = app.buttons.matching(identifier: "search.hit").firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 20))

        input.tap()
        input.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3) + "other")
        XCTAssertEqual(input.value as? String, "other")
        XCTAssertTrue(hit.waitForNonExistence(timeout: 5))
        input.typeText("\n")

        let history = app.tabBars.buttons["历史"]
        XCTAssertTrue(history.wait(for: \.isHittable, toEqual: true, timeout: 5))
        history.tap()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 10))
        let saved = app.buttons.matching(identifier: "history.search")
            .matching(NSPredicate(format: "label CONTAINS %@", "PDF")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 10))
        saved.tap()
        let savedQuery = app.staticTexts["history.saved-query"]
        XCTAssertTrue(savedQuery.waitForExistence(timeout: 10))
        XCTAssertEqual(savedQuery.label, "PDF")
    }

    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
