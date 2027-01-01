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
    /// forms follow the export's own markers and have not been seen.
    private static let label = try! NSRegularExpression(
        pattern: #"^(?:[^\n]{1,64}? )?(?:Audio|语音|語音) ?(\d{1,3})["″”] ?(?:sec|秒)?([\s\S]*)$"#)
    private static let line = try! NSRegularExpression(
        pattern: #"(?m)^\[(?:Audio|语音|語音)\] ?(\d{1,3})["″”](?=[ \t]*\r?$)"#)

    public static func read(_ value: String) -> Self? {
        let source = value as NSString
        guard let match = label.firstMatch(in: value, range: NSRange(location: 0, length: source.length)),
              let seconds = Int(source.substring(with: match.range(at: 1))) else { return nil }
        return Self(seconds: seconds, text: source.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Whether an exported message is a voice message.
    public static func isVoice(_ text: String) -> Bool {
        line.firstMatch(in: text, options: .anchored, range: NSRange(text.startIndex..., in: text)) != nil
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
