import CryptoKit
import Foundation

/// Narrow, one-way input: the state of a session, with digests that identify
/// it, its tool and its call. No prompts, commands, responses or permission
/// decisions are in it. What a request for leave is about travels in a
/// `HookAsk`, and only while the rule book asks for it.
public struct HookEvent: Codable, Sendable, Equatable {
    public enum State: String, Codable, Sendable {
        case approval, question, running, ended
    }
    public let source: Source
    let session: String
    let state: State
    let tool: String?
    let call: String?
    let resumesTool: Bool

    private struct Input: Decodable {
        let session_id: String
        let hook_event_name: String
        let tool_name: String?
        let tool_use_id: String?
        let agent_id: String?
        let notification_type: String?
    }

    /// Tools that put a question to the user. Their requests are questions, never leave to be given.
    static let questions: Set<String> = ["AskUserQuestion", "request_user_input"]

    static func fingerprint(_ id: String) -> String {
        Data(SHA256.hash(data: Data(id.utf8))).base64EncodedString()
    }

    public init?(source: Source, input: Data) {
        guard source.adapter.hooks != nil,
              let item = try? JSONDecoder().decode(Input.self, from: input),
              !item.session_id.isEmpty, item.session_id.utf8.count <= 256,
              item.agent_id?.isEmpty != false else { return nil }
        self.source = source
        session = Self.fingerprint(item.session_id)
        tool = item.tool_name.map(Self.fingerprint)
        call = item.tool_use_id.map(Self.fingerprint)
        resumesTool = ["PostToolUse", "PostToolUseFailure", "PermissionDenied"].contains(item.hook_event_name)
        let question = Self.questions.contains(item.tool_name ?? "")
        switch item.hook_event_name {
        case "PermissionRequest": state = question ? .question : .approval
        case "PreToolUse" where question: state = .question
        case "Notification" where item.notification_type == "elicitation_dialog": state = .question
        case "Notification" where item.notification_type == "elicitation_complete": state = .running
        case "UserPromptSubmit", "PostToolUse", "PostToolUseFailure", "PermissionDenied":
            state = .running
        case "Stop", "StopFailure", "Interrupt", "SessionEnd":
            state = .ended
        default: return nil
        }
    }
}

struct LiveEvent {
    let event: HookEvent
    let date: Date
    /// The request it reported is not the user's to answer, or not any more, so the session goes on.
    var goesOn = false
    var state: HookEvent.State { goesOn ? .running : event.state }

    func accepts(_ next: HookEvent) -> Bool {
        // A parallel tool completing does not answer a pending question.
        guard next.resumesTool, state == .question || state == .approval else { return true }
        if let call = event.call, let other = next.call { return call == other }
        if let tool = event.tool, let other = next.tool { return tool == other }
        return true
    }
}

/// What the hook helper tells the running app about a request for leave: what
/// it is about, and which rule allows it, if one does. Sent only while the rule
/// book says so. Nothing of it is written down except a request a rule answered.
public struct HookAsk: Codable, Sendable, Equatable {
    public let source: Source
    /// The digest of the session, as a `HookEvent` carries it.
    public let session: String
    public let ask: Ask
    /// The identifier of the rule the helper found to allow the request.
    public var rule: String?
    /// When the helper sent this, in seconds since 1970. It waits `patience`
    /// for the app's word and then lets the client ask as usual, so the app
    /// agrees to nothing that reaches it later than that.
    public var sent: Double?

    public init(source: Source, session: String, ask: Ask, rule: String? = nil, sent: Double? = nil) {
        self.source = source
        self.session = session
        self.ask = ask
        self.rule = rule
        self.sent = sent
    }

    /// The longest message the app takes.
    public static let limit = 16 * 1024
    /// How long the helper waits for the app to agree, and how old a message
    /// the app still agrees to. The second is shorter, so that the app never
    /// writes down as allowed what the helper has already given up on.
    public static let patience = 1.0, freshness = 0.8

    /// Whether the helper that sent this is still waiting for an answer.
    public func fresh(now: Date = Date()) -> Bool {
        guard let sent else { return false }
        let age = now.timeIntervalSince1970 - sent
        return age >= -1 && age <= Self.freshness
    }
}

/// What the helper does with one call from a client. It reads, decides and
/// leaves the talking to its caller, so all of it can be tried without a client.
public struct HookPlan: Equatable, Sendable {
    /// The session's state, as always.
    public var event: HookEvent?
    /// What the request is about, when the rule book wants that passed on.
    public var ask: HookAsk?
    /// The rule that allows the request. The helper still has to hear from the
    /// running app that it agrees before it says so to the client.
    public var rule: Rule?

    /// `book` is only looked at for a request for leave, so that every other
    /// call of the helper reads nothing but what the client handed it.
    public init(source: Source, input: Data, book: @autoclosure () -> RuleBook?) {
        event = HookEvent(source: source, input: input)
        guard source.adapter.hooks != nil,
              let fields = try? JSONSerialization.jsonObject(with: input) as? [String: Any],
              fields["hook_event_name"] as? String == "PermissionRequest",
              let id = fields["session_id"] as? String, !id.isEmpty, id.utf8.count <= 256,
              let tool = fields["tool_name"] as? String, !HookEvent.questions.contains(tool),
              let book = book(), book.details || book.allows,
              let found = Ask(tool: tool, input: fields["tool_input"], folder: fields["cwd"] as? String) else { return }
        // Only a client whose hooks can answer a request has rules applied to it.
        // And not while the session is only planning: there the user asked to be shown first.
        let planning = fields["permission_mode"] as? String == "plan"
        rule = source.adapter.hooks?.permit == nil || planning ? nil : book.rule(for: found, client: source)
        if book.details || rule != nil {
            ask = HookAsk(source: source, session: HookEvent.fingerprint(id), ask: found, rule: rule?.id)
        }
    }

    /// What the helper prints once the app has agreed: the client's own way of
    /// saying that the request may go ahead without its dialog.
    public var reply: Data? {
        guard rule != nil, let source = ask?.source, let text = source.adapter.hooks?.permit else { return nil }
        return Data(text.utf8)
    }
}
