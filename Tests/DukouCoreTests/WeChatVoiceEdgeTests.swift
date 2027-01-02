import Foundation
import XCTest
@testable import DukouCore

/// Where the text of voice messages could go wrong: under another message,
/// late, or in the way of an export that is fine without it.
final class WeChatVoiceEdgeTests: XCTestCase {
    private var temporary: TemporaryInbox!
    override func setUpWithError() throws { temporary = TemporaryInbox() }
    override func tearDown() { temporary = nil }

    private func message(_ sender: String, _ minute: Int, _ text: String) -> String {
        "·\(sender)\n2026-9-8 09:\(String(format: "%02d", minute))\n\(text)\n"
    }
    private func body(_ messages: [String]) -> String { messages.joined(separator: "\n") }

    private func batch(_ data: Data) throws -> ReadyBatch {
        let stage = try BatchStaging.create(in: temporary.inbox)
        let id = UUID(), name = "聊天记录.zip"
        try data.write(to: stage.destination(for: id, displayName: name))
        let item = ManifestItem(id: id, displayName: name, relativePath: stage.relativePath(for: id, displayName: name),
                                contentType: "public.zip-archive", byteCount: Int64(data.count), itemIndex: 0, attachmentIndex: 0, loadStrategy: .fileURL)
        let ready = try stage.commit(manifest: BatchManifest(batchID: stage.batchID, createdAt: Date(), items: [item]), diagnostics: nil, intent: nil, in: temporary.inbox)
        return try XCTUnwrap(InboxReader(inbox: temporary.inbox).batch(at: ready))
    }
    private func archive(_ text: String) throws -> Data {
        let folder = temporary.root.appendingPathComponent(UUID().uuidString), zip = temporary.root.appendingPathComponent(UUID().uuidString + ".zip")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data(text.utf8).write(to: folder.appendingPathComponent("Chat History.txt"))
        try tar(["-c", "--format=zip", "-f", zip.path, "-C", folder.path, "Chat History.txt"])
        return try Data(contentsOf: zip)
    }
    private func tar(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        process.arguments = arguments
        try process.run(); process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
    }
    private func unzip(_ file: URL) throws -> URL {
        let destination = temporary.root.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        try tar(["-xf", file.path, "-C", destination.path])
        return destination
    }

    // MARK: Pairing

    /// A typed message is read as a voice message, and a pasted line of an
    /// older export is taken for one in the transcript: the counts agree.
    func testTypedTextNeverEndsUpUnderAVoiceMessage() throws {
        // Oldest first: Ann types, Bob speaks, Ann pastes.
        let labels = ["Ann Audio 9\" speaker arrived", "Bob Audio9\"secsee you at noon", "Ann from the notes:\n[Audio] 9\""]
        let text = body([message("Ann", 1, "Audio 9\" speaker arrived"), message("Bob", 2, "[Audio] 9\""),
                         message("Ann", 3, "from the notes:\n[Audio] 9\"")])
        let result = WeChatVoice.insert(labels.compactMap(WeChatVoice.read), into: text) ?? text
        let records = try WeChatTranscriptRecord.parse(result)
        XCTAssertFalse(records[1].text.contains("speaker arrived"), "Bob is given Ann's typed words: \(records[1].text)")
        XCTAssertFalse(records[2].text.contains("see you at noon"), "Ann is given Bob's spoken words: \(records[2].text)")
    }

    /// One typed message with the word and an inch mark costs the whole batch.
    func testOneTypedMessageDoesNotCostTheBatchItsText() {
        let labels = ["Ann I sold the Audio 9\" monitor", "Bob Audio5\"sechello"]
        let text = body([message("Ann", 1, "I sold the Audio 9\" monitor"), message("Bob", 2, "[Audio] 5\"")])
        XCTAssertTrue(WeChatVoice.insert(labels.compactMap(WeChatVoice.read), into: text)?.contains("hello") == true)
    }

    func testOnePastedMarkerDoesNotCostTheBatchItsText() {
        let labels = ["Ann you wrote\n[Audio] 9\"", "Bob Audio5\"sechello"]
        let text = body([message("Ann", 1, "you wrote\n[Audio] 9\""), message("Bob", 2, "[Audio] 5\"")])
        XCTAssertTrue(WeChatVoice.insert(labels.compactMap(WeChatVoice.read), into: text)?.contains("hello") == true)
    }

    // MARK: Text that lands late

