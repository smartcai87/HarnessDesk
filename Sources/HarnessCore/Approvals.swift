import Foundation

/// What a client asks leave for, as its hook tells it. Built only while the
/// user has the waiting list or the rules switched on.
public struct Ask: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// A command line for a shell.
        case command
        /// A file to be read or written.
        case path
        /// A tool known only by its name.
        case other
    }

    public var tool: String
    public var kind: Kind
    /// The command line or the file. For `other`, the address, search or prompt
    /// the tool was given, if any. No rule looks at that. It is shown, and
    /// written down with a request that a rule allowed.
    public var detail: String
    /// The folder the session works in.
    public var folder: String
    /// False when `detail` had to be cut. A cut request is shown and never matched.
    public var whole: Bool
    /// The request carries something Harness Desk does not know the meaning of,
    /// such as leave to run outside a sandbox. It is shown and never matched.
    public var odd: Bool

    public static let toolLimit = 80, detailLimit = 1000, folderLimit = 512
    /// The tools whose `command` is a line for a shell. Both Claude Code and
    /// Codex call theirs `Bash`. Any other tool that carries a `command`, such
    /// as Codex's `apply_patch`, carries something Harness Desk cannot weigh.
    static let shells: Set<String> = ["Bash"]
    /// What may come with a command without changing what the command does.
    static let harmless: Set<String> = ["command", "description", "timeout", "timeout_ms", "run_in_background", "workdir", "cwd"]
    static let pathFields = ["file_path", "path", "notebook_path"]
    /// What may come with a file: the text to put in it, or which part of it is
    /// meant. A second file, an address, a repository or an action would make the
    /// request about more than that one file on this Mac.
    static let contents: Set<String> = [
        "content", "old_string", "new_string", "replace_all", "edits", "new_source", "cell_id", "cell_type", "edit_mode",
        "offset", "limit", "pages", "allow_large"
    ]
    static let shownFields = ["url", "query", "pattern", "prompt"]

    public init(tool: String, kind: Kind, detail: String, folder: String, whole: Bool = true, odd: Bool = false) {
        self.tool = tool
        self.kind = kind
        self.detail = detail
        self.folder = folder
        self.whole = whole
        self.odd = odd
    }

    /// Reads a hook's `tool_name`, `tool_input` and `cwd`. Nil when there is no
    /// tool name or no folder to speak of.
    public init?(tool: String?, input: Any?, folder: String?) {
        guard let tool, !tool.isEmpty, tool.count <= Self.toolLimit, !tool.contains(where: \.isNewline),
              let folder, folder.hasPrefix("/"), folder.count <= Self.folderLimit else { return nil }
        let fields = input as? [String: Any] ?? [:]
        var text = ""
        var odd = false
        if Self.shells.contains(tool) {
            // A shell is asked for a command and nothing else, even when none came along.
            kind = .command
            if let line = fields["command"] as? String {
                text = line
            } else if let words = fields["command"] as? [String], !words.isEmpty {
                text = words.map(Self.quoted).joined(separator: " ")
            } else {
                odd = true
            }
            // Something else that comes along may change what running it means.
            if Self.holds(fields, besides: Self.harmless) { odd = true }
            // A folder of its own makes it another command than the one a rule was made for.
            for key in ["workdir", "cwd"] {
                if let other = fields[key] as? String, other != folder { odd = true }
            }
        } else if fields["command"] != nil {
            kind = .other
            odd = true
        } else if let field = Self.pathFields.first(where: { (fields[$0] as? String)?.isEmpty == false }) {
            kind = .path
            text = fields[field] as? String ?? ""
            odd = Self.holds(fields, besides: Self.contents.union([field]))
        } else {
            kind = .other
            text = Self.shownFields.lazy.compactMap { fields[$0] as? String }.first ?? ""
        }
        self.tool = tool
        self.folder = folder
        self.odd = odd
        whole = text.count <= Self.detailLimit && !(kind == .command && text.isEmpty)
        detail = whole ? text : String(text.prefix(Self.detailLimit))
    }

    /// Whether a request carries anything but the parameters named. One that is
    /// off or empty does not count.
    private static func holds(_ fields: [String: Any], besides known: Set<String>) -> Bool {
        fields.contains { key, value in !known.contains(key) && !(value is NSNull) && (value as? Bool) != false }
    }

    /// One word of a command given as a list, written so that the line can be
    /// read back in only one way.
    static func quoted(_ word: String) -> String {
        if !word.isEmpty, word.unicodeScalars.allSatisfy({ Rule.plainScalars.contains($0) && $0 != " " }) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The request in a few words: "运行 npm test", "Edit Sources/App.swift", "使用 WebFetch".
    public var line: String {
        switch kind {
        case .command:
            return "运行 " + (Brief.line(detail, 160) ?? "一条命令") + (whole ? "" : "…")
        case .path:
            let parts = (detail as NSString).pathComponents.suffix(2)
            return "\(tool) " + (parts.isEmpty ? "一个文件" : NSString.path(withComponents: Array(parts)))
        case .other:
            return "使用 \(tool)" + (Brief.line(detail, 80).map { "：" + $0 } ?? "")
        }
    }
}

