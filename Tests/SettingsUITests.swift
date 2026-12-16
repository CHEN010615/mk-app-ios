import XCTest

final class SettingsUITests: XCTestCase {
    @MainActor
    func testNativeTabBarKeepsAllDestinationsAvailable() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 15))
        for title in ["资料", "历史", "设置", "问答"] {
            let button = bar.buttons[title]
            XCTAssertTrue(button.isHittable)
            XCTAssertEqual(button.label, title)
        }
        let collection = bar.buttons["资料"]
        let settings = bar.buttons["设置"]
        XCTAssertEqual(bar.buttons["问答"].frame.width, bar.buttons["历史"].frame.width, accuracy: 1)
        collection.tap()
        collection.press(forDuration: 0.2, thenDragTo: settings)
        XCTAssertTrue(settings.isSelected)
        let frame = bar.frame
        app.swipeUp()
        XCTAssertEqual(bar.frame, frame)
        XCTAssertTrue(bar.buttons["问答"].isHittable)
    }

    @MainActor
    func testSettingsIsIndependentAndPreservesNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        let ask = app.tabBars.buttons["问答"]
        XCTAssertTrue(ask.waitForExistence(timeout: 15))
        XCTAssertTrue(ask.isSelected)
        XCTAssertTrue(app.segmentedControls["ask.mode"].buttons["不联网检索"].isSelected)
        XCTAssertFalse(app.navigationBars.buttons["home.settings"].exists)
        openSettings(app)
        app.buttons["settings-providers"].tap()
        let model = app.buttons["settings-default-model"]
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        app.tabBars.buttons["历史"].tap()
        XCTAssertTrue(app.navigationBars["历史记录"].waitForExistence(timeout: 5))
        app.tabBars.buttons["设置"].tap()
        XCTAssertTrue(model.waitForExistence(timeout: 5))
        app.tabBars.buttons["设置"].tap()
        XCTAssertTrue(model.exists)
    }

    @MainActor
    func testAskPositionMovesAndPersists() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        let collection = app.tabBars.buttons["资料"]
        XCTAssertTrue(collection.waitForExistence(timeout: 15))
        collection.tap()
        let libraries = app.segmentedControls["collection.section"].buttons["向量库"]
        libraries.tap()
        openSettings(app)
        let side = app.segmentedControls["settings.ask-position"]
        XCTAssertTrue(side.waitForExistence(timeout: 10))
        let left = side.buttons["偏左"]
        let right = side.buttons["偏右"]
        let initiallyLeft = left.isSelected
        let original = initiallyLeft ? left : right
        let opposite = initiallyLeft ? right : left
        addTeardownBlock { @MainActor in
            if !original.exists {
                app.launch()
                app.tabBars.buttons["设置"].tap()
            }
            original.tap()
        }
        for option in [opposite, original, opposite] {
            option.tap()
            XCTAssertTrue(option.wait(for: \.isSelected, toEqual: true, timeout: 5))
            XCTAssertTrue(app.tabBars.buttons["设置"].isSelected)
            let ask = app.tabBars.buttons["问答"]
            let history = app.tabBars.buttons["历史"]
            let settings = app.tabBars.buttons["设置"]
            let ordered = left.isSelected ? [ask, collection, history, settings] : [collection, history, settings, ask]
            let spacing = history.frame.midX - collection.frame.midX
            XCTAssertGreaterThan(spacing, 44)
            for (first, second) in zip(ordered, ordered.dropFirst()) {
                XCTAssertEqual(second.frame.midX - first.frame.midX, spacing, accuracy: 1)
                XCTAssertEqual(second.frame.width, first.frame.width, accuracy: 1)
            }
            attach(app, name: option.label)
        }
        collection.tap()
        XCTAssertTrue(libraries.isSelected)
        for name in ["问答", "历史", "设置"] {
            let tab = app.tabBars.buttons[name]
            tab.tap()
            XCTAssertTrue(tab.isSelected)
            attach(app, name: "换位后 · " + tab.label)
        }
        let ask = app.tabBars.buttons["问答"]
        let settings = app.tabBars.buttons["设置"]
        settings.press(forDuration: 0.3, thenDragTo: ask)
        XCTAssertTrue(ask.wait(for: \.isSelected, toEqual: true, timeout: 5))
        ask.press(forDuration: 0.3, thenDragTo: settings)
        XCTAssertTrue(settings.wait(for: \.isSelected, toEqual: true, timeout: 5))
        app.terminate()
        app.launch()
        openSettings(app)
        XCTAssertTrue(opposite.isSelected)
        let askOnLeft = app.tabBars.buttons["问答"].frame.midX < app.tabBars.buttons["资料"].frame.midX
        XCTAssertEqual(askOnLeft, !initiallyLeft)
    }

    @MainActor
    func testOnlyOneDestinationIsSelected() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        let tabs = ["资料", "历史", "设置", "问答"].map { app.tabBars.buttons[$0] }
        XCTAssertTrue(tabs[3].waitForExistence(timeout: 15))
        for (step, index) in [0, 1, 2, 3, 3, 0].enumerated() {
            tabs[index].tap()
            XCTAssertEqual(tabs.filter(\.isSelected).map(\.label), [tabs[index].label])
            if index == 0 {
                let libraries = app.segmentedControls["collection.section"].buttons["向量库"]
                if step == 0 { libraries.tap() }
                XCTAssertTrue(libraries.isSelected)
                XCTAssertTrue(app.buttons["libraries.create"].waitForExistence(timeout: 5))
            }
        }
    }

    @MainActor
    func testCompactHeadersAndGlassSelection() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        let ask = app.tabBars.buttons["问答"]
        let collection = app.tabBars.buttons["资料"]
        let history = app.tabBars.buttons["历史"]
        let settings = app.tabBars.buttons["设置"]
        XCTAssertTrue(ask.waitForExistence(timeout: 15))
        for (tab, title) in [(ask, "问答"), (collection, "资料"), (history, "历史记录"), (settings, "设置")] {
            tab.tap()
            let header = app.navigationBars[title]
            XCTAssertTrue(header.waitForExistence(timeout: 5))
            attach(app, name: title)
            XCTAssertLessThan(header.frame.height, 80, "首页只占一行导航栏")
            XCTAssertTrue(tab.isSelected)
        }
        for tab in [ask, collection, ask, settings] {
            tab.tap()
            XCTAssertTrue(tab.isSelected)
        }
        settings.press(forDuration: 0.3, thenDragTo: ask)
        XCTAssertTrue(ask.wait(for: \.isSelected, toEqual: true, timeout: 5))
        ask.press(forDuration: 0.3, thenDragTo: collection)
        XCTAssertTrue(collection.wait(for: \.isSelected, toEqual: true, timeout: 5))
        XCTAssertTrue(app.segmentedControls["collection.section"].exists)
    }

    @MainActor
    func testTabFlickCarriesMomentumButPausingStopsIt() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        let collection = app.tabBars.buttons["资料"]
        let history = app.tabBars.buttons["历史"]
        XCTAssertTrue(collection.waitForExistence(timeout: 15))
        collection.tap()
        // 两次都在分界线前松开，只有立即松手才应滑入相邻项。
        func drag(_ tab: XCUIElement, by fraction: CGFloat, hold: TimeInterval) {
            let start = tab.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let end = start.withOffset(CGVector(dx: tab.frame.width * fraction, dy: 0))
            start.press(forDuration: 0.25, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: hold)
        }
        drag(collection, by: 0.4, hold: 0.4)
        XCTAssertTrue(collection.isSelected)
        drag(collection, by: 0.4, hold: 0)
        XCTAssertTrue(history.wait(for: \.isSelected, toEqual: true, timeout: 3))
        drag(history, by: -0.4, hold: 0)
        XCTAssertTrue(collection.wait(for: \.isSelected, toEqual: true, timeout: 3))
    }

    @MainActor
    func testLargeTextNavigation() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let ask = app.tabBars.buttons["问答"]
        XCTAssertTrue(ask.waitForExistence(timeout: 15))
        attach(app, name: "大字号 · 问答")
        let query = app.textFields["search.query"]
        query.tap()
        query.typeText("PDF")
        let submit = app.buttons["search.submit"]
        XCTAssertTrue(submit.isHittable)
        submit.tap()
        let hits = app.buttons.matching(identifier: "search.hit")
        XCTAssertTrue(hits.firstMatch.waitForExistence(timeout: 15))
        // List 仅向辅助功能暴露已经加载的行，滚到底部后再取最后一项。
        var last: XCUIElement { hits.element(boundBy: hits.count - 1) }
        let inputTop = query.frame.minY
        for _ in 0..<12 {
            if last.frame.maxY <= inputTop { break }
            app.swipeUp(velocity: .fast)
        }
        XCTAssertLessThanOrEqual(last.frame.maxY, inputTop)
        XCTAssertTrue(last.isHittable)
        attach(app, name: "大字号 · 最后一条命中")
        // 单行命中在最大字号下可能比可视区域还高，点击行尾的正文。
        last.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        XCTAssertTrue(app.otherElements["reader.pdf"].firstMatch.waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["联网问答"].isHittable)
        app.buttons["联网问答"].tap()
        XCTAssertTrue(app.buttons["conversation.library"].firstMatch.waitForExistence(timeout: 5))
        app.tabBars.buttons["资料"].tap()
        app.buttons["向量库"].tap()
        XCTAssertTrue(app.buttons["libraries.create"].waitForExistence(timeout: 5))
        app.tabBars.buttons["设置"].tap()
        attach(app, name: "大字号 · 设置")
        XCTAssertTrue(app.buttons["偏左"].isHittable)
        XCTAssertTrue(app.buttons["偏右"].isHittable)
    }

    @MainActor
    func testShowsLinkedCoreVersionAndBothSettingsSections() {
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        openSettings(app)

        let version = app.staticTexts["mkcore.version"]
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        XCTAssertEqual(version.label, "0.3.0")
        XCTAssertTrue(app.buttons["settings-providers"].exists)
        XCTAssertTrue(app.buttons["settings-embedding"].exists)
    }

    @MainActor
    func testBuiltInConnectionCanTestSavedKeyAndSwitchModels() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        openSettings(app)
        app.buttons["settings-providers"].tap()
        let openAI = app.staticTexts["OpenAI"].firstMatch
        XCTAssertTrue(openAI.waitForExistence(timeout: 5))
        attach(app, name: "模型接入")
        openAI.tap()
        let edit = app.buttons["settings-edit-connection"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        attach(app, name: "内置厂商")
        edit.tap()

        let model = app.textFields["settings-connection-model"]
        XCTAssertTrue(model.waitForExistence(timeout: 5))
        attach(app, name: "内置厂商连接")
        XCTAssertFalse(app.textFields["settings-provider-url"].exists)
        XCTAssertEqual(model.value as? String, "gpt-4o")
        let key = app.secureTextFields["settings-provider-key"]
        XCTAssertEqual(key.value as? String, key.placeholderValue)
        let test = app.buttons["settings-test-connection"]
        XCTAssertTrue(test.isEnabled)
        test.tap()
        let latency = app.staticTexts["settings-connection-latency"]
        XCTAssertTrue(latency.waitForExistence(timeout: 5))
        app.buttons["settings-test-models"].tap()
        app.buttons["gpt-4o-mini"].tap()
        XCTAssertEqual(model.value as? String, "gpt-4o-mini")
        XCTAssertFalse(latency.exists)
        XCTAssertFalse(app.buttons["settings-provider-save"].isEnabled)
    }

    @MainActor
    func testCustomConnectionShowsFormatAndChecksAddressBeforeSaving() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        openConnectionEditor(app)

        let name = app.textFields["settings-provider-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        attach(app, name: "自定义厂商连接")
        app.segmentedControls.buttons["Anthropic"].tap()
        XCTAssertTrue(app.staticTexts["settings-url-hint"].label.contains("/v1/messages"))
        enter("Example\n", in: name)
        let address = app.textFields["settings-provider-url"]
        address.typeText("example.com")
        XCTAssertEqual(address.value as? String, "example.com")
        XCTAssertFalse(app.buttons["settings-provider-save"].isEnabled)
        XCTAssertTrue(app.staticTexts["settings-url-hint"].label.contains("https://"))
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "example.com".count) + "https://example.com")
        XCTAssertTrue(app.buttons["settings-provider-save"].isEnabled)
        XCTAssertFalse(app.buttons["settings-test-connection"].isEnabled)
    }

    @MainActor
    func testProtocolChangeRequiresFreshKeyForProbe() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "empty"
        app.launchArguments.append("-MKFirstChatUITest")
        app.launch()
        openSettings(app)
        app.buttons["settings-providers"].tap()
        let provider = app.staticTexts["测试厂商"]
        XCTAssertTrue(provider.waitForExistence(timeout: 10))
        provider.tap()
        app.buttons["settings-edit-connection"].tap()
        let test = app.buttons["settings-test-connection"]
        XCTAssertTrue(test.waitForExistence(timeout: 5))
        XCTAssertTrue(test.isEnabled)
        app.segmentedControls.buttons["Anthropic"].tap()
        XCTAssertFalse(test.isEnabled)
        XCTAssertTrue(app.staticTexts["settings-destination-warning"].exists)
        enter("fixture-input", in: app.secureTextFields["settings-provider-key"], scrolling: app)
        XCTAssertTrue(test.isEnabled)
    }

    @MainActor
    func testModelLimitsAreOptionalPositiveNumbers() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        openSettings(app)
        app.buttons["settings-providers"].tap()
        let provider = app.staticTexts["DeepSeek"]
        XCTAssertTrue(provider.waitForExistence(timeout: 5))
        provider.tap()
        app.buttons["settings-add-model"].tap()
        enter("extra-model", in: app.textFields["settings-model-name"])
        let save = app.buttons["settings-model-save"]
        XCTAssertTrue(save.isEnabled)
        let limit = app.textFields["settings-model-context"]
        enter("0", in: limit)
        XCTAssertFalse(save.isEnabled)
        attach(app, name: "模型长度校验")
        limit.typeText(XCUIKeyboardKey.delete.rawValue + "16000")
        XCTAssertTrue(save.isEnabled)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(app.staticTexts["extra-model"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testSavesCustomProviderAndFirstModel() {
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        openConnectionEditor(app)

        enter("UITest Provider", in: app.textFields["settings-provider-name"])
        enter("https://example.com/v1", in: app.textFields["settings-provider-url"])
        enter("test-model", in: app.textFields["settings-connection-model"], scrolling: app)
        app.buttons["settings-provider-save"].tap()

        let provider = app.staticTexts["UITest Provider"]
        XCTAssertTrue(provider.waitForExistence(timeout: 10))
        provider.tap()
        XCTAssertTrue(app.staticTexts["test-model"].waitForExistence(timeout: 5))
    }

    @MainActor
    func testShowsModelSwitchEstimateAndCompletion() {
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        openSettings(app)
        app.buttons["settings-embedding"].tap()

        let switchButton = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "settings-switch-model-")
        ).firstMatch
        XCTAssertTrue(switchButton.waitForExistence(timeout: 5))
        switchButton.tap()

        let confirm = app.alerts.buttons.matching(identifier: "settings-switch-confirm").firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        attach(app, name: "settings-model-switch-estimate")
        confirm.tap()

        let completion = app.staticTexts.matching(identifier: "settings-switch-status")
            .matching(NSPredicate(format: "label == %@", "完成")).firstMatch
        if !completion.exists { app.swipeUp() }
        XCTAssertTrue(completion.waitForExistence(timeout: 30))
        if !completion.isHittable { app.swipeUp() }
        attach(app, name: "settings-model-switch-completed")
    }

    @MainActor
    func testConnectionShowsLatencyAndDocumentedFailureMessages() {
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "errors"
        app.launch()
        openConnectionEditor(app)

        enter("https://example.com/v1", in: app.textFields["settings-provider-url"])
        enter("fixture-key", in: app.secureTextFields["settings-provider-key"], scrolling: app)

        let model = app.textFields["settings-connection-model"]
        let test = app.buttons["settings-test-connection"]
        enter("test-model", in: model, scrolling: app)
        submitConnectionTest(test, in: app)
        let latency = app.staticTexts["settings-connection-latency"]
        XCTAssertTrue(latency.waitForExistence(timeout: 5))
        XCTAssertTrue(latency.label.hasPrefix("延迟 "))
        XCTAssertTrue(latency.label.hasSuffix(" 毫秒"))
        if !latency.isHittable { app.swipeUp() }
        attach(app, name: "settings-connection-latency")

        // Public Fake scenarios in mk-core's docs/fake-scenarios.md.
        let cases = [
            ("fake-api-key-invalid", "API Key 无效", "40100"),
            ("fake-rate-limited", "请求太频繁，请稍后再试", "42900"),
            ("fake-model-not-found", "厂商找不到这个模型", "40401"),
            ("fake-content-rejected", "厂商拒绝了这个请求", "45100"),
            ("fake-provider-unavailable", "厂商服务暂时不可用", "50300"),
            ("fake-provider-error", "厂商返回错误", "50200"),
            ("fake-network-unavailable", "无法连接网络", "50301"),
            ("fake-network-timeout", "网络超时", "50400"),
            ("fake-network-interrupted", "连接中断", "50401"),
            ("fake-tls-error", "无法验证服务器的安全证书", "52600"),
        ]
        let keyboard = app.keyboards.firstMatch
        var current = "test-model"
        for (input, message, code) in cases {
            if !model.isHittable { app.swipeDown() }
            XCTAssertTrue(model.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            model.tap()
            // Each connection test dismisses the keyboard, so confirm focus before sending keystrokes.
            if !keyboard.waitForExistence(timeout: 3) { model.tap() }
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "Expected keyboard for connection status \(code)")
            model.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + input)
            XCTAssertEqual(model.value as? String, input)
            current = input
            submitConnectionTest(test, in: app)
            let result = app.staticTexts[message]
            XCTAssertTrue(result.waitForExistence(timeout: 5), "Expected connection status \(code)")
            XCTAssertFalse(latency.exists)
            if !result.isHittable { app.swipeUp() }
            if code == "40100" { XCTAssertFalse(app.buttons["重试"].exists) }
            if code == "42900" { XCTAssertTrue(app.buttons["重试"].exists) }
            attach(app, name: "settings-connection-" + code)
        }
    }

    @MainActor
    private func enter(_ text: String, in field: XCUIElement, scrolling app: XCUIApplication? = nil) {
        if !field.isHittable { app?.swipeUp() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(text)
    }

    @MainActor
    private func submitConnectionTest(_ button: XCUIElement, in app: XCUIApplication) {
        if !button.isHittable { app.swipeUp() }
        XCTAssertTrue(button.isHittable)
        button.tap()
    }

    @MainActor
    private func openConnectionEditor(_ app: XCUIApplication) {
        openSettings(app)
        app.buttons["settings-providers"].tap()
        let add = app.buttons["settings-add-provider"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
    }

    @MainActor
    private func openSettings(_ app: XCUIApplication) {
        let settings = app.tabBars.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
    }

    @MainActor
    private func attach(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
