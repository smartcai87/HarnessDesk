import AppKit
import HarnessCore

/// A result that was filed without the user.
struct Tidied: Identifiable, Equatable {
    let id = UUID()
    let item: Pending
    let at: Date
}

/// The waiting list: every session that has something for the user, in one
/// place, with what its client wrote about it. What needs the user is pointed
/// out, what its client calls finished can be filed unasked, and a request for
/// leave can be answered by a rule the user wrote. Nothing here judges a result
/// or a request by itself: a result is light only when its client says so, and
/// a request passes only when a rule the user wrote covers it.
extension Desk {
    static let inboxKey = "inbox", tidiesKey = "inboxTidies", brainReadsKey = "brainReadsInbox"
    /// How many filed results are remembered until Harness Desk quits.
    static let tidiedKept = 30

    /// Whether a listed client's hooks can answer a request at all.
    var canAllow: Bool { clients.contains { $0.source?.adapter.hooks?.permit != nil } }

    private var bookFile: URL? { rulesFolder.map(HookBridge.rules(in:)) }
    private var record: HandledLog? { rulesFolder.map { HandledLog(file: HookBridge.record(in: $0)) } }

    /// Reads the rule book and its record once, as Harness Desk starts.
    func openBook() {
        if let bookFile, let found = RuleBook.load(bookFile) { book = found }
        tidyRecord()
        syncBook()
        applyReading()
    }

    /// Drops from the record what is past its time, on disk too, and reads the rest.
    func tidyRecord() {
        guard let record else { return }
        let now = time()
        record.tidy(now: now)
        let kept = record.load(now: now)
        if kept != handled { handled = kept }
    }

    /// Writes down what the hook helper may do. With the list off the rules are
    /// out of force, whatever the file said, and with nothing to keep there is
    /// no file at all. False when the file could not be written. The helper may
    /// then still read an older book, which is why it also has to hear from
    /// this app before it lets anything through.
    @discardableResult
    func syncBook() -> Bool {
        var next = book
        next.details = inbox
        if !inbox || !canAllow { next.allows = false }
        if next != book { book = next }
        guard let bookFile else { return true }
        let fm = FileManager.default
        if !next.details, !next.allows, next.rules.isEmpty {
            if (try? fm.attributesOfItem(atPath: bookFile.path))?[.type] as? FileAttributeType == .typeRegular {
                try? fm.removeItem(at: bookFile)
            }
            return true
        }
        if RuleBook.load(bookFile) == next { return true }
        do {
            try next.save(bookFile)
            return true
        } catch {
            notice = "规则没能写入磁盘。新加的规则和刚打开的自动允许不会生效，删掉的规则和关掉的自动允许会在重新打开 Harness Desk 后恢复。"
            return false
        }
    }

    func setInbox(_ on: Bool) {
        preferences.set(on, forKey: Self.inboxKey)
        guard on != inbox else { return }
        inbox = on
        if !on {
            pending = []
            tidied = []
            glimpsed = [:]
        }
        reminded = nil
        syncBook()
        applyReading()
    }

    func setTidies(_ on: Bool) {
        preferences.set(on, forKey: Self.tidiesKey)
        guard on != tidies else { return }
        tidies = on
        applyReading()
    }

    func setBrainReads(_ on: Bool) {
        brainReads = on
        preferences.set(on, forKey: Self.brainReadsKey)
    }

    /// Puts the rules in force, or takes them out of it. They stay as written either way.
    func setAllows(_ on: Bool) {
        guard inbox, on != book.allows, !on || canAllow else { return }
        book.allows = on
        syncBook()
    }

