import Foundation

/// A client's own link for starting a session with a task already typed in.
/// Opening it submits nothing: the task waits in the composer of the new session
/// until the user presses Return there.
public struct DraftLink: Equatable, Sendable {
    /// Opens a new session, like `codex://threads/new`.
    public let base: String
    /// The query item that carries the task.
    public let field: String
    /// The longest task, in UTF-16 units, the link is trusted to carry whole.
    /// Claude cuts a longer one short at 14336 without saying so.
    public let limit: Int

    public init(_ base: String, field: String, limit: Int = 4000) {
        self.base = base
        self.field = field
        self.limit = limit
    }

    /// Nil when the task is too long for the link.
    public func url(for task: String) -> URL? {
        guard task.utf16.count <= limit,
              let value = task.addingPercentEncoding(withAllowedCharacters: Self.plain) else { return nil }
        return URL(string: base + "?" + field + "=" + value)
    }

    /// Everything else is escaped. The clients read a raw `+` as a space, and
    /// Codex drops a link that has a raw `#` anywhere in it.
    private static let plain = CharacterSet(charactersIn:
        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}

extension String {
    /// Whether the text as a whole has the given form, a regular expression.
    func fits(_ form: String) -> Bool { range(of: form, options: .regularExpression) == startIndex..<endIndex }
}

/// How one task reaches one client's desktop app. Either way the user sends it.
public enum Handoff: Equatable, Sendable {
    /// Open the link: a new session with the task in its composer.
    case draft(URL)
    /// The client has no such link, or the task is too long for it. The task
    /// goes to the clipboard and the user pastes it.
    case paste

    public init(_ task: String, link: DraftLink?) {
        self = link?.url(for: task).map(Handoff.draft) ?? .paste
    }

    /// The task as it is handed over, without the blank space around it.
    /// Nil when nothing is left.
    public static func task(_ typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }
}