    /// WeChat puts the text straight after the label, with no space.
    func testTextThatLandsLateIsTheSameMessage() {
        XCTAssertNotNil(WeChatRowText.compare("Audio9\"sec", now: "Audio9\"secsee you"))
    }
    func testTheWalkSurvivesTextThatLandsLate() {
        var walk = WeChatFocusWalk(from: .init(index: 0, count: 45, text: "Audio9\"sec", below: ["hi", "ok"]))
        XCTAssertTrue(walk.rebind(.init(index: 45, count: 90, text: "Audio9\"secsee you", below: ["hi", "ok"])))
    }
    func testThePlaceSurvivesTextThatLandsLate() {
        var view = WeChatViewport(rows: [.init(text: "a", y: 0, height: 57), .init(text: "Audio9\"sec", y: 57, height: 57), .init(text: "b", y: 114, height: 57)], anchorIndex: 1)
        XCTAssertNoThrow(try view.resume([.init(text: "a", y: -40, height: 57), .init(text: "Audio9\"secsee you", y: 17, height: 97), .init(text: "b", y: 114, height: 57)]))
    }

    /// The first run left a voice message near the end without text; carrying
    /// on converts it before looking for the place.
    func testAnInterruptedRunIsFoundAgainAfterConversion() throws {
        func mark(_ text: String, _ height: Double = 57) -> WeChatMessageMark {
            WeChatVoice.label(of: text).map { .init(hash: $0, height: 0) } ?? .init(hash: text, height: height)
        }
        var search = WeChatResumeSearch(window: [mark("ok"), mark("Audio9\"sec"), mark("hi")])
        for now in [mark("ok"), mark("Audio9\"secsee you", 97), mark("hi")] { search.add(now) }
        XCTAssertEqual(try search.arrivals(), 0)
    }

    // MARK: Updating a note

    /// The second export of `updateNote`.
    private func note(_ texts: Int) throws -> WeChatNote {
        let ready = try WeChatExportArchive.merge([batch(archive(body((0..<texts).map(line))))], chat: "Test", fallbackCounts: [texts], in: temporary.inbox, markdown: true)
        let folder = try unzip(try XCTUnwrap(InboxReader(inbox: temporary.inbox).batch(at: ready)).items[0].url)
        return try XCTUnwrap(WeChatNote.latest(chat: "Test", in: folder))
    }
    private func line(_ n: Int) -> String {
        "·\(n % 2 == 0 ? "Ann" : "Bob")\n2026-9-8 \(String(format: "%02d:%02d", 9 + n / 60, n % 60))\nmessage \(n)\n"
    }
    private func second(_ records: [WeChatTranscriptRecord], covered: Int) -> Int { min(records.count, records.count - covered + WeChatNote.overlap) }

    func testTheSecondExportFindsTheEndWhenTwoMessagesWereDeleted() throws {
        let note = try note(100)
        // Two of the last forty were deleted since; then one voice.
        let now = try WeChatTranscriptRecord.parse(body((0..<100).filter { $0 != 65 && $0 != 85 }.map(line) + ["·Ann\n2026-9-8 11:00\n[Audio] 9\"\n"]))
        let covered = try XCTUnwrap(note.covered(in: now), "the first export finds it")
        XCTAssertEqual(covered, 98)
        XCTAssertNotNil(note.covered(in: now.suffix(second(now, covered: covered))), "the second does not")
    }
    func testTheSecondExportFindsTheEndWhenTwentyFiveMessagesArrivedMeanwhile() throws {
        let note = try note(100)
        let first = try WeChatTranscriptRecord.parse(body((0..<100).map(line) + ["·Ann\n2026-9-8 11:00\n[Audio] 9\"\n"]))
        let size = second(first, covered: try XCTUnwrap(note.covered(in: first)))
        let later = try WeChatTranscriptRecord.parse(body((0..<100).map(line) + ["·Ann\n2026-9-8 11:00\n[Audio] 9\"\n"] + (121..<146).map(line)))
        XCTAssertNotNil(note.covered(in: later), "all that was asked for once still has it")
        XCTAssertNotNil(note.covered(in: later.suffix(size)))
    }

    // MARK: Delivery

