import CryptoKit
import Foundation

/// Narrow, one-way input. No prompts, commands, responses or permission
/// decisions appear in the message sent to the running workspace.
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

    static func fingerprint(_ id: String) -> String {
        Data(SHA256.hash(data: Data(id.utf8))).base64EncodedString()
    }

    public init?(source: Source, input: Data) {
        guard source == .codex || source == .claude,
              let item = try? JSONDecoder().decode(Input.self, from: input),
              !item.session_id.isEmpty, item.session_id.utf8.count <= 256,
              item.agent_id?.isEmpty != false else { return nil }
        self.source = source
        session = Self.fingerprint(item.session_id)
        tool = item.tool_name.map(Self.fingerprint)
        call = item.tool_use_id.map(Self.fingerprint)
        resumesTool = ["PostToolUse", "PostToolUseFailure", "PermissionDenied"].contains(item.hook_event_name)
        let question = ["AskUserQuestion", "request_user_input"].contains(item.tool_name ?? "")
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
    var state: HookEvent.State { event.state }

    func accepts(_ next: HookEvent) -> Bool {
        // A parallel tool completing does not answer a pending question.
        guard next.resumesTool, state == .question || state == .approval else { return true }
        if let call = event.call, let other = next.call { return call == other }
        if let tool = event.tool, let other = next.tool { return tool == other }
        return true
    }
}