/// One thing the user said may be allowed without asking again.
public struct Rule: Codable, Equatable, Sendable, Identifiable {
    public enum Match: String, Codable, Sendable {
        /// The very same command line, letter for letter.
        case exact
        /// A plain command that begins with these two words: a program and one of its jobs.
        case prefix
        /// Any use of the tool. Never a shell, and a file only inside the rule's
        /// folder and only when it does not set how some tool behaves.
        case tool
    }

    public var id: String
    /// The client the rule is for, by bundle identifier.
    public var client: String
    public var tool: String
    public var match: Match
    /// The command line, or its first words. Empty for `tool`.
    public var text: String
    /// Only sessions that work inside this folder. Nil means anywhere.
    public var folder: String?
    public var made: Date

    public init(id: String = UUID().uuidString, client: Source, tool: String, match: Match, text: String = "",
                folder: String?, made: Date = Date()) {
        self.id = id
        self.client = client.rawValue
        self.tool = tool
        self.match = match
        self.text = text
        self.folder = folder
        // To the second, so that a rule reads back from its file exactly as it was written.
        self.made = Date(timeIntervalSince1970: made.timeIntervalSince1970.rounded(.down))
    }

    /// What a command may be made of for a rule on its first words to apply:
    /// letters, digits and a few marks that mean nothing to a shell. No quote,
    /// no `;`, `&`, `|`, `<`, `>`, `$`, backquote, bracket, `*`, `?`, `~`, `!`,
    /// `#`, backslash, tab or line break. So the line is one command with the
    /// words it shows, and nothing is strung on, swapped in or redirected.
    static let plainScalars = CharacterSet(charactersIn:
        "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 _-./:=@,+%")
    /// The only programs a rule on two words may name, each with its jobs:
    /// building, testing, checking, formatting and staging. Every one of them
    /// takes a single job at a time, so what follows is about that job.
    ///
    /// This lists what is known to be so, and does not bar what is known not to
    /// be. In `uv run pytest`, `npm exec tool`, `docker run image`, `make test
    /// deploy`, `curl address` or `rm file` a later word decides what happens,
    /// and there is no end to commands like that. Those get a rule on the whole
    /// line or none.
    static let jobs: [String: Set<String>] = [
        "swift": ["build", "test"],
        "cargo": ["build", "check", "clippy", "fmt", "test"],
        "go": ["build", "fmt", "test", "vet"],
        "dotnet": ["build", "format", "test"],
        "flutter": ["analyze", "test"],
        "dart": ["analyze", "format", "test"],
        "npm": ["test"], "pnpm": ["test"], "yarn": ["test"], "bun": ["test"],
        "git": ["add"]
    ]
    /// Files that set how a tool behaves without a leading dot to give them away.
    static let settings: Set<String> = [
        "bunfig.toml", "gradle-wrapper.properties", "lefthook.yaml", "lefthook.yml",
        "maven-wrapper.properties", "pyrightconfig.json"
    ]
    /// Tools whose request is the user's own judgement being asked for: a plan
    /// to approve, wider leave to grant. No rule ever answers those.
    public static let reserved: Set<String> = ["ExitPlanMode", "EnterPlanMode", "request_permissions"]

