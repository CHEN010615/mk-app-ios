import XCTest

final class CollectionUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
    }

    @MainActor
    func testCollectionSwitchPreservesGroupAndActions() {
        let app = launch()
        openCollectionSection("文档", in: app)
        let group = app.buttons["documents.group"]
        XCTAssertTrue(group.waitForExistence(timeout: 10))
        group.tap()
        app.buttons["笔记"].tap()
        let section = app.segmentedControls["collection.section"]
        section.buttons["向量库"].tap()
        XCTAssertTrue(app.buttons["libraries.create"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["documents.import"].exists)
        attach("资料 · 向量库", app: app)
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'libraries.row.'")).firstMatch.tap()
        let member = app.staticTexts.matching(NSPredicate(format: "identifier BEGINSWITH 'libraries.member-status.'")).firstMatch
        XCTAssertTrue(member.waitForExistence(timeout: 10))
        app.tabBars.buttons["问答"].tap()
        XCTAssertTrue(app.segmentedControls["ask.mode"].waitForExistence(timeout: 5))
        app.tabBars.buttons["资料"].tap()
        XCTAssertTrue(member.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(section.buttons["向量库"].isSelected)
        section.buttons["文档"].tap()
        XCTAssertTrue(app.buttons["documents.import"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["libraries.create"].exists)
        XCTAssertTrue(group.staticTexts["笔记"].exists)
        attach("资料 · 保留分组", app: app)
    }

    @MainActor
    func testImportSelectsGroupAndOpensTheSystemPicker() {
        let app = launch()
        openCollectionSection("文档", in: app)
        let importButton = app.buttons["documents.import"]
        XCTAssertTrue(importButton.waitForExistence(timeout: 10))
        importButton.tap()

        let group = app.buttons["import.group"]
        XCTAssertTrue(group.waitForExistence(timeout: 10))
        group.tap()
        app.buttons["笔记"].tap()
        attach("选择导入分组", app: app)
        app.buttons["import.pick-files"].tap()

        let pickerTab = app.buttons.matching(NSPredicate(format: "label IN %@", ["浏览", "Browse"])).firstMatch
        XCTAssertTrue(pickerTab.waitForExistence(timeout: 20))
        attach("系统 PDF 文件选择器", app: app)
    }

    @MainActor
    func testReportsAConflictingGroupName() {
        let app = launch()
        openCollectionSection("文档", in: app)
        app.buttons["documents.groups"].tap()

        func createGroup() {
            app.buttons["groups.create"].tap()
            let name = app.textFields["collection-name"]
            XCTAssertTrue(name.waitForExistence(timeout: 10))
            name.tap()
            name.typeText("UI Group")
            app.buttons["collection-save"].tap()
        }

        createGroup()
        XCTAssertTrue(app.staticTexts["UI Group"].waitForExistence(timeout: 10))
        createGroup()
        XCTAssertTrue(app.staticTexts["名称已存在"].waitForExistence(timeout: 10))
        attach("分组名称冲突", app: app)
    }

    @MainActor
    func testImportsFileAndSkipsDuplicate() {
        let run = UUID()
        let app = launch(importRun: run)
        openCollectionSection("文档", in: app)
        app.buttons["documents.import"].tap()

        chooseFile("B1B-Import", run: run, in: app)
        XCTAssertTrue(app.staticTexts["已导入 · 1"].waitForExistence(timeout: 15))
        attach("导入 PDF 成功", app: app)
        app.buttons["import.dismiss-result"].tap()

        chooseFile("B1B-Import", run: run, in: app)
        XCTAssertTrue(app.staticTexts["已存在，已跳过 · 1"].waitForExistence(timeout: 15))
        attach("重复文件已跳过", app: app)
    }

    @MainActor
    func testImportsNestedFolder() {
        let run = UUID()
        let app = launch(importRun: run)
        openCollectionSection("文档", in: app)
        app.buttons["documents.import"].tap()

        chooseFolder("B1B-Import-Folder", run: run, in: app)
        XCTAssertTrue(app.staticTexts["已导入 · 1"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Nested/B1B-Nested.pdf"].exists)
        attach("递归导入文件夹", app: app)
    }

    @MainActor
    func testShowsFileFailuresFromAnImport() {
        let run = UUID()
        let app = launch(scenario: "errors", importRun: run)
        openCollectionSection("文档", in: app)
        app.buttons["documents.import"].tap()

        chooseFolder("B1B-Error-Folder", run: run, in: app)
        XCTAssertTrue(app.staticTexts["失败 · 6"].waitForExistence(timeout: 15))
        for message in ["文件已加密，暂不支持", "文件已损坏", "扫描版 PDF，没有可提取的文字", "出现内部错误", "存储空间不足", "不是 PDF 文件"] {
            XCTAssertTrue(app.staticTexts[message].exists, message)
        }
        attach("导入失败状态", app: app)
    }

    @MainActor
    func testCreatesLibraryWithSelectedDocument() {
        let app = launch()
        createLibrary("UI Library", in: app, selecting: NSPredicate(
            format: "identifier BEGINSWITH %@", "libraryEditor.document."
        ))
        attach("向量库建库结果", app: app)
    }

    @MainActor
    func testRetriesFailedEmbedding() {
        let run = UUID()
        let app = launch(scenario: "errors", importRun: run)
        openCollectionSection("文档", in: app)
        app.buttons["documents.import"].tap()
        chooseFolder("B1B-Model-Folder", run: run, in: app)
        XCTAssertTrue(app.staticTexts["已导入 · 5"].waitForExistence(timeout: 15))
        app.buttons["import.dismiss-result"].tap()
        app.navigationBars["导入 PDF"].buttons["关闭"].tap()

        createLibrary("UI Embedding Retry", in: app, selecting: NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
            "libraryEditor.document.", "fake-embedding-failed"
        ))
        let retry = app.buttons["重试失败任务"]
        XCTAssertTrue(retry.waitForExistence(timeout: 20))
        attach("向量化失败", app: app)
        retry.tap()
        XCTAssertTrue(app.staticTexts["就绪"].waitForExistence(timeout: 20))
        attach("重试后向量库就绪", app: app)

        let modelFailures: [(fixture: String, member: UInt32, title: String, job: UInt32?)] = [
            ("fake-model-not-downloaded", 40403, "请先下载向量化模型", nil),
            ("fake-model-download-failed", 50201, "模型下载失败", 50201),
            ("fake-model-checksum-mismatch", 50201, "模型下载失败", 50004),
            ("fake-out-of-memory", 50701, "内存不足", nil),
        ]
        var previousLibrary = "UI Embedding Retry"
        for failure in modelFailures {
            app.navigationBars[previousLibrary].buttons.firstMatch.tap()
            let library = "UI \(failure.fixture)"
            createLibrary(library, in: app, selecting: NSPredicate(
                format: "identifier BEGINSWITH %@ AND label CONTAINS %@",
                "libraryEditor.document.", failure.fixture
            ))
            let member = app.staticTexts["libraries.member-status.\(failure.member)"]
            XCTAssertTrue(member.waitForExistence(timeout: 20), failure.fixture)
            XCTAssertEqual(member.label, failure.title)
            if let jobCode = failure.job {
                let download = app.staticTexts["libraries.job-status.\(jobCode)"]
                XCTAssertTrue(download.waitForExistence(timeout: 20), failure.fixture)
                XCTAssertEqual(download.label, jobCode == 50004 ? "模型文件校验失败，请重新下载" : "模型下载失败")
            }
            attach("模型失败 \(failure.job ?? failure.member)", app: app)
            previousLibrary = library
        }
    }

    #if targetEnvironment(simulator)
    @MainActor
    func testRetriesEmbeddingCancelledWhileQueued() throws {
        try assertCancelledEmbeddingCanRetry(timing: "queued", initialCode: 10300)
    }

    @MainActor
    func testRetriesEmbeddingCancelledWhileRunning() throws {
        try assertCancelledEmbeddingCanRetry(timing: "running", initialCode: 10200)
    }

    @MainActor
    private func assertCancelledEmbeddingCanRetry(timing: String, initialCode: Int) throws {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = "empty"
        app.launchEnvironment["MK_UI_TEST_EMBED_CANCELLATION"] = timing
        app.launch()

        let original = app.staticTexts["a9.original-job"]
        XCTAssertTrue(original.waitForExistence(timeout: 60))
        XCTAssertEqual(original.label, "\(initialCode) → 49900, retryable=false")
        let originalID = try XCTUnwrap(original.value as? String)
        XCTAssertFalse(originalID.isEmpty)

        openCollectionSection("向量库", in: app)
        let library = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "libraries.row.", "A9 取消向量化")
        ).firstMatch
        XCTAssertTrue(library.waitForExistence(timeout: 15))
        library.tap()
        let cancelled = app.staticTexts["libraries.member-status.49900"]
        XCTAssertTrue(cancelled.waitForExistence(timeout: 15))
        XCTAssertEqual(cancelled.label, "已取消")
        XCTAssertTrue(app.staticTexts["1 个文档向量化失败"].exists)

        let replacement = app.staticTexts["a9.retry-job"]
        XCTAssertFalse(replacement.exists)
        let retry = app.buttons["重试失败任务"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        retry.tap()
        XCTAssertTrue(app.staticTexts["就绪"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.staticTexts["libraries.member-status.20000"].waitForExistence(timeout: 10))
        XCTAssertTrue(retry.waitForNonExistence(timeout: 10))

        XCTAssertTrue(replacement.wait(for: \.label, toEqual: "20000", timeout: 10))
        let replacementID = try XCTUnwrap(replacement.value as? String)
        XCTAssertFalse(replacementID.isEmpty)
        XCTAssertNotEqual(replacementID, originalID)
    }
    #endif

    @MainActor
    private func createLibrary(_ title: String, in app: XCUIApplication, selecting selection: NSPredicate) {
        openCollectionSection("向量库", in: app)
        let create = app.buttons["libraries.create"]
        XCTAssertTrue(create.waitForExistence(timeout: 10))
        create.tap()

        let name = app.textFields["libraryEditor.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        let firstDocument = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "libraryEditor.document.")
        ).firstMatch
        XCTAssertTrue(firstDocument.waitForExistence(timeout: 10))
        name.tap()
        name.typeText(title + "\n")
        XCTAssertEqual(name.value as? String, title)

        let document = app.buttons.matching(selection).firstMatch
        if !document.exists || !document.isHittable { app.swipeUp() }
        XCTAssertTrue(document.waitForExistence(timeout: 10))
        document.tap()
        XCTAssertTrue(document.isSelected)
        app.buttons["libraryEditor.save"].tap()

        let download = app.sheets["下载向量化模型"].buttons.matching(identifier: "libraryEditor.confirm-download").firstMatch
        if download.waitForExistence(timeout: 3) { download.tap() }
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10))
    }

    @MainActor
    private func launch(scenario: String = "default", importRun: UUID? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["MK_UI_TEST_SCENARIO"] = scenario
        if let importRun {
            app.launchEnvironment["MK_UI_TEST_IMPORT_RUN_ID"] = importRun.uuidString
            addTeardownBlock { @MainActor in
                app.launchArguments.append("-MKRemoveImportFixtures")
                app.launch()
                XCTAssertTrue(app.tabBars.buttons["资料"].waitForExistence(timeout: 15), "本轮导入夹具未清理成功")
            }
        }
        app.launch()
        return app
    }

    @MainActor
    private func openCollectionSection(_ title: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons["资料"]
        XCTAssertTrue(tab.waitForExistence(timeout: 15))
        tab.tap()
        let section = app.segmentedControls["collection.section"].buttons[title]
        XCTAssertTrue(section.waitForExistence(timeout: 10))
        section.tap()
    }

    @MainActor
    private func browseAppDocuments(run: UUID, in app: XCUIApplication) {
        let browse = app.tabBars["DOC.browsingModeTabBar"].buttons.matching(
            NSPredicate(format: "label IN %@", ["浏览", "Browse"])
        ).firstMatch
        // Files can spend over 25 seconds starting its remote picker before exposing any controls.
        XCTAssertTrue(browse.waitForExistence(timeout: 60))
        let fixtures = app.cells.staticTexts["00 B1B Imports-" + run.uuidString].firstMatch
        if fixtures.exists && fixtures.isHittable {
            tapDirectory(fixtures, in: app)
            return
        }
        let onDevice = pickerItem(["在我的 iPhone 上", "我的 iPhone", "我的iPhone", "On My iPhone"], in: app)
        browse.tap()
        if !onDevice.waitForExistence(timeout: 3) {
            // A second tap on the selected Browse tab returns to the locations list.
            browse.tap()
        }
        XCTAssertTrue(onDevice.waitForExistence(timeout: 10))
        onDevice.tap()

        let folder = pickerItem(["MineKnowledge Fake"], in: app)
        XCTAssertTrue(folder.waitForExistence(timeout: 10))
        tapDirectory(folder, in: app)

        XCTAssertTrue(fixtures.waitForExistence(timeout: 10))
        tapDirectory(fixtures, in: app)
    }

    @MainActor
    private func chooseFile(_ name: String, run: UUID, in app: XCUIApplication) {
        app.buttons["import.pick-files"].tap()
        let file = pickerItem([name, name + ".pdf"], in: app)
        browseAppDocuments(run: run, in: app)
        XCTAssertTrue(file.waitForExistence(timeout: 10))
        file.tap()
        let open = app.buttons.matching(NSPredicate(format: "label IN %@", ["打开", "Open", "添加", "Add"])).firstMatch
        if open.waitForExistence(timeout: 3) { open.tap() }
    }

    @MainActor
    private func chooseFolder(_ name: String, run: UUID, in app: XCUIApplication) {
        app.buttons["import.pick-folder"].tap()
        let folder = pickerItem([name], in: app)
        browseAppDocuments(run: run, in: app)
        XCTAssertTrue(folder.waitForExistence(timeout: 10))
        tapDirectory(folder, in: app)
        let open = app.buttons.matching(NSPredicate(format: "label IN %@", ["打开", "Open", "添加", "Add"])).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
    }

    @MainActor
    private func pickerItem(_ labels: [String], in app: XCUIApplication) -> XCUIElement {
        pickerRoot(in: app).descendants(matching: .any).matching(NSPredicate(format: "label IN %@", labels)).firstMatch
    }

    @MainActor
    private func pickerRoot(in app: XCUIApplication) -> XCUIElement {
        app.otherElements.matching(NSPredicate(format: "identifier BEGINSWITH %@", "DOC.browsingRoot")).firstMatch
    }

    @MainActor
    private func tapDirectory(_ item: XCUIElement, in app: XCUIApplication) {
        let cell = pickerRoot(in: app).cells.containing(NSPredicate(format: "label == %@", item.label)).firstMatch
        let icon = cell.images.firstMatch
        if icon.exists {
            icon.tap()
        } else if cell.exists {
            cell.tap()
        } else {
            item.tap()
        }
    }

    @MainActor
    private func attach(_ name: String, app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