    /// Same ZIP, with and without words for it: one is delivered as it is.
    func testAnExportTheReaderRefusesIsStillDelivered() throws {
        var data = try archive(message("Bob", 1, "[Audio] 9\""))
        // Encrypted flag in the central directory: refused by the reader.
        let central = try XCTUnwrap(data.range(of: Data([0x50, 0x4b, 0x01, 0x02]))).lowerBound
        data[central + 8] |= 1
        let plain = try batch(data), voiced = try batch(data)
        func prepare(_ source: ReadyBatch) throws -> [URL] {
            try WeChatExportArchive.prepare([source], chat: "Test", fallbackCounts: [1], mergeArchives: false, htmlPreview: false, in: temporary.inbox)
        }
        XCTAssertNoThrow(try prepare(plain), "control")
        try WeChatVoice.save([.init(seconds: 9, text: "hello")], in: voiced.directory)
        XCTAssertEqual(try prepare(voiced), [voiced.directory], "WeChat's own, since it cannot be rewritten")
        XCTAssertTrue(FileManager.default.fileExists(atPath: voiced.directory.path))
    }

    /// One that can be rewritten is, next to one that cannot; and when the run
    /// is called off in between, WeChat's own files are still there.
    func testWeChatsOwnFilesOutliveAFailedRun() throws {
        var broken = try archive(message("Ann", 1, "[Audio] 5\""))
        let central = try XCTUnwrap(broken.range(of: Data([0x50, 0x4b, 0x01, 0x02]))).lowerBound
        broken[central + 8] |= 1
        let first = try batch(broken), second = try batch(archive(message("Bob", 2, "[Audio] 9\"")))
        try WeChatVoice.save([.init(seconds: 5, text: "one")], in: first.directory)
        try WeChatVoice.save([.init(seconds: 9, text: "two")], in: second.directory)
        func prepare(_ check: () throws -> Void) throws -> [URL] {
            // Read anew each time: a file that goes out as it is gets renamed.
            let now = try [first, second].map { try XCTUnwrap(InboxReader(inbox: temporary.inbox).batch(at: $0.directory)) }
            return try WeChatExportArchive.prepare(now, chat: "Test", fallbackCounts: [1, 1], mergeArchives: false, htmlPreview: false, in: temporary.inbox, checkCancellation: check)
        }
        let whole = try prepare {}
        XCTAssertEqual(whole.first, first.directory)
        XCTAssertNotEqual(whole.last, second.directory)
        var checks = 0
        _ = try prepare { checks += 1 }
        for stop in 1...checks {
            var seen = 0
            _ = try? prepare { seen += 1; if seen == stop { throw CancellationError() } }
            XCTAssertNotNil(InboxReader(inbox: temporary.inbox).batch(at: first.directory), "stopped at \(stop)")
            XCTAssertNotNil(InboxReader(inbox: temporary.inbox).batch(at: second.directory), "stopped at \(stop)")
        }
    }

    // MARK: What the user is told

    func testTheTallyCountsWhatGoesOut() throws {
        let text = body([message("Bob", 1, "[Audio] 5\""), message("Ann", 2, "hi"), message("Bob", 3, "[Audio] 9\""), message("Bob", 4, "[Audio] 7\"")])
        func tally(_ voices: [WeChatVoice], last: Int = .max) throws -> [Int] {
            let batch = try batch(archive(text))
            try WeChatVoice.save(voices, in: batch.directory)
            let count = WeChatVoice.tally([batch], last: last)
            return [count.voices, count.withText]
        }
        let read = [WeChatVoice(seconds: 5, text: "one"), .init(seconds: 9, text: ""), .init(seconds: 7, text: "three")]
        XCTAssertEqual(try tally(read), [3, 2])
        XCTAssertEqual(try tally(read, last: 2), [2, 1])
        XCTAssertEqual(try tally(read, last: 0), [0, 0])
        XCTAssertEqual(try tally([read[0], read[2]]), [3, 0], "they do not agree, so none goes in")
        XCTAssertEqual(try tally([]), [3, 0], "none was recognised")
    }

    func testAFailureNoticeIsNotSpokenText() {
        XCTAssertEqual(WeChatVoice.read("Audio9\"secUnable to convert to text. Try again."), WeChatVoice(seconds: 9, text: ""))
    }

    func testLineEndingsAndAByteOrderMarkDoNotMatter() {
        let plain = body([message("Ann", 1, "[Audio] 9\""), message("Bob", 2, "[Audio] 5\"")])
        let voices = [WeChatVoice(seconds: 9, text: "one"), .init(seconds: 5, text: "two")]
        for text in [plain, "\u{feff}" + plain, plain.replacingOccurrences(of: "\n", with: "\r\n")] {
            let result = WeChatVoice.insert(voices, into: text)
            XCTAssertTrue(result?.contains("[Audio] 9\" one") == true && result?.contains("[Audio] 5\" two") == true)
        }
    }
}
