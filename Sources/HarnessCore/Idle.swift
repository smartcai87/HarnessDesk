import Foundation

/// How long each open app has gone unused, counted only while Harness Desk was
/// there to see it. Time the Mac slept through adds nothing, so nothing counts as
/// unused for a night just because the lid was closed.
public struct IdleClock: Sendable {
    public enum State: Sendable {
        /// In front, or something of its own is going on.
        case busy
        case resting
        /// Its state could not be read just now. The count neither grows nor starts again.
        case unknown
    }

    /// The longest stretch between two looks that still counts as watched.
    public static let gap: TimeInterval = 30

    /// Only the apps that were not busy at the last look.
    private var quiet = [String: TimeInterval]()
    private var seen: Date?

    public init() {}

    /// `states` holds every open app. The count for an app begins with the first
    /// look that finds it resting, and begins again after any look that finds it busy.
    public mutating func look(at now: Date, _ states: [String: State]) {
        let passed = seen.map { min(max(now.timeIntervalSince($0), 0), Self.gap) } ?? 0
        seen = now
        var next = [String: TimeInterval]()
        for (app, state) in states {
            switch state {
            case .resting: next[app] = quiet[app].map { $0 + passed } ?? 0
            case .unknown: next[app] = quiet[app]
            case .busy: break
            }
        }
        quiet = next
    }

    public func quiet(_ app: String) -> TimeInterval { quiet[app] ?? 0 }

    /// The app is given a fresh start, as if it had just been used.
    public mutating func reset(_ app: String) {
        if quiet[app] != nil { quiet[app] = 0 }
    }

    /// An open app rests when it is not in front and nothing of its own is seen
    /// going on: no turn under way, no request, no result waiting to be read.
    /// `watched` says that Harness Desk reads the app's sessions. An app it does
    /// not read rests whenever it is not in front, which says little, and is why
    /// such an app is never quit for resting.
    public static func state(inFront: Bool, opening: Bool, watched: Bool, report: Report?) -> State {
        if inFront || opening { return .busy }
        guard watched else { return .resting }
        guard let report, report.available else { return .unknown }
        return report.activity == nil ? .resting : .busy
    }
}