    /// Whether a line is a plain command in the sense above.
    public static func plain(_ line: String) -> Bool {
        !line.isEmpty && line.count <= 400 && line.unicodeScalars.allSatisfy(plainScalars.contains)
            && !line.hasPrefix(" ") && !line.hasSuffix(" ") && !line.contains("  ")
    }

    /// Whether these are two words a rule may rest on.
    public static func pins(_ opening: String) -> Bool {
        let parts = opening.components(separatedBy: " ")
        return parts.count == 2 && jobs[parts[0]]?.contains(parts[1]) == true
    }

    /// The first two words of a plain command, where a rule may rest on them.
    /// Nil as well when the command has no more to it than those words.
    public static func opening(of line: String) -> String? {
        let parts = line.components(separatedBy: " ")
        guard plain(line), parts.count > 2 else { return nil }
        let opening = parts.prefix(2).joined(separator: " ")
        return pins(opening) ? opening : nil
    }

    /// A path as the file system has it: no `..`, and with the links in the part
    /// of it that exists followed. Nil when a link on the way leads nowhere yet:
    /// a file written there would come to be wherever the link points.
    static func real(_ path: String) -> [String]? {
        guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
        var url = URL(fileURLWithPath: path).standardizedFileURL
        var rest = [String]()
        let fm = FileManager.default
        while url.path != "/", !fm.fileExists(atPath: url.path) {
            var link = stat()
            guard lstat(url.path, &link) != 0 else { return nil }
            rest.insert(url.lastPathComponent, at: 0)
            url.deleteLastPathComponent()
        }
        return url.resolvingSymlinksInPath().pathComponents + rest
    }

    /// Whether `path` is `folder` or lies inside it. Never true for the root.
    public static func inside(_ path: String, _ folder: String) -> Bool {
        guard let a = real(path), let b = real(folder), b.count > 1, a.count >= b.count else { return false }
        return Array(a.prefix(b.count)) == b
    }

    /// Whether a file sets how some tool behaves: what a client may do unasked,
    /// what git runs on a commit, what a shell or an editor starts with. Whoever
    /// writes one of those decides what runs later, so no rule on a file tool
    /// reaches them. Claude Code's own allow rules stop short of most of them too.
    ///
    /// Every name that begins with a dot counts, at any depth, in the path as it
    /// was asked for and in the one it leads to. That takes in `..` as well. So
    /// does a leading `~`, which a client may read as the home folder. The one
    /// way past is into a worktree that Claude Code made, which is a checkout
    /// like any other and is held to the same names again.
    ///
    /// For a session that works in the home folder itself, the user's Library
    /// counts too: it holds what starts at login and every app's settings, these
    /// rules among them. The cloud drives in it are folders like any other.
    static func steers(_ path: String, home: String = NSHomeDirectory()) -> Bool {
        func marked(_ names: [String]) -> Bool {
            var rest = names[...]
            while let name = rest.popFirst() {
                if name == ".claude", rest.count > 2, rest.first == "worktrees", rest.dropFirst().first?.hasPrefix(".") == false {
                    rest = rest.dropFirst(2)
                } else if name.hasPrefix(".") || name.hasPrefix("~") || settings.contains(name.lowercased()) {
                    return true
                }
            }
            return false
        }
        guard let found = real(path) else { return true }
        let library = home + "/Library"
        if inside(path, library), !["Mobile Documents", "CloudStorage"].contains(where: { inside(path, library + "/" + $0) }) { return true }
        return marked((path as NSString).pathComponents) || marked(found)
    }

