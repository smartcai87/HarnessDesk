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
        case active, finished, stopped, waiting, approval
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
    private var unread = [String: Date]()
    private var acknowledged = [String: String]()
    private var viewedThrough = Date.distantPast
    private let start: Date
    public init(start: Date = Date()) { self.start = start }

    public var count: Int { unread.count }
    public var waiting: Int { last.values.filter { $0.phase == .waiting }.count }

    /// Skip abandoned runs at startup. An observed turn can run for hours,
    /// but an old "started" record must not keep the menu bar blue forever.
    private var live = Set<String>()

    mutating func retainSessions(_ ids: Set<String>) {
        last = last.filter { ids.contains($0.key) }
        live.formIntersection(ids)
    }

    func activity(_ events: [String: LiveEvent], now: Date) -> Report {
        var report = Report()
        report.count = count
        for id in live.union(events.keys) {
            let item = last[id]
            var phase = live.contains(id) ? item?.phase : nil
            if let event = events[id], (item?.date ?? .distantPast) < event.date ||
                (event.state == .approval && phase == .waiting) {
                switch event.state {
                case .approval: phase = .approval
                case .question: phase = .waiting
                case .running: phase = .active
                case .ended: phase = nil
                }
            }
            switch phase {
            case .approval: report.approvals += 1
            case .waiting: report.waiting += 1
            case .active:
                let lastActivity = max(item?.date ?? .distantPast, events[id]?.date ?? .distantPast)
                if now.timeIntervalSince(lastActivity) < 12 * 3600 { report.active += 1 }
            default: break
            }
        }
        return report
    }

    public mutating func clear() {
        unread.removeAll()
    }

    mutating func clear(through date: Date) {
        // A poll can straddle a focus change. Compare the completion time, not
        // the order in which the worker handles the result and the focus event.
        viewedThrough = max(viewedThrough, date)
        unread = unread.filter { $0.value > viewedThrough }
    }

    public mutating func update(_ observations: [Snapshot], completeList: Bool = false) {
        if completeList {
            let ids = Set(observations.map(\.id))
            retainSessions(ids)
        }
        for item in observations {
            let previous = last[item.id]
            last[item.id] = item
            switch item.phase {
            case .active, .approval, .waiting:
                if item.date >= start.addingTimeInterval(-3600) { live.insert(item.id) }
            case .stopped, .finished: live.remove(item.id)
            }
            guard item.phase == .finished else { continue }
            let changed = previous.map { $0.generation != item.generation } ?? item.isNewSession
            let wasBusy = previous?.phase == .active || previous?.phase == .waiting || previous?.phase == .approval
            if ready && item.date >= start && item.date > viewedThrough && (changed || wasBusy)
                && acknowledged[item.id] != item.generation {
                unread[item.id] = item.date
            }
            // Suppress duplicate idle updates, e.g. title changes after completion.
            acknowledged[item.id] = item.generation
        }
        ready = true
    }
}
