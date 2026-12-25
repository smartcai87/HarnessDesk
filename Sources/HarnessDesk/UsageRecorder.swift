import AppKit
import HarnessCore

/// Owns the optional usage history. Until recording is switched on it holds no
/// file, and nothing here touches the disk.
final class UsageRecorder: @unchecked Sendable {
    /// Nil or a temporary place in checks, which must never reach the user's own history.
    let file: URL?
    private let queue = DispatchQueue(label: "dev.smart.harnessdesk.usage", qos: .utility)
    private var store: UsageStore?
    /// A write failed and the file was let go.
    var failed: (@MainActor () -> Void)?

    init(file: URL?) { self.file = file }

    /// Each build keeps its own history, as it keeps its own preferences.
    static var standard: URL? {
        let name = Bundle.main.bundleIdentifier ?? "dev.smart.HarnessDesk.debug"
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent(name).appendingPathComponent("usage.sqlite")
    }

    /// Opens the history, creating it on first use. False when it cannot be written.
    func open() -> Bool {
        guard let file else { return false }
        return queue.sync {
            if store == nil { store = try? UsageStore(file: file) }
            return store != nil
        }
    }

    /// Returns once everything handed over so far is in the file.
    func close() { queue.sync { store = nil } }

    func write(_ events: [UsageEvent]) {
        guard !events.isEmpty else { return }
        queue.async { [self] in
            guard let store else { return }
            do {
                try store.append(events)
            } catch {
                self.store = nil
                DispatchQueue.main.async { self.failed?() }
            }
        }
    }

    /// Forgets what has outlived its keep, recording or not. Never creates a file.
    func expire(now: Date = Date()) {
        guard let file else { return }
        queue.async { [self] in
            if let store {
                try? store.prune(now: now)
            } else if FileManager.default.fileExists(atPath: file.path) {
                try? UsageStore(file: file).prune(now: now)
            }
        }
    }

    /// How much history there is, recording or not. Nil when there is no file.
    func summary() -> (count: Int, first: Date?)? {
        queue.sync {
            if let store { return try? store.summary() }
            guard let file, FileManager.default.fileExists(atPath: file.path) else { return nil }
            return try? UsageStore(file: file).summary()
        }
    }

    /// Sums over the history between two moments, recording or not. Nil when
    /// there is no history to read. Lines from before `from` are read as far back
    /// as the last time the history was switched on, since they say what was
    /// open and in front when the period began, but no further than a month.
    func report(from: Date, to: Date, _ done: @escaping @MainActor (UsageReport?) -> Void) {
        queue.async { [self] in
            var result: UsageReport?
            let reader = store ?? file.flatMap { FileManager.default.fileExists(atPath: $0.path) ? try? UsageStore(file: $0) : nil }
            if let reader {
                // A history that was first switched on inside the period has no earlier start.
                let begin = max((try? reader.started(before: from)) ?? from, from.addingTimeInterval(-30 * 86400))
                if let events = try? reader.events(since: begin, limit: 300_000) {
                    result = UsageReport(events, from: from, to: to, live: store != nil)
                }
            }
            DispatchQueue.main.async { done(result) }
        }
    }

    /// The same sums at once, for the one caller that has to answer on the spot.
    func reportNow(from: Date, to: Date) -> UsageReport? {
        queue.sync {
            let reader = store ?? file.flatMap { FileManager.default.fileExists(atPath: $0.path) ? try? UsageStore(file: $0) : nil }
            guard let reader else { return nil }
            let begin = max((try? reader.started(before: from)) ?? from, from.addingTimeInterval(-30 * 86400))
            return (try? reader.events(since: begin, limit: 300_000)).map { UsageReport($0, from: from, to: to, live: store != nil) }
        }
    }

    /// Deletes the history. If recording was on, it carries on in a new file.
    func erase() -> Bool {
        guard let file else { return false }
        return queue.sync {
            let recording = store != nil
            store = nil
            let erased = (try? UsageStore.erase(file)) != nil
            if recording { store = try? UsageStore(file: file) }
            return erased
        }
    }
}
