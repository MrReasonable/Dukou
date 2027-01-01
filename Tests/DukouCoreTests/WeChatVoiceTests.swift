import Foundation
import XCTest
@testable import DukouCore

final class WeChatVoiceTests: XCTestCase {
    func testReadsVoiceMessagesOffTheList() {
        XCTAssertEqual(WeChatVoice.read("Audio9\"sec"), WeChatVoice(seconds: 9, text: ""))
        XCTAssertEqual(WeChatVoice.read("Audio9\"secSee you at 5\"\nthen"), WeChatVoice(seconds: 9, text: "See you at 5\"\nthen"))
        XCTAssertEqual(WeChatVoice.read("Ann Lee Audio60\"secHello"), WeChatVoice(seconds: 60, text: "Hello"), "multi-select puts the sender first")
    }

    func testOtherMessagesAreNotVoice() {
        for label in ["Audio", "Audio is broken again", "Photo", "", "9\"", "Ann 9\" pizza"] { XCTAssertNil(WeChatVoice.read(label), label) }
    }

    private let body = "·Ann\n2026年9月8日 09:10\n[Audio] 9\"\n\n·Me\n2026年9月8日 09:11\nhi\n\n·Ann\n2026年9月8日 09:12\n[Audio] 5\"\n"

    func testTextGoesAfterItsOwnMessage() throws {
        let text = try XCTUnwrap(WeChatVoice.insert([.init(seconds: 9, text: "one\n·two"), .init(seconds: 5, text: "")], into: body))
        XCTAssertEqual(text, body.replacingOccurrences(of: "[Audio] 9\"", with: "[Audio] 9\" one ·two"))
        XCTAssertEqual(try WeChatTranscriptRecord.parse(text).count, 3)
    }

    func testNothingIsInsertedUnlessEveryVoiceMessageAgrees() {
        let nine = WeChatVoice(seconds: 9, text: "one"), five = WeChatVoice(seconds: 5, text: "two")
        XCTAssertNotNil(WeChatVoice.insert([nine, five], into: body))
        XCTAssertNil(WeChatVoice.insert([five, nine], into: body), "order")
        XCTAssertNil(WeChatVoice.insert([nine], into: body), "count")
        XCTAssertNil(WeChatVoice.insert([nine, .init(seconds: 6, text: "two")], into: body), "length")
        XCTAssertNil(WeChatVoice.insert([.init(seconds: 9, text: ""), .init(seconds: 5, text: "")], into: body), "nothing to add")
    }
}