    /// Says what switching the rules on means, and switches them on only on a
    /// click. Call it from the run loop, as a menu action is: a dialog run from a
    /// block on the main queue would hold up everything else that queue delivers.
    func askToAllow() {
        guard inbox, !book.allows, canAllow else { return }
        let alert = NSAlert()
        NSApp.activate(ignoringOtherApps: true)
        alert.messageText = "开启自动允许？"
        alert.informativeText = """
        开启后，符合你写下的规则的授权请求会被直接允许，应用不再弹窗问你。现在有 \(book.rules.count) 条规则。

        • 只对开了「增强提醒」的应用有效，目前是 Claude Code 和 Codex
        • 规则由你从一条正在等你的请求生成，限定在它所在的项目文件夹里。同一客户端在那里的终端会话也算在内
        • 放行的命令会直接运行，包括 Agent 刚改过的项目代码。Codex 多半是想让命令在沙箱外运行时才来问，放行就是同意这一点
        • 不符合任何规则的请求照常弹窗。按 Claude Code 的文档，它自己的拒绝规则仍然优先
        • 每放行一次都记在这台 Mac 上：命令、文件，或其他工具拿到的网址、搜索词或提示词，还有所在文件夹、依据的规则和时间
        • Harness Desk 没开着，或者这个开关关着时，什么都不放行

        以某两个词开头的规则管不了那个程序拿到其余参数后做什么。拿不准的命令，只用「整条命令一字不差」的规则。

        这个功能按两家的钩子说明文档实现，还没有在真实的 Claude Code 和 Codex 上验证过。
        """
        // Return cancels. Switching it on takes a click.
        alert.addButton(withTitle: "开启").keyEquivalent = ""
        alert.addButton(withTitle: "取消").keyEquivalent = "\r"
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        setAllows(true)
    }

    /// The rules a waiting request can be turned into, where its client's hooks
    /// can answer one. The request itself still has to be answered in its app.
    func rules(for item: Pending) -> [Rule] {
        guard inbox, item.kind == .approval, let ask = item.ask, item.source.adapter.hooks?.permit != nil else { return [] }
        return Rule.choices(for: ask, client: item.source).filter { choice in
            !book.rules.contains { $0.client == choice.client && $0.tool == choice.tool && $0.match == choice.match
                && $0.text == choice.text && $0.folder == choice.folder }
        }
    }

    /// Why a waiting request can become no rule, where its client would take an
    /// answer from one. Nil when it can, and for what is the user's own to judge.
    func unruled(_ item: Pending) -> String? {
        guard let ask = item.ask, item.source.adapter.hooks?.permit != nil else { return nil }
        if ask.odd || !ask.whole { return "这个请求太长，或者带着 Harness Desk 不认识的参数，不能设成自动允许。" }
        guard ask.kind == .path, Rule.choices(for: ask, client: item.source).isEmpty else { return nil }
        return "项目文件夹之外的文件，和 .git、.claude 这类决定工具怎么运行的文件，不能设成自动允许。"
    }

    func add(_ rule: Rule) {
        guard inbox, book.rules.count < RuleBook.ruleLimit else {
            notice = "规则已经有 \(RuleBook.ruleLimit) 条了，先删掉一些再加。"
            return
        }
        book.rules.append(rule)
        syncBook()
    }

    func removeRule(_ id: String) {
        book.rules.removeAll { $0.id == id }
        syncBook()
    }

    /// A hook says what a request is about. When the helper names a rule, it is
    /// waiting to hear that the rule is in force here too, and that the request
    /// is written down: only then does it tell the client to go ahead. Anything
    /// else is kept for the list, and the client asks the user as always.
    func hear(_ message: HookAsk) -> Bool {
        guard inbox, let client = clients.first(where: { $0.source == message.source }) else { return false }
        // Judged by the real clock: the helper that asked gives up after a moment.
        if let id = message.rule, message.fresh(), book.allows, client.source?.adapter.hooks?.permit != nil,
           let rule = book.rules.first(where: { $0.id == id }), rule.covers(message.ask, client: message.source),
           write(Handled(at: time(), app: client.id, ask: message.ask, rule: rule.line)) {
            return true
        }
        keep(message.ask, source: message.source, session: message.session)
        return false
    }

    /// False when the record could not be written. Nothing passes unrecorded.
    private func write(_ entry: Handled) -> Bool {
        if let record {
            do { try record.append(entry, now: entry.at) } catch { return false }
        }
        handled.insert(entry, at: 0)
        if handled.count > HandledLog.keep { handled.removeLast(handled.count - HandledLog.keep) }
        note(.allowed, entry.app)
        return true
    }

    /// False when the file could not be removed.
    @discardableResult
    func eraseHandled() -> Bool {
        do { try record?.erase() } catch { return false }
        handled = []
        return true
    }

