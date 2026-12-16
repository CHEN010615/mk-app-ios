import XCTest

final class ConversationUITests: XCTestCase {
    @MainActor
    func testAskingStreamsAnswerInSelectedLibrary() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()

        let chats = app.tabBars.buttons["问答"]
        XCTAssertTrue(chats.waitForExistence(timeout: 20))
        chats.tap()
        app.segmentedControls["ask.mode"].buttons["联网问答"].tap()

        let library = app.buttons.matching(identifier: "conversation.library").firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()

        let question = app.descendants(matching: .any)["conversation.question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 15))
        question.tap()
        question.typeText("How does this work?")
        app.buttons["conversation.send"].tap()

        let consent = app.alerts.buttons["允许并继续"]
        if consent.waitForExistence(timeout: 3) { consent.tap() }
        let answer = app.staticTexts.matching(identifier: "conversation.answer").firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 25))
        XCTAssertFalse(answer.label.isEmpty)
        XCTAssertTrue(app.staticTexts["How does this work?"].firstMatch.exists)
    }

    @MainActor
    func testHistoryReopensSavedSearchAlongsideChats() {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "default"
        app.launch()

        let history = app.tabBars.buttons["历史"]
        XCTAssertTrue(history.waitForExistence(timeout: 20))
        history.tap()

        let chat = app.buttons.matching(identifier: "history.chat").firstMatch
        let search = app.buttons.matching(identifier: "history.search").firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 15))
        XCTAssertTrue(search.exists)

        search.tap()
        XCTAssertTrue(app.staticTexts["history.saved-query"].waitForExistence(timeout: 15))
        app.buttons.matching(identifier: "search.hit").firstMatch.tap()
        XCTAssertTrue(app.otherElements["reader.pdf"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(history.exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        XCTAssertTrue(history.isSelected)
    }
}

final class ConversationAcceptanceUITests: XCTestCase {
    @MainActor
    func testStreamingSurvivesTabRoundTrip() {
        continueAfterFailure = false
        let app = launch("default", slowAnswer: true)
        openConversation(in: app)
        let question = "Summarize the documents."
        ask(question, in: app, handleConsent: true)
        let answer = app.staticTexts.matching(identifier: "conversation.answer").firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 15))
        let partial = answer.label
        XCTAssertFalse(partial.isEmpty)
        let stop = app.buttons["conversation.stop"]
        XCTAssertTrue(stop.exists)
        app.tabBars.buttons["设置"].tap()
        XCTAssertTrue(app.staticTexts["mkcore.version"].waitForExistence(timeout: 5))
        app.tabBars.buttons["问答"].tap()
        XCTAssertTrue(answer.waitForExistence(timeout: 5))
        XCTAssertTrue(answer.label.hasPrefix(partial))
        XCTAssertTrue(stop.waitForNonExistence(timeout: 90))
        let completed = answer.label
        XCTAssertTrue(completed.hasPrefix(partial))
        XCTAssertGreaterThan(completed.count, partial.count)
        XCTAssertFalse(app.staticTexts["已取消"].exists)
        XCTAssertFalse(app.buttons["重新生成"].exists)
        XCTAssertEqual(app.staticTexts.matching(identifier: "conversation.answer").count, 1)
        XCTAssertEqual(app.scrollViews.staticTexts.matching(identifier: question).count, 1)
        attach("切换标签后回答完整且无重复", app: app)
    }

    @MainActor
    func testDecliningConsentKeepsQuestion() {
        continueAfterFailure = false
        let app = openFirstConversation()
        let draft = "First question"
        let input = app.descendants(matching: .any)["conversation.question"].firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10))
        let tab = app.tabBars.buttons["问答"]
        XCTAssertLessThan(input.frame.maxY, tab.frame.minY)
        input.tap()
        input.typeText(draft)
        XCTAssertTrue(tab.waitForNonExistence(timeout: 5))
        attach("联网输入", app: app)
        app.buttons["完成"].tap()
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        XCTAssertEqual(input.value as? String, draft)
        app.buttons["conversation.send"].tap()
        let cancel = app.alerts.buttons["取消"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 10))
        attach("首次联网提示", app: app)
        cancel.tap()
        XCTAssertEqual(input.value as? String, draft)
        XCTAssertFalse(app.staticTexts["conversation.answer"].exists)
        app.buttons["conversation.send"].tap()
        app.alerts.buttons["允许并继续"].tap()
        XCTAssertTrue(app.staticTexts["conversation.answer"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.scrollViews.staticTexts.matching(identifier: draft).count, 1)
    }

    @MainActor
    private func openFirstConversation() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "empty"
        app.launchArguments.append("-MKFirstChatUITest")
        app.launch()
        openConversation(in: app)
        return app
    }

    @MainActor
    func testReselectingAskKeepsConversationAndDraft() {
        continueAfterFailure = false
        let app = openFirstConversation()
        let question = "First question"
        ask(question, in: app, handleConsent: true)
        XCTAssertTrue(app.staticTexts["conversation.answer"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["conversation.stop"].waitForNonExistence(timeout: 15))

        let draft = "Unsent follow-up"
        let input = app.descendants(matching: .any)["conversation.question"].firstMatch
        input.tap()
        input.typeText(draft)
        app.buttons["完成"].tap()
        let tab = app.tabBars.buttons["问答"]
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        XCTAssertTrue(tab.isSelected)
        XCTAssertEqual(input.value as? String, draft)
        tab.tap()
        XCTAssertTrue(app.scrollViews.staticTexts[question].exists)
        XCTAssertEqual(input.value as? String, draft)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["conversation.library"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor
    func testDefaultModelChangeOnlyAppliesToNewChats() {
        continueAfterFailure = false
        let app = launch("default")
        openConversation(in: app)
        let selected = app.staticTexts["conversation.current-model"]
        XCTAssertTrue(selected.waitForExistence(timeout: 10))
        XCTAssertEqual(selected.label, "gpt-4o")
        app.tabBars.buttons["设置"].tap()
        app.buttons["settings-providers"].tap()
        app.buttons["settings-default-model"].tap()
        app.buttons["gpt-4o-mini"].tap()
        app.tabBars.buttons["问答"].tap()
        XCTAssertEqual(selected.label, "gpt-4o")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["conversation.library"].firstMatch.tap()
        XCTAssertTrue(selected.waitForExistence(timeout: 10))
        XCTAssertEqual(selected.label, "gpt-4o-mini")
    }

    @MainActor
    func testDeletedChatClearsOpenConversation() {
        continueAfterFailure = false
        let app = openFirstConversation()
        ask("First question", in: app, handleConsent: true)
        let answer = app.staticTexts["conversation.answer"]
        XCTAssertTrue(answer.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["conversation.stop"].waitForNonExistence(timeout: 15))
        app.tabBars.buttons["历史"].tap()
        let chat = app.buttons["history.chat"]
        XCTAssertTrue(chat.waitForExistence(timeout: 10))
        chat.swipeLeft()
        app.buttons["删除"].tap()
        app.sheets.buttons["删除"].tap()
        XCTAssertTrue(chat.waitForNonExistence(timeout: 10))
        app.tabBars.buttons["问答"].tap()
        XCTAssertTrue(app.staticTexts["内容不存在或已删除"].waitForExistence(timeout: 10))
        XCTAssertFalse(answer.exists)
        XCTAssertFalse(app.buttons["conversation.send"].exists)
    }

    @MainActor
    func testExistingChatExplainsHowToSwitchRemovedModel() {
        continueAfterFailure = false
        let app = openFirstConversation()
        XCTAssertTrue(app.buttons["conversation.send"].waitForExistence(timeout: 10))
        app.tabBars.buttons["设置"].tap()
        app.buttons["settings-providers"].tap()
        let provider = app.staticTexts["测试厂商"]
        XCTAssertTrue(provider.waitForExistence(timeout: 10))
        provider.tap()
        let model = app.staticTexts["test-model"]
        XCTAssertTrue(model.waitForExistence(timeout: 10))
        model.swipeLeft()
        app.buttons["删除"].tap()
        app.sheets.buttons["删除模型"].tap()
        XCTAssertTrue(model.waitForNonExistence(timeout: 10))
        app.tabBars.buttons["问答"].tap()
        XCTAssertTrue(app.staticTexts["模型已移除"].waitForExistence(timeout: 5))
        ask("Continue", in: app, handleConsent: true)
        XCTAssertTrue(app.staticTexts["请先选择模型"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["请在右上角的对话菜单中选择「切换模型」"].exists)
        let input = app.descendants(matching: .any)["conversation.question"].firstMatch
        XCTAssertEqual(input.value as? String, "Continue")
        app.buttons["对话操作"].tap()
        XCTAssertTrue(app.buttons["切换模型"].waitForExistence(timeout: 5))
        app.buttons["切换模型"].tap()
        app.navigationBars.buttons["取消"].tap()

        app.tabBars.buttons["资料"].tap()
        app.segmentedControls["collection.section"].buttons["向量库"].tap()
        let library = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'libraries.row.'")).firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        library.tap()
        app.buttons["更多操作"].tap()
        app.buttons["删除向量库"].tap()
        app.sheets.buttons["删除"].tap()
        XCTAssertTrue(library.waitForNonExistence(timeout: 10))

        app.tabBars.buttons["问答"].tap()
        XCTAssertTrue(app.staticTexts["向量库已删除，对话只读"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["对话操作"].exists)
        XCTAssertFalse(app.buttons["conversation.send"].exists)
        XCTAssertFalse(app.staticTexts["请先选择模型"].exists)
        XCTAssertFalse(app.staticTexts["请在右上角的对话菜单中选择「切换模型」"].exists)
    }

    @MainActor
    func testRegeneratesPartiallyAnsweredStoppedTurn() {
        continueAfterFailure = false
        let app = launch("default", slowAnswer: true)
        openConversation(in: app)
        let question = "Please summarize this library."
        ask(question, in: app, handleConsent: true)

        let answer = app.staticTexts.matching(identifier: "conversation.answer").firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 20))
        let stop = app.buttons["conversation.stop"]
        XCTAssertTrue(stop.isHittable)
        stop.tap()
        XCTAssertTrue(app.staticTexts["已取消"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(answer.label.isEmpty)
        let regenerate = app.buttons["重新生成"]
        XCTAssertTrue(regenerate.waitForExistence(timeout: 5))
        attach("停止后保留部分回答，可重新生成", app: app)
        regenerate.tap()

        XCTAssertTrue(stop.waitForExistence(timeout: 15))
        XCTAssertTrue(stop.waitForNonExistence(timeout: 90))
        XCTAssertFalse(app.staticTexts["已取消"].firstMatch.exists)
        XCTAssertFalse(regenerate.exists)
        XCTAssertEqual(app.scrollViews.staticTexts.matching(identifier: question).count, 1)
        XCTAssertFalse(answer.label.isEmpty)
    }

    @MainActor
    func testMultiTurnConversationAndCitationReader() throws {
        continueAfterFailure = false
        let app = launch("default")
        openConversation(in: app)

        let firstQuestion = "What do these documents explain?"
        ask(firstQuestion, in: app, handleConsent: true)
        XCTAssertTrue(app.staticTexts[firstQuestion].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts.matching(identifier: "conversation.answer").firstMatch.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["conversation.stop"].waitForNonExistence(timeout: 20))
        attach("对话 1 · 第一轮回答", app: app)

        let secondQuestion = "Can you give an example?"
        ask(secondQuestion, in: app)
        let secondHeading = app.staticTexts[secondQuestion].firstMatch
        XCTAssertTrue(secondHeading.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["conversation.stop"].waitForNonExistence(timeout: 20))
        let answers = app.staticTexts.matching(identifier: "conversation.answer")
        XCTAssertGreaterThanOrEqual(answers.count, 2)
        let secondAnswer = try XCTUnwrap(answers.allElementsBoundByIndex.last)
        XCTAssertFalse(secondAnswer.label.isEmpty)
        XCTAssertTrue(secondHeading.isHittable)
        XCTAssertTrue(secondAnswer.isHittable)
        attach("对话 2 · 继续追问", app: app)

        let citations = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "conversation.citation."))
        XCTAssertTrue(citations.firstMatch.waitForExistence(timeout: 12))
        let lastCitation = try XCTUnwrap(citations.allElementsBoundByIndex.last)
        let citation = app.buttons[lastCitation.identifier]
        let title = citation.staticTexts.firstMatch
        reveal(title, in: app)
        attach("对话 3 · 点击可见引用前", app: app)
        title.tap()
        let reader = app.descendants(matching: .any)["reader.pdf"].firstMatch
        XCTAssertTrue(reader.waitForExistence(timeout: 15))
        attach("对话 4 · 引用定位 PDF", app: app)
        let askTab = app.tabBars.buttons["问答"]
        XCTAssertFalse(askTab.exists)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(askTab.waitForExistence(timeout: 10))
        XCTAssertTrue(askTab.isSelected)
        XCTAssertTrue(secondHeading.exists)
    }

    @MainActor
    func testSavedHistoryShowsPlaceholderAfterDeletingSource() {
        continueAfterFailure = false
        let app = launch("default")
        let history = app.tabBars.buttons["历史"]
        XCTAssertTrue(history.waitForExistence(timeout: 20))
        history.tap()

        let chat = app.buttons.matching(identifier: "history.chat").firstMatch
        let search = app.buttons.matching(identifier: "history.search").firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 12))
        XCTAssertTrue(search.exists)
        attach("历史 1 · 联网与不联网记录混排", app: app)

        search.tap()
        let savedQuery = app.staticTexts["history.saved-query"]
        XCTAssertTrue(savedQuery.waitForExistence(timeout: 12))
        let query = savedQuery.label
        let savedDocument = app.staticTexts.matching(identifier: "search.hit-document").firstMatch
        XCTAssertTrue(savedDocument.waitForExistence(timeout: 12))
        let document = savedDocument.label
        XCTAssertFalse(document.isEmpty)
        attach("历史 2 · 已保存的检索快照", app: app)

        app.navigationBars.buttons.firstMatch.tap()
        app.tabBars.buttons["资料"].tap()
        app.segmentedControls["collection.section"].buttons["文档"].tap()
        XCTAssertTrue(app.buttons["documents.import"].waitForExistence(timeout: 12))
        let documentName = app.staticTexts[document].firstMatch
        reveal(documentName, in: app)
        documentName.press(forDuration: 1.0)
        let delete = app.buttons["删除"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 8))
        delete.tap()
        let confirm = app.sheets.buttons["删除"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        confirm.tap()
        XCTAssertTrue(documentName.waitForNonExistence(timeout: 12))

        history.tap()
        let sameSearch = app.buttons.matching(identifier: "history.search")
            .matching(NSPredicate(format: "label CONTAINS %@", query)).firstMatch
        XCTAssertTrue(sameSearch.waitForExistence(timeout: 12))
        sameSearch.tap()
        XCTAssertTrue(app.staticTexts["history.saved-query"].waitForExistence(timeout: 12))
        XCTAssertEqual(app.staticTexts["history.saved-query"].label, query)
        XCTAssertTrue(app.staticTexts["文档已删除"].firstMatch.waitForExistence(timeout: 12))
        attach("历史 3 · 删除原文后的快照占位", app: app)
    }

    @MainActor
    func testQuestionErrorCodesUseLocalizedMessages() {
        continueAfterFailure = false
        let app = launch("errors")
        openConversation(in: app)

        // The exact full-question triggers are the release's documented Fake errors scenario.
        let cases = [
            ("40002", "fake-context-too-small", "这个模型的上下文太短"),
            ("40100", "fake-api-key-invalid", "API Key 无效"),
            ("42900", "fake-rate-limited", "请求太频繁，请稍后再试"),
            ("40401", "fake-model-not-found", "厂商找不到这个模型"),
            ("45100", "fake-content-rejected", "厂商拒绝了这个请求"),
            ("50300", "fake-provider-unavailable", "厂商服务暂时不可用"),
            ("50200", "fake-provider-error", "厂商返回错误"),
            ("50301", "fake-network-unavailable", "无法连接网络"),
            ("50400", "fake-network-timeout", "网络超时"),
            ("50401", "fake-network-interrupted", "连接中断"),
            ("52600", "fake-tls-error", "无法验证服务器的安全证书"),
        ]

        for (index, value) in cases.enumerated() {
            let (code, prompt, message) = value
            ask(prompt, in: app, handleConsent: index == 0)
            let status = app.staticTexts[message].firstMatch
            XCTAssertTrue(status.waitForExistence(timeout: 15), code)
            reveal(status, in: app)
            XCTAssertTrue(app.buttons["重新生成"].waitForExistence(timeout: 5), code)
            attach("问答状态 \(code) · \(message)", app: app)
        }
    }

    @MainActor
    private func launch(_ scenario: String, slowAnswer: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        if slowAnswer { app.launchArguments.append("-MKSlowAnswerUITest") }
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = scenario
        app.launch()
        return app
    }

    @MainActor
    private func openConversation(in app: XCUIApplication) {
        let chats = app.tabBars.buttons["问答"]
        XCTAssertTrue(chats.waitForExistence(timeout: 20))
        chats.tap()
        app.segmentedControls["ask.mode"].buttons["联网问答"].tap()
        let library = app.buttons.matching(identifier: "conversation.library").firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 12))
        library.tap()
    }

    @MainActor
    private func ask(_ prompt: String, in app: XCUIApplication, handleConsent: Bool = false) {
        let question = app.descendants(matching: .any)["conversation.question"].firstMatch
        XCTAssertTrue(question.waitForExistence(timeout: 12))
        question.tap()
        question.typeText(prompt)
        app.buttons["conversation.send"].tap()
        if handleConsent {
            let consent = app.alerts.buttons["允许并继续"]
            if consent.waitForExistence(timeout: 3) { consent.tap() }
        }
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<5 {
            if element.isHittable { return }
            app.swipeUp()
        }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor
    private func attach(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
