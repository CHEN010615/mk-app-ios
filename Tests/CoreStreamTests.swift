import MKCore
import MKCoreAdapters
import Synchronization
import XCTest

final class CoreStreamTests: XCTestCase {
    func testEndOfCoreStreamFinishesIteration() async throws {
        var iterator = AnswerStreamFixture().events().makeAsyncIterator()

        let answer = try await iterator.next()
        XCTAssertEqual(answer, .delta(text: "片段"))
        let end = try await iterator.next()
        XCTAssertNil(end)
        let afterEnd = try await iterator.next()
        XCTAssertNil(afterEnd)
    }

    func testLeavingObservationReleasesCoreStreamWithoutStoppingAnswer() async throws {
        weak var observedStream: AnswerStreamFixture?
        do {
            let source = AnswerStreamFixture()
            observedStream = source
            for try await answer in source.events() {
                XCTAssertEqual(answer, .delta(text: "片段"))
                break
            }
        }

        XCTAssertNil(observedStream)
    }

    func testCancelledObservationDiscardsAnInFlightAnswer() async throws {
        let task = Task {
            let source = AnswerStreamFixture(onRead: {
                withUnsafeCurrentTask { $0?.cancel() }
            })
            var iterator = source.events().makeAsyncIterator()
            return try await iterator.next()
        }

        let answer = try await task.value
        XCTAssertNil(answer)
    }
}

private final class AnswerStreamFixture: AnswerStreamProtocol {
    private let readCount = Mutex(0)
    private let onRead: @Sendable () -> Void

    init(onRead: @escaping @Sendable () -> Void = {}) {
        self.onRead = onRead
    }

    func next() async -> AnswerEvent? {
        onRead()
        return readCount.withLock { count in
            count += 1
            return count == 1 ? .delta(text: "片段") : nil
        }
    }

    func cancel() {
        XCTFail("Releasing observation must leave the answer running")
    }
}