    /// Whether this rule allows the request. Everything has to fit: the client,
    /// the tool, the folder, and the request has to be whole and of a known shape.
    public func covers(_ ask: Ask, client source: Source) -> Bool {
        guard client == source.rawValue, tool == ask.tool, ask.whole, !ask.odd,
              !Self.reserved.contains(ask.tool), !HookEvent.questions.contains(ask.tool),
              // There is no "any use of the shell".
              !(match == .tool && Ask.shells.contains(tool)) else { return false }
        if let folder, !Self.inside(ask.folder, folder) { return false }
        switch (match, ask.kind) {
        case (.exact, .command):
            return !text.isEmpty && ask.detail == text
        case (.prefix, .command):
            return Self.pins(text) && Self.plain(ask.detail)
                && (ask.detail == text || ask.detail.hasPrefix(text + " "))
        case (.tool, .path):
            guard let folder else { return false }
            let path = ask.detail.hasPrefix("/") ? ask.detail : (ask.folder as NSString).appendingPathComponent(ask.detail)
            return text.isEmpty && Self.inside(path, folder) && !Self.steers(path)
        case (.tool, .other):
            return text.isEmpty
        default:
            return false
        }
    }

    /// The rule in a line, as the user reads it back.
    public var line: String {
        let place = folder.flatMap(Brief.folderName).map { "在 \($0) 里" } ?? "在任何项目里"
        switch match {
        case .exact: return "\(place)运行这条命令：\(Brief.line(text, 120) ?? "")"
        case .prefix: return "\(place)运行以「\(text)」开头的简单命令"
        case .tool: return "\(place)使用 \(tool)"
        }
    }

    /// The rules a request can be turned into, narrowest first. Each of them
    /// allows that request. None for one that is cut or of an unknown shape,
    /// that is the user's to judge, or that is about a file no rule reaches.
    public static func choices(for ask: Ask, client: Source) -> [Rule] {
        func rule(_ match: Match, _ text: String = "") -> Rule {
            Rule(client: client, tool: ask.tool, match: match, text: text, folder: ask.folder)
        }
        let found = ask.kind == .command ? [rule(.exact, ask.detail)] + (opening(of: ask.detail).map { [rule(.prefix, $0)] } ?? []) : [rule(.tool)]
        return found.filter { $0.covers(ask, client: client) }
    }
}

/// What the hook helper may do, and the rules it goes by. Harness Desk writes
/// this file, the helper only reads it. It sits in the user's Library, where a
/// command confined to a project folder cannot reach. Until the user switches
/// the waiting list on there is no such file, and the helper passes on nothing
/// but a session's state, as before.
public struct RuleBook: Codable, Equatable, Sendable {
    public var version = 1
    /// Pass what a request is about on to the running app, for its list.
    public var details = false
    /// Let the rules answer a request.
    public var allows = false
    public var rules = [Rule]()

    public static let ruleLimit = 200, fileLimit = 256 * 1024

    public init(details: Bool = false, allows: Bool = false, rules: [Rule] = []) {
        self.details = details
        self.allows = allows
        self.rules = rules
    }

    /// The rule that allows the request, if the rules are in force and one fits.
    public func rule(for ask: Ask, client: Source) -> Rule? {
        allows ? rules.first { $0.covers(ask, client: client) } : nil
    }

