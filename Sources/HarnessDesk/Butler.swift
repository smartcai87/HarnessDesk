import AppKit
import HarnessCore

/// An app that is about to be quit for having gone unused.
struct Closing: Equatable {
    let id: String
    let name: String
    /// How long it had rested when the notice went up.
    let quiet: TimeInterval
    /// When it is asked to quit.
    let at: Date
}

/// The one thing the butler says in the list.
enum ButlerLine: Equatable {
    case closing(Closing)
    /// `more` counts what else it would have said.
    case advice(String, more: Int)
    /// Apps that have rested long and were not given leave to be quit. The
    /// identifier is there when it is exactly one.
    case resting(String, id: String?)
}

/// The butler watches what the listed apps already write on this Mac: how much
/// of a limit is used, and how long an app has gone unused. It reminds, and it
/// quits an app only where the user gave leave for that app, after a notice.
extension Desk {
    static let butlerKey = "butler", idleKey = "idleHours", retireKey = "retireWhenIdle", advisedKey = "advised"
    /// Hours of rest the user can choose from.
    static let idleChoices = [1, 2, 4, 8, 12, 24]
    /// Limits and memory are read this often, not with every look at the sessions.
    static let samples: TimeInterval = 20

    var idleHours: Int { Int(idleAfter / 3600) }

    func setButler(_ on: Bool) {
        preferences.set(on, forKey: Self.butlerKey)
        guard on != butler else { return }
        butler = on
        clock = IdleClock()
        sampled = .distantPast
        if on {
            poll()
            tend()
        } else {
            quotas = [:]
            quiet = [:]
            memory = [:]
            advice = []
            closing = nil
            retired = []
            retiring = [:]
        }
    }

    func setIdleHours(_ hours: Int) {
        guard Self.idleChoices.contains(hours) else { return }
        idleAfter = Double(hours) * 3600
        preferences.set(hours, forKey: Self.idleKey)
        // A longer wait takes back a notice that is already up.
        tend()
    }

    /// Only an app whose turns can be seen can be told from one that is at work.
    func canRetire(_ client: Client) -> Bool { showsWork(client) }

    func setRetires(_ client: Client, _ on: Bool) {
        guard on != retirees.contains(client.id), !on || canRetire(client) else { return }
        if on { retirees.insert(client.id) } else { retirees.remove(client.id) }
        preferences.set(retirees.sorted(), forKey: Self.retireKey)
        tend()
    }

    private func state(of client: Client) -> IdleClock.State {
        IdleClock.state(inFront: focusedID == client.id, opening: opening == client.id,
                        watched: client.source != nil, report: client.source.flatMap { reports[$0] })
    }

    /// One look at the open apps: how long each has rested, whether one is due
    /// to be quit, and what the limits call for.
    func tend() {
        guard butler else { return }
        let now = time()
        var states = [String: IdleClock.State]()
        for client in clients where running.contains(client.id) { states[client.id] = state(of: client) }
        clock.look(at: now, states)
        let minutes = states.keys.reduce(into: [String: Int]()) { $0[$1] = Int(clock.quiet($1) / 60) }
        if minutes != quiet { quiet = minutes }
        // An app that was asked to quit and is in use again, or simply still here
        // after two minutes, turned the request down. If it quits later, that is not the butler's doing.
        retiring = retiring.filter { states[$0.key] != .busy && now.timeIntervalSince($0.value) < 120 }
        func due(_ client: Client) -> Bool {
            retirees.contains(client.id) && canRetire(client) && states[client.id] == .resting
                && clock.quiet(client.id) >= idleAfter
        }
        if let pending = closing {
            // Used again, at work, unreadable, or no longer given leave: the notice comes down.
            if clients.first(where: { $0.id == pending.id }).map(due) != true {
                closing = nil
            } else if now >= pending.at {
                retire(pending)
            }
        }
        if closing == nil, let next = clients.first(where: due) {
            closing = Closing(id: next.id, name: next.label, quiet: clock.quiet(next.id), at: now.addingTimeInterval(closingLead))
        }
        advise(now)
    }

