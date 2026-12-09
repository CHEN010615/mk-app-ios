import XCTest

final class SettingsUITests: XCTestCase {
    @MainActor
    func testShowsLinkedCoreVersionAndBothSettingsSections() {
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()
        openSettings(app)

        let version = app.staticTexts["mkcore.version"]
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        XCTAssertEqual(version.label, "0.2.0")
        XCTAssertTrue(app.buttons["settings-providers"].exists)
        XCTAssertTrue(app.buttons["settings-embedding"].exists)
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

        // Public Fake v0.2.0-rc.1 contract in docs/fake-scenarios.md.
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
        let settings = app.buttons["home.settings"]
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
