import Foundation

/// Raw values are also the priority for both a single row and the whole desk.
public enum Activity: Int, CaseIterable, Sendable {
    case processing, result, question, approval

    public var label: String {
        switch self {
        case .approval: return "等待授权"
        case .question: return "等待回答"
        case .result: return "有新结果"
        case .processing: return "处理中"
        }
    }
}

public struct Report: Equatable, Sendable {
    public var count = 0
    public var waiting = 0
    public var approvals = 0
    public var active = 0
    public var available = false
    public var sessions = 0
    public init() {}

    public var activity: Activity? {
        if approvals > 0 { return .approval }
        if waiting > 0 { return .question }
        if count > 0 { return .result }
        return active > 0 ? .processing : nil
    }

    public func number(_ kind: Activity) -> Int {
        switch kind {
        case .approval: return approvals
        case .question: return waiting
        case .result: return count
        case .processing: return active
        }
    }

    public static func combined<S: Sequence>(_ reports: S) -> Report where S.Element == Report {
        reports.reduce(into: Report()) { total, row in
            total.approvals += row.approvals
            total.waiting += row.waiting
            total.count += row.count
            total.active += row.active
        }
    }

    /// A window has no session ID. Only use it as evidence of at least one
    /// request, never as a second unread item or as proof of completion.
    public mutating func observeControls(_ activity: Activity?) {
        switch activity {
        case .approval: approvals = max(approvals, 1)
        case .question: waiting = max(waiting, 1)
        case .processing: if approvals == 0 && waiting == 0 { active = max(active, 1) }
        default: break
        }
    }

    public mutating func hideLiveActivity() {
        approvals = 0
        waiting = 0
        active = 0
    }
}

/// Only examine actionable control labels in the same panel. Do not match
/// prose, window titles, tool output, single "Allow" links, or generic dialogs.
public enum ControlSignals {
    private static let allow: Set<String> = [
        "允许", "允许一次", "仅允许一次", "始终允许", "本次允许", "批准", "批准一次",
        "同意并运行", "允许运行", "运行命令", "是，继续", "是，执行", "是的，继续",
        "allow", "allow once", "allow this time", "always allow", "approve",
        "approve once", "approve this time", "run command", "yes, proceed",
        "yes, allow once", "allow for this session", "allow this session"
    ]
    private static let deny: Set<String> = [
        "拒绝", "不允许", "不批准", "拒绝执行", "不，告诉 codex 如何调整", "拒绝运行",
        "deny", "decline", "reject", "don't allow", "do not allow",
        "no, and tell codex what to do differently"
    ]
    private static let question: Set<String> = [
        "提交回答", "提交答案", "回答问题", "提交回复", "submit answers", "submit answer",
        "answer questions", "answer question", "submit response"
    ]
    private static let stop: Set<String> = [
        "停止生成", "停止响应", "停止回答", "停止当前回合", "stop generating",
        "stop response", "stop turn", "stop streaming"
    ]

    public static func classify(_ labels: [String]) -> Activity? {
        let names = Set(labels.compactMap { label -> String? in
            guard label.utf8.count <= 160 else { return nil }
            return label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                .replacingOccurrences(of: "’", with: "'")
        })
        if !names.isDisjoint(with: allow) && !names.isDisjoint(with: deny) { return .approval }
        if !names.isDisjoint(with: question) { return .question }
        if !names.isDisjoint(with: stop) { return .processing }
        return nil
    }
}