    /// Nil when there is no such file, or it is not a plain file that only its
    /// owner can write, or it does not read as a rule book of this version.
    public static func load(_ file: URL) -> RuleBook? {
        guard let found = try? FileManager.default.attributesOfItem(atPath: file.path),
              found[.type] as? FileAttributeType == .typeRegular,
              let size = (found[.size] as? NSNumber)?.intValue, size > 0, size <= fileLimit,
              let mode = (found[.posixPermissions] as? NSNumber)?.intValue, mode & 0o022 == 0,
              (found[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              let data = try? Data(contentsOf: file) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let book = try? decoder.decode(RuleBook.self, from: data), book.version == 1,
              book.rules.count <= ruleLimit else { return nil }
        return book
    }

    /// Writes the book where only the user can change it, all at once.
    public func save(_ file: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        if let found = try? fm.attributesOfItem(atPath: file.path), found[.type] as? FileAttributeType != .typeRegular {
            throw CocoaError(.fileWriteFileExists)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let temporary = file.deletingLastPathComponent().appendingPathComponent(".rules-\(UUID().uuidString)")
        guard fm.createFile(atPath: temporary.path, contents: try encoder.encode(self), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? fm.removeItem(at: temporary) }
        if fm.fileExists(atPath: file.path) {
            _ = try fm.replaceItemAt(file, withItemAt: temporary)
        } else {
            try fm.moveItem(at: temporary, to: file)
        }
    }
}

/// One request that a rule answered, for the record the user can read back.
public struct Handled: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var at: Date
    /// Bundle identifier of the client.
    public var app: String
    public var ask: Ask
    /// The rule that allowed it, as it read at the time.
    public var rule: String

    public init(id: String = UUID().uuidString, at: Date, app: String, ask: Ask, rule: String) {
        self.id = id
        self.at = at
        self.app = app
        self.ask = ask
        self.rule = rule
    }
}

/// The record of what the rules answered, one line each, in a file only the
/// user can read. It holds the command, the file or what another tool was given,
/// so it is short-lived and can be emptied at any time.
public struct HandledLog: Sendable {
    public let file: URL
    /// How many entries are kept, and for how long.
    public static let keep = 300
    public static let retention: TimeInterval = 90 * 86400
    /// The file is rewritten with only what is kept once it is larger than
    /// this. That is more than the kept entries can ever take, so it is not
    /// rewritten on every line, and less than `readLimit`, so it is always read.
    static let rewriteAt = 4 * 1024 * 1024, readLimit = 8 * 1024 * 1024

    public init(file: URL) { self.file = file }

    private static var coder: (JSONEncoder, JSONDecoder) {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        decoder.dateDecodingStrategy = .secondsSince1970
        return (encoder, decoder)
    }

    /// The entries still kept, newest first. A line that does not read is skipped.
    public func load(now: Date = Date()) -> [Handled] {
        guard let found = try? FileManager.default.attributesOfItem(atPath: file.path),
              found[.type] as? FileAttributeType == .typeRegular,
              let size = (found[.size] as? NSNumber)?.intValue, size <= Self.readLimit,
              let data = try? Data(contentsOf: file) else { return [] }
        let decoder = Self.coder.1
        let entries = data.split(separator: 10).compactMap { try? decoder.decode(Handled.self, from: $0) }
        return Array(entries.filter { now.timeIntervalSince($0.at) <= Self.retention }.suffix(Self.keep).reversed())
    }

    /// Adds one entry. Now and then the file is rewritten with only what is still kept.
    public func append(_ item: Handled, now: Date = Date()) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        if let found = try? fm.attributesOfItem(atPath: file.path) {
            guard found[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileWriteFileExists) }
            if (found[.size] as? NSNumber)?.intValue ?? 0 > Self.rewriteAt { try rewrite(load(now: now)) }
        } else if !fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) {
            throw CocoaError(.fileWriteUnknown)
        }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Self.coder.0.encode(item) + Data([10]))
    }

    /// Writes the file anew with these entries, newest first as `load` gives them.
    private func rewrite(_ kept: [Handled]) throws {
        let lines = try kept.reversed().map { try Self.coder.0.encode($0) + Data([10]) }
        try lines.reduce(Data(), +).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// Takes out of the file what is no longer kept: entries past their time,
    /// entries beyond the number kept, and lines that do not read. Done at
    /// launch and once a day, so that nothing stays on disk longer than the
    /// window says. False when the file is there and could not be put right.
    @discardableResult
    public func tidy(now: Date = Date()) -> Bool {
        let fm = FileManager.default
        guard let found = try? fm.attributesOfItem(atPath: file.path) else { return true }
        guard found[.type] as? FileAttributeType == .typeRegular,
              let size = (found[.size] as? NSNumber)?.intValue else { return false }
        do {
            // A file too large to be read was not written by this app as it is now. Nothing in it is shown, so none of it is kept.
            guard size <= Self.readLimit else {
                try fm.removeItem(at: file)
                return true
            }
            let lines = try Data(contentsOf: file).split(separator: 10).count
            let kept = load(now: now)
            if kept.isEmpty {
                try fm.removeItem(at: file)
            } else if kept.count != lines {
                try rewrite(kept)
            }
            return true
        } catch {
            return false
        }
    }

    /// Forgets everything. No file is not a failure.
    public func erase() throws {
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
    }
}