    /// The notice ran out with the app still resting. It is asked to quit the way
    /// its own Quit command asks, so it may still put up a question of its own.
    private func retire(_ pending: Closing) {
        closing = nil
        // Whatever happens next, it is not asked again before it has rested as long once more.
        clock.reset(pending.id)
        quiet[pending.id] = 0
        guard live, let client = clients.first(where: { $0.id == pending.id }), let app = client.running,
              NSWorkspace.shared.frontmostApplication?.bundleIdentifier != client.id else { return }
        guard app.terminate() else {
            bubble = Note("\(pending.name) 没有接受退出请求，先留着")
            return
        }
        retiring[client.id] = time()
        note(.retired, client.id)
        bubble = Note("\(pending.name) 闲置了 \(Wording.span(pending.quiet))，已请它退出")
    }

    /// "Not now" on the notice: the app gets a full wait before the next one.
    func keep(_ id: String) {
        guard closing?.id == id else { return }
        closing = nil
        clock.reset(id)
        quiet[id] = 0
    }

    /// Quitting by hand, from a row or the butler's window: the request the
    /// app's own Quit command makes, and nothing stronger.
    func quit(_ client: Client) {
        guard live, appIDs.contains(client.id), let app = client.running else { return }
        if closing?.id == client.id { closing = nil }
        if !app.terminate() { notice = "\(client.label) 没有接受退出请求。" }
    }

    func name(of id: String) -> String {
        clients.first { $0.id == id }?.label ?? id.split(separator: ".").last.map(String.init) ?? id
    }

    /// Works out what the limits call for, and says each new thing once beside the ball.
    private func advise(_ now: Date) {
        let found = clients.enumerated().flatMap { index, client -> [(Int, Advice)] in
            guard let source = client.source, let quota = quotas[source] else { return [] }
            return Advice.about(quota, app: client.id, now: now).map { (index, $0) }
        }.sorted { ($0.1.rank, $0.0) < ($1.1.rank, $1.0) }.map(\.1)
        if found != advice { advice = found }
        // Not while a note, the notice of an app about to quit or a proposal has the place.
        guard bubble == nil, closing == nil, offer == nil else { return }
        var said = preferences.stringArray(forKey: Self.advisedKey) ?? []
        // The open list shows the first of them under its task row, which counts as said.
        guard let fresh = expanded ? found.first.flatMap({ said.contains($0.key) ? nil : $0 })
                                   : found.first(where: { !said.contains($0.key) }) else { return }
        said.append(fresh.key)
        preferences.set(Array(said.suffix(40)), forKey: Self.advisedKey)
        if !expanded { bubble = Note(fresh.text(name(of: fresh.app), now: now)) }
    }

    // MARK: What the list and the window say

    /// For a row: "周 71%", and how pressing it is.
    func quotaBrief(_ client: Client, now: Date = Date()) -> (text: String, level: Quota.Window.Level)? {
        guard butler, let source = client.source, let quota = quotas[source], let text = quota.brief(now: now) else { return nil }
        return (text, quota.level(now: now))
    }

    /// For a tooltip: every window with its reset, and how old the figures are.
    func quotaDetails(_ client: Client, now: Date = Date()) -> String? {
        guard butler, let source = client.source, let quota = quotas[source] else { return nil }
        let lines = quota.current(now).map { $0.line(now: now) }
        guard !lines.isEmpty else { return nil }
        return lines.joined(separator: "；") + "（截至 \(Wording.moment(quota.asOf, now: now))）"
    }

    func memoryLine(_ client: Client) -> String? {
        guard butler, running.contains(client.id), let bytes = memory[client.id], bytes > 0 else { return nil }
        return "占用" + Wording.memory(bytes)
    }

    /// How long an open app has rested, in the words its row uses. Where turns
    /// cannot be seen, only what is known is claimed: it has not been in front.
    func restText(_ client: Client, minutes: Int) -> String {
        let span = Wording.span(Double(minutes) * 60)
        return showsWork(client) ? "已闲置 \(span)" : "\(span)没到前台"
    }

    /// For a row, once the app has rested as long as the user finds long.
    func restLine(_ client: Client) -> String? {
        guard butler, running.contains(client.id), let minutes = quiet[client.id],
              Double(minutes) * 60 >= idleAfter else { return nil }
        return restText(client, minutes: minutes)
    }

    /// For the butler's window: what each app is doing right now.
    func stateLine(_ client: Client) -> String {
        guard running.contains(client.id) else { return retired.contains(client.id) ? "闲置后已退出" : "未打开" }
        var text: String
        switch state(of: client) {
        case .unknown: text = "状态暂不可用"
        case .busy:
            let activity = client.source.flatMap { reports[$0]?.activity }
            text = focusedID == client.id ? "在前台" : opening == client.id ? "正在打开" : activity?.label ?? "在使用"
        case .resting:
            let minutes = quiet[client.id] ?? 0
            text = minutes > 0 ? restText(client, minutes: minutes) : (showsWork(client) ? "空闲" : "不在前台")
        }
        if let memory = memoryLine(client) { text += " · " + memory }
        return text
    }

