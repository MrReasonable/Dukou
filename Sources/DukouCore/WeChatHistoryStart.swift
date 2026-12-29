/// What stands above the first message of a list: time labels and notices.
/// Never persisted or written to diagnostics.
public struct WeChatHistoryStart: Equatable, Sendable {
    public let separators: [String]

    public init(separators: [String]) { self.separators = separators }

    /// A status row can look like a time separator. Check only the prefix:
    /// a message whose body discusses a loading error is still a message.
    public var hasLoadPrompt: Bool {
        let prompts = ["加载中", "正在加载", "加载失败", "重新加载", "点击重试", "查看更多消息", "加载更多",
                       "loading", "failed to load", "try again", "load more", "view more messages"]
        return separators.contains { text in
            let lower = text.lowercased()
            return prompts.contains { lower.contains($0) }
        }
    }
}
