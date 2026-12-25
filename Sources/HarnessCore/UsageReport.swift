import Foundation

/// Sums over the usage history, app by app. Nothing is guessed: time the history
/// does not cover is left out, and a turn or a request whose beginning was not
/// recorded adds no duration.
public struct UsageReport: Equatable, Sendable {
    public struct App: Equatable, Sendable {
        /// In front while the displays were on.
        public var front: TimeInterval = 0
        /// Open at all.
        public var open: TimeInterval = 0
        /// Turns that finished with a reply, and turns that stopped without one.
        public var turns = 0
        public var stopped = 0
        /// From the start of a turn to its end, for turns whose start was seen.
        public var working: TimeInterval = 0
        /// Stops for permission or a question, how many of them were seen to be
        /// answered, and how long those waited.
        public var asks = 0
        public var answered = 0
        public var waited: TimeInterval = 0
        /// Results that were looked at, and how long they had been waiting.
        public var seen = 0
        public var unseen: TimeInterval = 0
        public var switches = 0
        public var dispatches = 0
        /// Times the brain proposed the app for a task.
        public var picks = 0
        /// Such tasks that the user gave to another app instead, by where they went.
        public var moved = [String: Int]()
        /// Times Harness Desk quit the app because it had gone unused.
        public var retired = 0
        /// Requests for leave that a rule of the user's answered.
        public var allowed = 0
        /// Results that were filed as finished without being opened.
        public var settled = 0

        public init() {}

        public var averageWait: TimeInterval? { answered > 0 ? waited / Double(answered) : nil }
        public var averageUnseen: TimeInterval? { seen > 0 ? unseen / Double(seen) : nil }
    }

    public let from: Date
    public let to: Date
    /// By bundle identifier. An app with nothing to count in the period is absent.
    public let apps: [String: App]
    /// How much of the period the history was being kept.
    public let covered: TimeInterval

    /// `events` are in order and may begin before `from`, which is how it is known
    /// what was already open or in front then. Durations count only inside the
    /// period, but a wait that ended in it counts whole. `live` says that the
    /// history is still being kept at `to`.
    public init(_ events: [UsageEvent], from: Date, to: Date, live: Bool) {
        var tally = Tally(from: from, to: to)
        for event in events where event.at <= to { tally.take(event) }
        tally.finish(live: live)
        self.from = from
        self.to = to
        apps = tally.apps.filter { $0.value != App() }
        covered = tally.covered
    }

    /// Something in the sums that is worth a line of its own.
    public enum Finding: Equatable, Sendable {
        /// The app that was in front the longest.
        case most(app: String, front: TimeInterval)
        /// Requests in this app waited longest for an answer, on average.
        case waited(app: String, count: Int, average: TimeInterval)
        /// Results in this app lay longest before they were looked at, on average.
        case unseen(app: String, count: Int, average: TimeInterval)
        /// Open for long and hardly ever in front.
        case parked(app: String, open: TimeInterval, front: TimeInterval)
    }

    /// At most one finding of each kind, and none drawn from a single occurrence.
    public var findings: [Finding] {
        var result = [Finding]()
        // The same sums give the same lines, whatever order the apps come in.
        let rows = apps.sorted { $0.key < $1.key }
        if let top = rows.max(by: { $0.value.front < $1.value.front }), top.value.front >= 600 {
            result.append(.most(app: top.key, front: top.value.front))
        }
        let waits = rows.compactMap { row -> (String, Int, TimeInterval)? in
            guard row.value.answered >= 2, let average = row.value.averageWait, average >= 180 else { return nil }
            return (row.key, row.value.answered, average)
        }
        if let worst = waits.max(by: { $0.2 < $1.2 }) { result.append(.waited(app: worst.0, count: worst.1, average: worst.2)) }
        let results = rows.compactMap { row -> (String, Int, TimeInterval)? in
            guard row.value.seen >= 2, let average = row.value.averageUnseen, average >= 600 else { return nil }
            return (row.key, row.value.seen, average)
        }
        if let worst = results.max(by: { $0.2 < $1.2 }) { result.append(.unseen(app: worst.0, count: worst.1, average: worst.2)) }
        let parked = rows.filter { $0.value.open >= 8 * 3600 && $0.value.front < $0.value.open / 20 }
        if let longest = parked.max(by: { $0.value.open < $1.value.open }) {
            result.append(.parked(app: longest.key, open: longest.value.open, front: longest.value.front))
        }
        return result
    }

    private struct Tally {
        let from: Date
        let to: Date
        var apps = [String: App]()
        var covered: TimeInterval = 0
        /// Since when the history has been on.
        var since: Date?
        var last = Date.distantPast
        var dark = false
        var front: String?
        /// Set only while the app in front is being counted.
        var frontSince: Date?
        var open = [String: Date]()
        var turns = [String: Date]()
        var asked = [String: Date]()
        /// App → the results nobody has looked at yet: whose session each is, and when it came in.
        var results = [String: [(session: String?, at: Date)]]()

