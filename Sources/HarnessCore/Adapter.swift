import Foundation

/// Everything Harness Desk knows about one client. A new ability becomes a member
/// here, written once per client, instead of another `switch` over `Source`.
public protocol Adapter: Sendable {
    var source: Source { get }
    /// The client's name in alerts and menus.
    var label: String { get }
    /// One lowercase word the brain names the client by.
    var key: String { get }
    /// Replaces the app's file name in the list.
    var title: String? { get }
    /// What a result alert covers and where it falls short.
    var coverage: String { get }
    /// Wording for a finished turn when "有新结果" would claim too much.
    var resultLabel: String? { get }
    /// Present when the client can load command hooks.
    var hooks: HookSpec? { get }
    /// The client's link for a new session with a task typed in. Only a link
    /// that was seen to leave the sending to the user belongs here.
    var draft: DraftLink? { get }
    /// The client's link that shows one of its sessions, given the identifier
    /// `sessions` reports for it. Following it does what a click on that session
    /// in the client does, and only a link that was seen to do no more belongs
    /// here. Nil where the client has none, and for an identifier in any other
    /// form than the client's own: links that differ by a word can run things.
    func link(to session: String) -> URL?
    /// Where the client's limits can be read from, or why they cannot.
    var quotaCoverage: String { get }
    /// Whether the client writes its limits down on this Mac at all.
    var showsQuota: Bool { get }
    /// Whether a turn under way shows in the client's own files, whatever else
    /// Harness Desk is allowed to see. Only then can the app be told from one
    /// that has gone unused, and only then may it be quit for that.
    var showsWork: Bool { get }
    /// Sessions whose state changed since the last scan.
    func sessions(_ scan: inout Scan) throws -> [Snapshot]
    /// The newest account of the client's limits in files that changed since the
    /// last look. Nil when there is nothing new, or the client keeps none here.
    func quota(_ scan: inout Scan) throws -> Quota?
}

extension Adapter {
    public var title: String? { nil }
    public var resultLabel: String? { nil }
    public var hooks: HookSpec? { nil }
    public var draft: DraftLink? { nil }
    public func link(to session: String) -> URL? { nil }
    public var showsWork: Bool { false }
    public var showsQuota: Bool { false }
    public func quota(_ scan: inout Scan) throws -> Quota? { nil }
}

extension Source {
    public var adapter: any Adapter {
        switch self {
        case .codex: return CodexAdapter()
        case .claude: return ClaudeAdapter()
        case .deepSeek: return DeepSeekAdapter()
        case .antigravity: return AntigravityAdapter()
        }
    }

    public var label: String { adapter.label }

    /// The client a hook command names in its argument.
    public init?(hookClient: String) {
        guard let match = Source.allCases.first(where: { $0.adapter.hooks?.client == hookClient }) else { return nil }
        self = match
    }
}

/// The settings file a client loads command hooks from, and the events Harness Desk asks for.
public struct HookSpec: Sendable {
    /// Passed back by the hook command to say which client is calling.
    public let client: String
    /// Relative to the home folder.
    public let path: String
    public let events: [String]
    /// Shown once the hooks are written, when reloading the client is not enough.
    public let reminder: String?
    /// What a hook prints to let a request for leave through without the
    /// client's own dialog. Nil where the client's hooks cannot answer one, or
    /// where that has not been established.
    public var permit: String? = nil

    static let common = ["PermissionRequest", "PreToolUse", "PostToolUse", "UserPromptSubmit", "Stop", "SessionEnd"]
    /// How a `PermissionRequest` hook lets a request through, in the words both
    /// Claude Code's and Codex's hook references give for it (read 2026-12-21).
    /// Printing nothing leaves the client to ask as usual. Claude Code's
    /// reference adds that a hook cannot approve what one of its own deny rules
    /// refuses. Nothing like that is counted on for Codex. This follows the
    /// references and has not been tried against either client.
    static let allow = "{\"hookSpecificOutput\":{\"hookEventName\":\"PermissionRequest\",\"decision\":{\"behavior\":\"allow\"}}}"
}

/// Each client's parser sits beside its adapter and takes plain data, so it can be tested without files.
enum Parse {}

/// What a client's reader keeps between scans. Confined to the monitor's queue.
public struct Scan {
    struct Stamp: Equatable {
        let date: Date
        let bytes: Int
    }
    let home: URL
    let start: Date
    var stamps = [URL: Stamp]()
    /// The same for the files read for limits, which are read on their own schedule.
    var quotaStamps = [URL: Stamp]()
    /// Session → digests of the identifiers its hook events carry.
    var keys = [String: Set<String>]()
    /// Every session the client still has, set by a reader that saw the whole
    /// index. The monitor then forgets the rest.
    var listed: Set<String>?
    /// Whether a reader may take in what a session said about its last turn.
    /// Off until the user switches the waiting list on.
    var reads = false
    /// Session → what the client wrote down about its last finished turn.
    var briefs = [String: Brief]()
    /// Session → since when its hook reports a request for leave. Set by the
    /// monitor, for a reader whose files tell what became of it.
    var requests = [String: Date]()
    /// Session → when the files showed that such a request had been decided.
    var decided = [String: Date]()
    /// Session → whether its client decides about requests itself, without the user.
    var selfReviewed = [String: Bool]()
    /// The client's index has no columns for a session's name or folder, so they are not asked for.
    var nameless = false

    init(home: URL, start: Date) {
        self.home = home
        self.start = start
    }

    /// Nil while the file is unchanged, or is not a plain file of a usable size.
    /// `seen` stands in for the stamps of the session scan.
    func change(_ file: URL, limit: Int = .max, seen: [URL: Stamp]? = nil) -> Stamp? {
        guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey,
                                                               .isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let date = values.contentModificationDate, let size = values.fileSize,
              size > 0 && size <= limit else { return nil }
        let stamp = Stamp(date: date, bytes: size)
        return (seen ?? stamps)[file] == stamp ? nil : stamp
    }

    /// The end of a log, where the newest lines are.
    func tail(_ file: URL, _ stamp: Stamp, bytes: Int = 512 * 1024) -> Data? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let offset = max(0, stamp.bytes - bytes)
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil else { return nil }
        return try? handle.read(upToCount: stamp.bytes - offset)
    }

    /// For clients that keep one JSON file per session. `read` returns nil to skip
    /// a file, and stamps the ones it understood so they are not parsed again.
    mutating func sessionFiles(in folders: [URL], where accepts: (String) -> Bool = { _ in true },
                               _ read: (inout Scan, String, URL, Stamp, Data) -> Snapshot?) throws -> [Snapshot] {
        let fm = FileManager.default
        var current = Set<String>()
        var changes = [Snapshot]()
        for directory in folders {
            let files = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                                                   options: .skipsHiddenFiles)
            for file in files where file.pathExtension == "json" && accepts(file.lastPathComponent) {
                let id = file.lastPathComponent
                current.insert(id)
                guard let stamp = change(file, limit: 12 * 1024 * 1024), let data = try? Data(contentsOf: file),
                      let item = read(&self, id, file, stamp, data) else { continue }
                changes.append(item)
            }
        }
        listed = current
        return changes
    }
}
