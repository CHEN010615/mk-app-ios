import MKCoreAdapters
import MKPages
import XCTest

final class StatusMessageTests: XCTestCase {
    func testDocumentedStatusesHaveLocalizedMessages() {
        // MineKnowledge/docs/status-codes.md §2.
        let codes: [UInt32] = [
            10000, 10100, 10200, 10300, 10301,
            20000, 20400, 20600, 20800,
            40000, 40001, 40002, 40100, 40101, 40300, 40301, 40302, 40303,
            40400, 40401, 40402, 40403, 40900, 40901, 40902, 41000, 41500,
            42200, 42201, 42202, 42300, 42500, 42900, 45100, 49900, 49901,
            50000, 50001, 50002, 50003, 50004, 50200, 50201, 50300, 50301,
            50302, 50303, 50400, 50401, 50700, 50701, 52600,
        ]

        for code in codes {
            let key = "status.\(code)"
            XCTAssertEqual(statusMessageKey(for: code), key)
            let message = statusMessage(for: code)
            XCTAssertFalse(message.isEmpty, key)
            XCTAssertNotEqual(message, key)
        }
    }

    func testUnrecognizedCodeInKnownHTTPGroupUsesGroupMessage() {
        XCTAssertEqual(statusMessage(for: 40499), "内容不存在或已删除")
        XCTAssertEqual(statusMessage(for: 40999), "操作发生冲突")
        XCTAssertEqual(statusMessage(for: 40900), "名称已存在")
    }

    func testUnrecognizedHTTPGroupUsesStatusClassMessage() {
        XCTAssertEqual(statusMessage(for: 19900), "尚未完成")
        XCTAssertEqual(statusMessage(for: 29900), "完成")
        XCTAssertEqual(statusMessage(for: 49800), "需要处理后才能继续")
        XCTAssertEqual(statusMessage(for: 59900), "操作失败")
    }
}