        init(from: Date, to: Date) {
            self.from = from
            self.to = to
        }

        func span(_ start: Date, _ end: Date) -> TimeInterval {
            max(0, min(end, to).timeIntervalSince(max(start, from)))
        }

        mutating func stopFront(_ date: Date) {
            if let front, let start = frontSince { apps[front, default: App()].front += span(start, date) }
            frontSince = nil
        }

        /// The results of an app are looked at: all of them, or those of one session.
        mutating func look(_ app: String, _ date: Date, session: String? = nil) {
            let waiting = take(app, session: session)
            guard date >= from else { return }
            for arrived in waiting {
                apps[app, default: App()].seen += 1
                apps[app, default: App()].unseen += max(0, date.timeIntervalSince(arrived))
            }
        }

        /// Takes an app's waiting results off the list: all, or one session's.
        mutating func take(_ app: String, session: String?) -> [Date] {
            guard let session else { return results.removeValue(forKey: app)?.map(\.at) ?? [] }
            let found = results[app]?.filter { $0.session == session }.map(\.at) ?? []
            results[app]?.removeAll { $0.session == session }
            return found
        }

        /// The history stops here. What happens next is not known.
        mutating func close(at date: Date) {
            stopFront(date)
            for (app, start) in open { apps[app, default: App()].open += span(start, date) }
            if let since { covered += span(since, date) }
            since = nil
            dark = false
            front = nil
            open = [:]
            turns = [:]
            asked = [:]
            results = [:]
        }

        mutating func take(_ event: UsageEvent) {
            let date = event.at
            if event.kind == .recordingStarted {
                // A start with no stop before it: the last run did not get to say when it ended.
                if since != nil { close(at: last) }
                since = date
                last = date
                return
            }
            // Lines are only written while the history is on, so it was on by now.
            if since == nil { since = date }
            last = max(last, date)
            let counts = date >= from
            let app = event.app
            switch event.kind {
            case .recordingStarted, .appAdded: break
            case .recordingStopped: close(at: date)
            case .appOpened:
                if let app, open[app] == nil { open[app] = date }
            case .appQuit, .appRemoved:
                guard let app else { break }
                if let start = open.removeValue(forKey: app) { apps[app, default: App()].open += span(start, date) }
                if front == app {
                    stopFront(date)
                    front = nil
                }
                results[app] = nil
            case .focus:
                stopFront(date)
                front = app
                if let app, !dark {
                    frontSince = date
                    look(app, date)
                }
            case .screenOff:
                stopFront(date)
                dark = true
            case .screenOn:
                dark = false
                if let front {
                    frontSince = date
                    look(front, date)
                }
            case .switched:
                if let app, counts { apps[app, default: App()].switches += 1 }
            case .dispatched:
                guard let app, counts else { break }
                apps[app, default: App()].dispatches += 1
                if let meant = event.proposed, meant != app { apps[meant, default: App()].moved[app, default: 0] += 1 }
            case .retired:
                if let app, counts { apps[app, default: App()].retired += 1 }
            case .picked:
                if let app, counts { apps[app, default: App()].picks += 1 }
            case .allowed:
                if let app, counts { apps[app, default: App()].allowed += 1 }
            case .settled:
                guard let app else { break }
                if counts { apps[app, default: App()].settled += 1 }
                // It no longer waits to be looked at, and was not looked at either.
                if let session = event.session {
                    _ = take(app, session: session)
                } else if results[app]?.isEmpty == false {
                    results[app]?.removeLast()
                }
            case .asked, .looked, .peeked, .dropped: break
            case .read:
                // One session's result put away by hand, or every result of the app.
                if let app { look(app, date, session: event.session) }
            case .turnStarted:
                if let session = event.session { turns[session] = date }
            case .turnEnded, .turnStopped:
                guard let app else { break }
                if let session = event.session, let start = turns.removeValue(forKey: session) {
                    apps[app, default: App()].working += span(start, date)
                }
                if event.kind == .turnStopped {
                    if counts { apps[app, default: App()].stopped += 1 }
                    break
                }
                if counts { apps[app, default: App()].turns += 1 }
                // A result that comes in while its app is in front is seen as it arrives.
                if front != app || dark { results[app, default: []].append((event.session, date)) }
            case .approvalAsked, .questionAsked:
                guard let app, let session = event.session else { break }
                if asked[session] == nil { asked[session] = date }
                if counts { apps[app, default: App()].asks += 1 }
            case .answered:
                guard let app, let session = event.session, let start = asked.removeValue(forKey: session),
                      counts else { break }
                apps[app, default: App()].answered += 1
                apps[app, default: App()].waited += max(0, date.timeIntervalSince(start))
            }
        }

        mutating func finish(live: Bool) {
            if since != nil { close(at: live ? to : last) }
        }
    }
}
