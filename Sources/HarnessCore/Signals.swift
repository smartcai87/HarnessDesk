import Foundation

public enum Source: String, CaseIterable, Codable, Sendable {
    case codex = "com.openai.codex"
    case claude = "com.anthropic.claudefordesktop"
    case deepSeek = "com.deepseek.dsh"
    case antigravity = "com.google.antigravity"

    public var label: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude Code"
        case .deepSeek: return "DeepSeek Harness"
        case .antigravity: return "Antigravity"
        }
    }
}

public struct Snapshot {
    public enum Phase: Equatable {
        case active, finished, stopped, waiting
    }
    public var id: String
    public var generation: String
    public var phase: Phase
    public var date: Date
    public var isNewSession: Bool

    public init(_ id: String, _ generation: String, _ phase: Phase, _ date: Date, new: Bool = false) {
        self.id = id
        self.generation = generation
        self.phase = phase
        self.date = date
        self.isNewSession = new
    }
}

/// One unread item per session. Never infer completion from an absent file or a quiet timer.
public struct Tracker {
    private var last: [String: Snapshot] = [:]
    private var ready = false
    private var unread = Set<String>()
    private var acknowledged = [String: String]()
    private let start: Date
    public init(start: Date = Date()) { self.start = start }

    public var count: Int { unread.count }
    public var waiting: Int { last.values.filter { $0.phase == .waiting }.count }

    public mutating func clear() {
        unread.removeAll()
    }

    public mutating func update(_ observations: [Snapshot], completeList: Bool = false) {
        if completeList {
            let ids = Set(observations.map(\.id))
            last = last.filter { ids.contains($0.key) }
        }
        for item in observations {
            let previous = last[item.id]
            last[item.id] = item
            guard item.phase == .finished else { continue }
            let changed = previous.map { $0.generation != item.generation } ?? item.isNewSession
            let wasBusy = previous?.phase == .active || previous?.phase == .waiting
            if ready && item.date >= start && (changed || wasBusy)
                && acknowledged[item.id] != item.generation {
                unread.insert(item.id)
            }
            // Suppress duplicate idle updates, e.g. title changes after completion.
            acknowledged[item.id] = item.generation
        }
        ready = true
    }
}
