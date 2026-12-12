import XCTest

final class SearchPageUITests: XCTestCase {
    @MainActor
    func testModeSwitchKeepsLocalDraftWithoutSubmitting() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        let history = app.tabBars.buttons["历史"]
        XCTAssertTrue(history.waitForExistence(timeout: 15))
        history.tap()
        let records = app.buttons.matching(NSPredicate(format: "identifier IN %@", ["history.chat", "history.search"]))
        XCTAssertTrue(records.firstMatch.waitForExistence(timeout: 10))
        let before = records.allElementsBoundByIndex.map(\.label)
        let ask = app.tabBars.buttons["问答"]
        XCTAssertTrue(ask.waitForExistence(timeout: 5))
        ask.tap()
        let query = app.textFields["search.query"]
        query.tap()
        query.typeText("PDF")
        let mode = app.segmentedControls["ask.mode"]
        mode.buttons["联网问答"].tap()
        XCTAssertTrue(app.buttons["conversation.library"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(query.exists)
        mode.buttons["不联网检索"].tap()
        XCTAssertEqual(query.value as? String, "PDF")
        XCTAssertFalse(app.buttons["search.hit"].firstMatch.exists)
        history.tap()
        XCTAssertTrue(records.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(records.allElementsBoundByIndex.map(\.label), before)
        ask.tap()
        XCTAssertEqual(query.value as? String, "PDF")
    }

    @MainActor
    func testEmptyWorkspaceExplainsHowToBuildLibrary() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "empty"
        app.launch()
        let ask = app.tabBars.buttons["问答"]
        XCTAssertTrue(ask.waitForExistence(timeout: 15))
        ask.tap()
        let guidance = app.staticTexts["先到「资料」导入 PDF，再到「向量库」建库"]
        XCTAssertTrue(guidance.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["search.submit"].isEnabled)
        app.segmentedControls["ask.mode"].buttons["联网问答"].tap()
        XCTAssertTrue(guidance.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["conversation.send"].exists)
    }

    @MainActor
    func testOfflineSearchOpensHighlightedPDF() {
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let tab = app.tabBars.buttons["问答"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let input = app.textFields["search.query"]
        capture("问答首页", app)
        XCTAssertLessThan(input.frame.maxY, tab.frame.minY)
        input.tap()
        input.typeText("PDF")
        XCTAssertTrue(tab.waitForNonExistence(timeout: 5))
        capture("检索输入", app)
        app.buttons["完成"].tap()
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, "PDF")
        input.tap()
        input.typeText("\n")
        let hit = app.buttons.matching(identifier: "search.hit").firstMatch
        XCTAssertTrue(hit.waitForExistence(timeout: 20))
        capture("不联网检索", app)
        hit.tap()
        XCTAssertTrue(app.otherElements["reader.pdf"].firstMatch.waitForExistence(timeout: 12))
        capture("PDF 原文高亮", app)
        XCTAssertFalse(tab.exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(tab.waitForExistence(timeout: 10))
        XCTAssertTrue(tab.isSelected)
        XCTAssertTrue(hit.exists)
    }

    @MainActor
    func testEditingQueryClearsHitsButKeepsSavedSearch() {
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let search = app.tabBars.buttons["问答"]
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
