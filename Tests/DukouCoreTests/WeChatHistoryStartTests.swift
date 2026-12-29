import XCTest
@testable import DukouCore

final class WeChatHistoryStartTests: XCTestCase {
    func testAStatusRowIsNotTheStartOfAChat() {
        for status in ["加载中…", "消息加载失败，点击重试", "Load more messages"] {
            XCTAssertTrue(WeChatHistoryStart(separators: [status, "Monday"]).hasLoadPrompt)
        }
        XCTAssertFalse(WeChatHistoryStart(separators: ["Monday"]).hasLoadPrompt)
        XCTAssertFalse(WeChatHistoryStart(separators: []).hasLoadPrompt)
    }

    func testOnlyCompleteFullHistoryCheckpointsCanResumeIntoFullHistory() throws {
        let all = WeChatForwardRange(unit: .all, value: 1)
        let fixed = WeChatForwardRange(value: 300)
        var record = WeChatForwardInterruption(chat: "Chat", exported: 200, newest: [.init(hash: "a", height: 50)],
                                               batches: ["a", "b"], counts: [98, 100])
        XCTAssertTrue(record.canResume(fixed))
        XCTAssertFalse(record.canResume(all))
        record.allMessages = true
        let saved = try JSONDecoder().decode(WeChatForwardInterruption.self, from: JSONEncoder().encode(record))
        XCTAssertTrue(saved.canResume(all))
        XCTAssertFalse(saved.canResume(fixed))
        record.batches.removeLast()
        XCTAssertFalse(record.canResume(all))
        record.counts.removeLast()
        XCTAssertFalse(record.canResume(all))
    }
}
