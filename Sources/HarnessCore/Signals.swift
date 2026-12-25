import Foundation

public enum Source: String, CaseIterable, Codable, Sendable {
    case codex = "com.openai.codex"
    case claude = "com.anthropic.claudefordesktop"
    case deepSeek = "com.deepseek.dsh"
    case antigravity = "com.google.antigravity"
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

    /// For the usage history only. What each busy session was last seen doing and
    /// since when, and the endings `update` came across. Counts never read these.
    private var marks = [String: (phase: Snapshot.Phase, since: Date)]()
    private var endings = [UsageEvent]()
    private var noted = false

    mutating func retainSessions(_ ids: Set<String>) {
        last = last.filter { ids.contains($0.key) }
        live.formIntersection(ids)
        marks = marks.filter { ids.contains($0.key) }
    }

    /// What a session is doing and since when. A hook event overrules the files
    /// while it is the newer of the two.
    private func state(_ id: String, _ events: [String: LiveEvent]) -> (phase: Snapshot.Phase?, since: Date) {
        let item = last[id]
        var phase = live.contains(id) ? item?.phase : nil
        var since = item?.date ?? .distantPast
        if let event = events[id], since < event.date || (event.state == .approval && phase == .waiting) {
            since = event.date
            switch event.state {
            case .approval: phase = .approval
            case .question: phase = .waiting
            case .running: phase = .active
            case .ended: phase = nil
            }
        }
        return (phase, since)
    }

    func activity(_ events: [String: LiveEvent], now: Date) -> Report {
        var report = Report()
        report.count = count
        for id in live.union(events.keys) {
            switch state(id, events).phase {
            case .approval: report.approvals += 1
            case .waiting: report.waiting += 1
            case .active:
                let lastActivity = max(last[id]?.date ?? .distantPast, events[id]?.date ?? .distantPast)
                if now.timeIntervalSince(lastActivity) < 12 * 3600 { report.active += 1 }
            default: break
            }
        }
        return report
    }

    /// The sessions behind the counts of `activity`, each with since when.
    func pending(_ events: [String: LiveEvent]) -> [(id: String, kind: Pending.Kind, since: Date)] {
        var found = unread.map { (id: $0.key, kind: Pending.Kind.result, since: $0.value) }
        for id in live.union(events.keys) {
            let (phase, since) = state(id, events)
            switch phase {
            case .approval: found.append((id, .approval, since))
            case .waiting: found.append((id, .question, since))
            default: break
            }
        }
        return found
    }

    /// Results the user need not open. They stop counting as unread.
    mutating func settle<S: Sequence>(_ ids: S) where S.Element == String {
        for id in ids { unread[id] = nil }
    }

    /// Turn changes since the last call, without an app. The first call only
    /// takes stock: a turn already under way has no known beginning.
    mutating func changes(_ events: [String: LiveEvent], now: Date) -> [UsageEvent] {
        guard ready else { return [] }
        var result = endings
        endings = []
        for id in live.union(events.keys).union(marks.keys) {
            let (phase, since) = state(id, events)
            let before = marks[id]?.phase
            guard phase != before else { continue }
            marks[id] = phase.map { ($0, since) }
            guard noted else { continue }
            let asked = before == .approval || before == .waiting
            switch phase {
            case .approval: result.append(UsageEvent(.approvalAsked, at: since, session: id))
            case .waiting: result.append(UsageEvent(.questionAsked, at: since, session: id))
            case .active: result.append(UsageEvent(asked ? .answered : .turnStarted, at: since, session: id))
            // Going quiet is an ending, and `update` records those once the files say
            // how the turn went. A request that simply went away has no such record.
            default: if asked { result.append(UsageEvent(.answered, at: now, session: id)) }
            }
        }
        noted = true
        return result
    }

    private mutating func end(_ item: Snapshot, _ kind: UsageEvent.Kind) {
        endings.append(UsageEvent(kind, at: item.date, session: item.id))
        // A hook can report the next turn before the files confirm this ending.
        if let mark = marks[item.id], mark.since > item.date { return }
        marks[item.id] = nil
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
            let wasBusy = previous?.phase == .active || previous?.phase == .waiting || previous?.phase == .approval
            // A stop counts only when it is newer than the work it ends. Once a request
            // is answered, some clients show an older record again while the turn goes on.
            if item.phase == .stopped, ready, item.date >= start,
               wasBusy && previous.map({ $0.date < item.date }) == true
                || marks[item.id].map({ $0.since <= item.date }) == true {
                end(item, .turnStopped)
            }
            guard item.phase == .finished else { continue }
            let changed = previous.map { $0.generation != item.generation } ?? item.isNewSession
            if ready && item.date >= start && (changed || wasBusy) && acknowledged[item.id] != item.generation {
                end(item, .turnEnded)
                if item.date > viewedThrough { unread[item.id] = item.date }
            }
            // Suppress duplicate idle updates, e.g. title changes after completion.
            acknowledged[item.id] = item.generation
        }
        ready = true
    }
}
