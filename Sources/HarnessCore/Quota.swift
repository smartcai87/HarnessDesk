import Foundation

/// What a client last wrote down about the account's own limits. It is only as
/// fresh as the client's last turn on this Mac: use elsewhere is not seen.
public struct Quota: Equatable, Sendable {
    public struct Window: Equatable, Sendable {
        public enum Level: Int, Comparable, Sendable {
            case fine, tight, critical
            public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
        }

        /// How long the window lasts.
        public let minutes: Int
        /// 0 to 100, as the client reported it.
        public let used: Double
        public let resets: Date

        public init(minutes: Int, used: Double, resets: Date) {
            self.minutes = minutes
            self.used = used
            self.resets = resets
        }

        /// "周", "5 小时": short enough for a row, and reads on with "额度".
        public var label: String {
            if minutes == 10080 { return "周" }
            if minutes == 1440 { return "日" }
            if minutes % 1440 == 0 { return "\(minutes / 1440) 天" }
            if minutes % 60 == 0 { return "\(minutes / 60) 小时" }
            return "\(minutes) 分钟"
        }

        public var starts: Date { resets.addingTimeInterval(-Double(minutes) * 60) }

        public var level: Level { used >= 95 ? .critical : used >= 80 ? .tight : .fine }

        /// The figure describes a window that is over.
        public func lapsed(_ now: Date) -> Bool { now >= resets }

        public enum Outlook: Equatable, Sendable {
            /// At the average pace so far, what is left lasts until the reset.
            case lasts
            case runsOut(Date)
        }

        /// Where the average pace so far leads. Nil when the window is used up or
        /// over, and while a tenth of it has not passed and a pace would be a guess.
        public func outlook(now: Date) -> Outlook? {
            let length = Double(minutes) * 60
            let passed = now.timeIntervalSince(starts)
            guard used < 100, passed >= length / 10, passed < length else { return nil }
            guard used > 0 else { return .lasts }
            let end = starts.addingTimeInterval(passed * 100 / used)
            return end < resets ? .runsOut(end) : .lasts
        }

        /// When the window would be used up at its average pace so far, if that is
        /// before it resets.
        public func runsOut(now: Date) -> Date? {
            if case .runsOut(let end) = outlook(now: now) { return end }
            return nil
        }
    }

    /// Shortest first.
    public let windows: [Window]
    /// The client's own word for the plan.
    public let plan: String?
    public let asOf: Date

    public init(windows: [Window], plan: String? = nil, asOf: Date) {
        self.windows = windows.sorted { $0.minutes < $1.minutes }
        self.plan = plan
        self.asOf = asOf
    }

    /// The windows that have not reset since the client wrote them down.
    public func current(_ now: Date) -> [Window] { windows.filter { !$0.lapsed(now) } }

    /// For one line of a row: "5 小时 38% · 周 71%". Nil once every window is over.
    public func brief(now: Date) -> String? {
        let parts = current(now).map { "\($0.label) \(Int($0.used.rounded()))%" }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    public func level(now: Date) -> Window.Level { current(now).map(\.level).max() ?? .fine }
}

/// Something about a quota that is worth a line to the user.
public enum Advice: Equatable, Sendable {
    /// A window is nearly used up.
    case tight(app: String, Quota.Window)
    /// At the average pace so far, the window runs out well before it resets.
    case pace(app: String, Quota.Window, runsOut: Date)
    /// A window of a day or longer is about to reset with most of it unused.
    case spare(app: String, Quota.Window)

    public var app: String {
        switch self {
        case .tight(let app, _), .pace(let app, _, _), .spare(let app, _): return app
        }
    }

    public var window: Quota.Window {
        switch self {
        case .tight(_, let window), .pace(_, let window, _), .spare(_, let window): return window
        }
    }

    /// The most pressing comes first.
    public var rank: Int {
        switch self {
        case .tight(_, let window): return window.level == .critical ? 0 : 1
        case .pace: return 2
        case .spare: return 3
        }
    }

    /// The same for as long as the same thing is true of the same window, so
    /// that it is said once.
    public var key: String {
        let window = window
        let stem = "\(app)|\(window.minutes)|\(Int(window.resets.timeIntervalSince1970))"
        switch self {
        case .tight: return "tight|" + stem + (window.level == .critical ? "|95" : "|80")
        case .pace: return "pace|" + stem
        case .spare: return "spare|" + stem
        }
    }

    /// At most one line per window, most pressing first.
    public static func about(_ quota: Quota, app: String, now: Date) -> [Advice] {
        quota.current(now).compactMap { window -> Advice? in
            if window.level > .fine { return .tight(app: app, window) }
            let length = Double(window.minutes) * 60
            let left = window.resets.timeIntervalSince(now)
            // A pace that only just misses the reset is no news.
            if window.used >= 50, let end = window.runsOut(now: now),
               window.resets.timeIntervalSince(end) >= length / 10 {
                return .pace(app: app, window, runsOut: end)
            }
            if window.minutes >= 1440, left <= length / 7, window.used < 50 { return .spare(app: app, window) }
            return nil
        }.sorted { $0.rank < $1.rank }
    }
}