    /// The sessions the reader found waiting. A request that only a window's
    /// buttons gave away has no session to name, and joins them as it is.
    func take(_ found: [Pending]) {
        guard inbox else {
            if !pending.isEmpty { pending = [] }
            return
        }
        var items = found.filter { item in clients.contains { $0.source == item.source } }
        let now = time()
        var seen = Set<String>()
        for (source, report) in reports {
            for (kind, count) in [(Pending.Kind.approval, report.approvals), (.question, report.waiting)] {
                guard count > items.filter({ $0.source == source && $0.kind == kind }).count else { continue }
                let key = "\(source.rawValue)|\(kind.rawValue)"
                seen.insert(key)
                let since = glimpsed[key] ?? now
                glimpsed[key] = since
                items.append(Pending(source, session: "", kind, since: since))
            }
        }
        glimpsed = glimpsed.filter { seen.contains($0.key) }
        let sorted = Inbox.sorted(items)
        if sorted != pending { pending = sorted }
        remind()
    }

    /// Results the reader took off the count because their client called them finished.
    func file(_ settled: [Pending]) {
        guard inbox, !settled.isEmpty else { return }
        let now = time()
        for item in settled {
            tidied.insert(Tidied(item: item, at: now), at: 0)
            note(.settled, item.source.rawValue, session: item.session)
        }
        if tidied.count > Self.tidiedKept { tidied.removeLast(tidied.count - Self.tidiedKept) }
    }

    /// Says each new thing that needs the user once beside the ball. What was
    /// already waiting when the list came on gets no note, and neither does
    /// what the open list is showing.
    private func remind() {
        let waiting = pending.filter { $0.weight == .needsYou }
        guard var said = reminded else {
            reminded = Dictionary(waiting.map { ($0.id, $0.ask) }, uniquingKeysWith: { first, _ in first })
            return
        }
        // The app in front is left out of the list, so what it asked for may still
        // stand. It is no news when the user comes back from there: a client does
        // not tell that leave was given before the command has run.
        let now = Set(waiting.map(\.id)), front = focusedID.map { $0 + "|" }
        said = said.filter { item in now.contains(item.key) || front.map(item.key.hasPrefix) == true }
        defer { reminded = said }
        if expanded {
            for item in waiting { said.updateValue(item.ask, forKey: item.id) }
            return
        }
        guard bubble == nil, closing == nil, offer == nil, let fresh = waiting.first(where: { item in
            guard let told = said[item.id] else { return true }
            // The same session may ask for something else before it was seen to go on.
            return told != nil && item.ask != nil && told != item.ask
        }) else { return }
        said.updateValue(fresh.ask, forKey: fresh.id)
        bubble = Note(reminder(fresh), about: fresh)
    }

    /// What the note says of an item. A long name is shortened, so that what the
    /// session needs still has room on the note's three lines.
    func reminder(_ item: Pending) -> String {
        Brain.cut(title(of: item, limit: 24) + " " + item.line, 110)
    }

    func client(of item: Pending) -> Client? { clients.first { $0.source == item.source } }

    /// The app and, where it was read, the session: "Claude Code · 修登录".
    func title(of item: Pending, limit: Int = .max) -> String {
        let name = client(of: item)?.label ?? item.source.label
        return item.brief?.title.map { name + " · " + Brain.cut($0, limit) } ?? name
    }

    /// Brings the item's app forward, on the item's own session where the client
    /// has a link for one. Elsewhere the user picks the session there.
    func open(_ item: Pending) {
        guard let client = client(of: item) else { return }
        let link = sessionLink(item)
        bring(client, link: link, session: link == nil ? nil : item.session)
    }

    /// What a click on the item does.
    func hint(_ item: Pending) -> String {
        let name = client(of: item)?.label ?? item.source.label
        return sessionLink(item) == nil ? "切到 \(name)，要打开哪个会话由你在那里选" : "在 \(name) 里打开这个会话"
    }

    /// Marks one result as read by hand.
    func settle(_ item: Pending) {
        guard item.kind == .result, !item.session.isEmpty else { return }
        pending.removeAll { $0.id == item.id }
        note(.read, item.source.rawValue, session: item.session)
        settleResults(item.source, [item.session])
    }

    /// What the brain is given when it asks for the list and the user allowed that.
    func pendingDigest() -> String {
        Inbox.digest(pending.map { (client(of: $0)?.label ?? $0.source.label, $0) }, now: time())
    }
}