    /// The notice in one line, for the list and for a screen reader.
    func closingText(_ closing: Closing) -> String {
        "\(closing.name) 已闲置 \(Wording.span(closing.quiet))，\(Wording.time(closing.at)) 退出"
    }

    /// The most pressing thing the butler has to say, for the line under the task row.
    func butlerLine(now: Date = Date()) -> ButlerLine? {
        guard butler else { return nil }
        if let closing { return .closing(closing) }
        // Apps that will be quit on their own get their notice when the time comes.
        let resting = clients.filter { showsWork($0) && !retirees.contains($0.id) && restLine($0) != nil }
        if let first = advice.first {
            return .advice(first.text(name(of: first.app), now: now), more: advice.count - 1 + (resting.isEmpty ? 0 : 1))
        }
        if resting.count == 1, let only = resting.first, let rest = restLine(only) {
            return .resting([only.label + " " + rest, memoryLine(only)].compactMap { $0 }.joined(separator: "，"), id: only.id)
        }
        return resting.isEmpty ? nil : .resting("\(resting.count) 个应用已闲置超过 \(idleHours) 小时", id: nil)
    }

    // MARK: The last seven days

    /// Reads the usage history again. The sums arrive in `week` a moment later.
    func loadWeek(now: Date = Date()) {
        recorder.report(from: now.addingTimeInterval(-7 * 86400), to: now) { [weak self] report in self?.week = report }
    }

    func finding(_ finding: UsageReport.Finding) -> String {
        switch finding {
        case .most(let app, let front):
            return "用得最多的是 \(name(of: app))，在前台 \(Wording.span(front))"
        case .waited(let app, let count, let average):
            return "\(name(of: app)) 有 \(count) 次停下来等你，平均等了 \(Wording.span(average))"
        case .unseen(let app, let count, let average):
            return "\(name(of: app)) 的结果平均放了 \(Wording.span(average)) 才看（\(count) 次）"
        case .parked(let app, let open, let front):
            return "\(name(of: app)) 开了 \(Wording.span(open))，只有 \(Wording.span(front))在前台"
        }
    }

    /// One app's week in a line. Only what happened is mentioned.
    func weekLine(_ app: UsageReport.App) -> String {
        var parts = [String]()
        if app.turns + app.stopped > 0 {
            var text = "\(app.turns) 个回合"
            if app.stopped > 0 { text += "，另有 \(app.stopped) 个中途停下" }
            if app.working >= 60 { text += "，共处理 \(Wording.span(app.working))" }
            parts.append(text)
        }
        if app.asks > 0 {
            parts.append("停下来问你 \(app.asks) 次" + (app.averageWait.map { "，平均等 \(Wording.span($0))" } ?? ""))
        }
        if let late = app.averageUnseen {
            parts.append(late < 60 ? "结果基本当场就看" : "结果平均 \(Wording.span(late))后才看")
        }
        if app.dispatches > 0 { parts.append("派活 \(app.dispatches) 次") }
        if app.picks > 0 { parts.append("大脑提议 \(app.picks) 次") }
        if !app.moved.isEmpty {
            let most = app.moved.sorted { ($0.value, $1.key) > ($1.value, $0.key) }
            parts.append("被你改交给 " + most.map { "\(name(of: $0.key)) \($0.value) 次" }.joined(separator: "、"))
        }
        if app.allowed > 0 { parts.append("按规则放行 \(app.allowed) 次") }
        if app.settled > 0 { parts.append("自动收起 \(app.settled) 个结果") }
        if app.switches > 0 { parts.append("从 Desk 切过去 \(app.switches) 次") }
        if app.retired > 0 { parts.append("闲置后退出 \(app.retired) 次") }
        return parts.joined(separator: " · ")
    }

    /// The apps of a week, the one most in front first, each with its name.
    func weekRows(_ report: UsageReport) -> [(id: String, name: String, app: UsageReport.App)] {
        report.apps.sorted { ($0.value.front, $1.key) > ($1.value.front, $0.key) }
            .map { ($0.key, name(of: $0.key), $0.value) }
    }
}
