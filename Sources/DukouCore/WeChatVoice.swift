import Foundation

/// A voice message as WeChat's list labels it, with the text WeChat made of
/// it if it was ever asked to.
///
/// WeChat's export has neither the recording nor the text: a voice message
/// there is `[Audio] 9"` and nothing more, converted or not. The list has the
/// text, so it is read there and put into the transcript afterwards.
public struct WeChatVoice: Codable, Equatable, Sendable {
    public let seconds: Int
    /// Empty when WeChat has not converted this message.
    public let text: String

    public init(seconds: Int, text: String) { self.seconds = seconds; self.text = text }

    /// Beside the batch's ZIP, so it lives and dies with the batch, and a run
    /// carried on later still has it.
    private static let fileName = "voice.json"

    /// Measured on 4.2.2 in English: `Audio9"sec`, then the text with nothing
    /// between. In multi-select the sender and a space come first. The Chinese
    /// forms are the same words out of 4.2.2's string tables and have not been
    /// seen. Nothing in it is optional: 「I sold the Audio 9" monitor」 is not one.
    private static let label = try! NSRegularExpression(
        pattern: #"^((?:[^\n]{1,64}? )?(?:Audio(?=\d+["″”]sec)|(?:语音|語音)(?=\d+["″”]秒))(\d{1,3})["″”](?:sec|秒))([\s\S]*)$"#)
    /// All there is to a message: the head before it, and the next one or the
    /// end after. A marker pasted into a longer message is not a voice message.
    private static let line = try! NSRegularExpression(
        pattern: #"(?m)^\x{feff}?·[^\n]+\n\d{4}[年-][^\n]+\n\[(?:Audio|语音|語音)\] ?(\d{1,3})["″”](?=\s*(?:\z|^·[^\n]+\n\d{4}[年-]))"#)
    private static let whole = try! NSRegularExpression(
        pattern: #"^\s*\[(?:Audio|语音|語音)\] ?\d{1,3}["″”]\s*$"#)
    /// What WeChat says when it could not, in case it says it in the row.
    private static let failures: Set<String> = [
        "Unable to convert to text. Try again.", "转文字失败，请重试", "轉成文字失敗，請重試。", "语音未能转换", "語音未能轉換",
    ]

    public static func read(_ value: String) -> Self? {
        let source = value as NSString
        guard let match = label.firstMatch(in: value, range: NSRange(location: 0, length: source.length)),
              let seconds = Int(source.substring(with: match.range(at: 2))) else { return nil }
        let text = source.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(seconds: seconds, text: failures.contains(text) ? "" : text)
    }

    /// The label of a voice message without the text WeChat made of it, which
    /// can come at any time; nil for anything else. It is the same message
    /// before and after.
    public static func label(of value: String) -> String? {
        let source = value as NSString
        return label.firstMatch(in: value, range: NSRange(location: 0, length: source.length)).map { source.substring(with: $0.range(at: 1)) }
    }

    /// Whether an exported message is a voice message, and nothing else.
    public static func isVoice(_ text: String) -> Bool {
        whole.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// How many voice messages these batches have, and how many go out with
    /// text. Counted in WeChat's own transcript, not in what was read off the
    /// list: a voice message the list did not show as one, or words that could
    /// not be placed, are exactly what the user should hear about.
    /// `last`: of the newest so many messages only.
    public static func tally(_ batches: [ReadyBatch], last: Int = .max) -> (voices: Int, withText: Int) {
        let messages = batches.flatMap { batch -> [Bool?] in
            guard let (_, data) = try? WeChatExportArchive.source(batch),
                  let transcript = try? WeChatNativeArchive.transcript(data), let records = transcript.records else { return [] }
            let read = load(from: batch.directory)
            var texts = (insert(read, into: transcript.body) == nil ? [] : read.map { !$0.text.isEmpty })[...]
            // nil: not a voice message. Otherwise, whether its text goes out.
            return records.map { isVoice($0.text) ? .some(texts.popFirst() ?? false) : nil }
        }.suffix(last).compactMap { $0 }
        return (messages.count, messages.filter { $0 }.count)
    }

    /// The transcript with each text after its voice message, or nil when the
    /// two do not describe the same voice messages. Order and lengths all have
    /// to agree: words under the wrong message would be worse than none.
    public static func insert(_ voices: [Self], into body: String) -> String? {
        let source = body as NSString
        let matches = line.matches(in: body, range: NSRange(location: 0, length: source.length))
        guard voices.contains(where: { !$0.text.isEmpty }),
              matches.map({ Int(source.substring(with: $0.range(at: 1))) }) == voices.map({ $0.seconds }) else { return nil }
        let result = NSMutableString(string: body)
        for (match, voice) in zip(matches, voices).reversed() where !voice.text.isEmpty {
            // One line: a line of its own could be taken for the head of the
            // next message, which is told by how it starts.
            let words = voice.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            result.insert(" " + words, at: NSMaxRange(match.range))
        }
        return result as String
    }

    /// Oldest first, as the transcript has them.
    public static func save(_ voices: [Self], in directory: URL) throws {
        let file = directory.appendingPathComponent(fileName)
        try JSONEncoder().encode(voices).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public static func load(from directory: URL) -> [Self] {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(fileName)) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    /// Whether this batch has words its ZIP lacks, and so cannot go out as is.
    public static func hasText(in directory: URL) -> Bool { load(from: directory).contains { !$0.text.isEmpty } }
}
