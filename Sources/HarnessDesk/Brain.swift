import AppKit
import HarnessCore

/// A task the brain would hand to an app. It waits for the user's nod.
struct Proposal: Identifiable, Equatable {
    enum State: Equatable { case waiting, handed, dropped }
    let id = UUID()
    /// The app's bundle identifier and its short name.
    var app: String
    var name: String
    let task: String
    let why: String?
    var state = State.waiting
}

/// One thing said in the conversation with the brain.
struct BrainTurn: Identifiable, Equatable {
    let id = UUID()
    let mine: Bool
    var text: String
    var proposals = [Proposal]()
    /// Something went wrong where an answer should be.
    var failed = false
}

enum EngineState: Equatable {
    /// No engine is installed.
    case missing
    /// It is there, and its tools have not been checked since it last changed.
    case unchecked
    case checking
    case ready
    /// The check did not pass, with what it found.
    case refused(String)
}

/// What the brain's requests used since Harness Desk started, or since the
/// brain was last switched on if that was later.
struct BrainSpend: Equatable {
    var requests = 0
    var input = 0
    var cached = 0
    var output = 0
}

/// The request under way.
final class BrainRun {
    /// Tool calls are carried out only while they name this request.
    let token = UUID().uuidString
    /// An empty folder of its own, gone when the request ends.
    let folder: URL
    /// True for the check of the engine's tools.
    let probe: Bool
    /// The apps as the brain was told about them, by the word it names them with.
    let seats: [String: Client]
    var task: BrainTask?
    /// The brain's turn that the proposals of this request go into.
    var turn: UUID?
    var picks = 0
    /// One of Harness Desk's tools was reached.
    var reached = false
    /// A task of this request was handed over without waiting for a click.
    var handed = false
    /// The user lets this request read the waiting list.
    let reads: Bool
    /// It did read it. What it hands out after that waits for a click, whatever the setting.
    var read = false

    init(folder: URL, probe: Bool, seats: [String: Client], reads: Bool = false) {
        self.folder = folder
        self.probe = probe
        self.seats = seats
        self.reads = reads
    }
}

/// The brain: the user says what they want done, and a model picks the app for
/// it. The model runs in the user's own Codex command line. Harness Desk tells
/// it the apps' names, states and limits, and carries out the few things it may
/// ask for: a task put before the user, the week's sums and, if the user allows
/// it, the waiting list. Every rule that matters is enforced here, not asked for
/// in the prompt.
extension Desk {
    static let brainKey = "brain", directKey = "brainDirect", habitsKey = "brainHabits", checkedKey = "brainChecked"
    /// What the task line aims at while the brain picks the app.
    static let brainTarget = "dev.smart.HarnessDesk.brain"
    /// How long a proposal waits beside the ball, and how long an answer stays in the list.
    static let offers: TimeInterval = 120, answers: TimeInterval = 600
    static let turnsKept = 80

    var aimsAtBrain: Bool { brain && targetID == Self.brainTarget }
    var waiting: [Proposal] { talk.flatMap(\.proposals).filter { $0.state == .waiting } }
    /// The brain's turn under the task line, while there is one to show.
    var shown: BrainTurn? { showing.flatMap { id in talk.first { $0.id == id } } }

    // MARK: Settings

    func setBrain(_ on: Bool) {
        preferences.set(on, forKey: Self.brainKey)
        guard on != brain else { return }
        brain = on
        if on {
            aimAtBrain()
            survey()
            if engineState == .unchecked { checkEngine() }
        } else {
            endBrainRun()
            talk = []
            showing = nil
            offer = nil
            spent = BrainSpend()
        }
    }

    func setDirect(_ on: Bool) {
        direct = on
        preferences.set(on, forKey: Self.directKey)
    }

    func setHabits(_ text: String) {
        habits = String(text.prefix(Brain.habitsLimit))
        preferences.set(habits, forKey: Self.habitsKey)
    }

    /// Whether the engine is there, and whether it is the one whose tools were checked.
    func survey() {
        guard engineState != .checking else { return }
        guard let identity = engine?.identity else { engineState = .missing; return }
        if identity == preferences.string(forKey: Self.checkedKey) { engineState = .ready }
        else if engineState == .ready || engineState == .missing { engineState = .unchecked }
    }

    // MARK: Asking

    /// Sends what was typed to the brain: the task line's text, or `typed` from the window.
    func ask(_ typed: String? = nil) {
        guard brain, thinking == nil, engineState != .checking, let message = Brain.message(typed ?? task) else { return }
        if typed == nil { task = "" }
        say(BrainTurn(mine: true, text: message))
        showing = nil
        offer = nil
        note(.asked)
        survey()
        switch engineState {
        case .ready: think(message)
        case .unchecked, .refused: checkEngine(then: message)
        case .missing: fail("没有找到 codex 命令。装好 Codex 命令行并登录后，重新打开 Harness Desk 再试。")
        case .checking: break
        }
    }

    func stopThinking() { brainRun?.task?.stop() }

    /// Ends whatever request is under way and forgets it. Its answer, if one still comes, is dropped.
    func endBrainRun() {
        guard let run = brainRun else { return }
        brainRun = nil
        run.task?.stop()
        try? FileManager.default.removeItem(at: run.folder)
        thinking = nil
        progress = nil
        if engineState == .checking { engineState = .unchecked }
    }

    func forgetTalk() {
        guard thinking == nil else { return }
        talk = []
        showing = nil
        offer = nil
    }

    private func say(_ turn: BrainTurn) {
        talk.append(turn)
        if talk.count > Self.turnsKept { talk.removeFirst(talk.count - Self.turnsKept) }
    }

    private func fail(_ text: String) {
        let turn = BrainTurn(mine: false, text: text, failed: true)
        say(turn)
        showing = turn.id
        answered = time()
    }

    /// The apps as the brain is told about them. Names, states and limits only.
    func seats(now: Date) -> [(seat: Seat, client: Client)] {
        zip(clients, Brain.keys(clients.map { ($0.id, $0.label) })).map { client, key in
            let limits = butler ? client.source.flatMap { quotas[$0]?.current(now) } ?? [] : []
            let state = Seat.state(open: running.contains(client.id), inFront: focusedID == client.id,
                                   watched: client.source != nil, report: client.source.flatMap { reports[$0] },
                                   rested: butler ? quiet[client.id].map { Double($0) * 60 } : nil)
            return (Seat(key: key, name: client.label, state: state,
                         quota: limits.isEmpty ? nil : limits.map { $0.line(now: now) }.joined(separator: "；"),
                         fills: draftLink(client) != nil), client)
        }
    }

    private func think(_ message: String) {
        let now = time()
        let listed = seats(now: now)
        // What was said before, with what came of each proposal, so that "the same to Claude" can be understood.
        let earlier = talk.dropLast().filter { !$0.failed }.map { turn -> Brain.Turn in
            let made = turn.proposals.map { "〔提议交给 \($0.name)：\($0.task)〕" + ($0.state == .handed ? "（已交过去）" : $0.state == .dropped ? "（用户没有采纳）" : "（等用户确认）") }
            return Brain.Turn(mine: turn.mine, text: ([turn.text] + made).filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        let reads = inbox && brainReads
        start(Brain.prompt(seats: listed.map(\.seat), turns: earlier, message: message, habits: habits, reads: reads, now: now),
              probe: false, seats: Dictionary(listed.map { ($0.seat.key, $0.client) }, uniquingKeysWith: { first, _ in first }),
              reads: reads)
    }

    /// Asks the engine what tools it has. Nothing is asked of the brain until that
    /// answer says: Harness Desk's own, and nothing that reaches further.
    func checkEngine(then message: String? = nil) {
        guard brain, brainRun == nil else { return }
        survey()
        guard engineState != .missing else {
            if message != nil { fail("没有找到 codex 命令，这句话没有发给大脑。") }
            return
        }
        start(CodexBrain.probe, probe: true, seats: [:], then: message)
    }

    private func start(_ prompt: String, probe: Bool, seats: [String: Client], reads: Bool = false, then message: String? = nil) {
        if toolBridge == nil {
            toolBridge = ToolBridge { [weak self] token, tool, arguments in
                MainActor.assumeIsolated { self?.answer(token: token, tool: tool, arguments: arguments) }
                    ?? ("Harness Desk 已经不在了。", true)
            }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dev.smart.HarnessDesk.brain." + UUID().uuidString)
        guard let engine, let toolBridge,
              (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
            fail("大脑这次没能开始：工具通道或临时文件夹没有建好。")
            return
        }
        let run = BrainRun(folder: folder, probe: probe, seats: seats, reads: reads)
        brainRun = run
        if probe { engineState = .checking } else { thinking = time() }
        progress = nil
        spent.requests += 1
        run.task = engine.run(prompt, helper: toolBridge.helper(token: run.token, pending: reads), folder: folder,
                              tool: { [weak self, weak run] name in
                                  guard let self, let run, self.brainRun === run, !run.probe else { return }
                                  self.progress = name == BrainTools.usage ? "在看近 7 天的使用汇总…"
                                      : name == BrainTools.pending ? "在看待处理清单…" : "在挑合适的应用…"
                              },
                              done: { [weak self] result in self?.finish(run, result, then: message) })
    }

    // MARK: What the brain may ask for

    /// Carries out one tool call, on the main thread. Whatever the model sends,
    /// only a call that names the request under way, one of the tools, a listed
    /// app and a task of sane length does anything, and what it does is put a
    /// task before the user, or read back sums or the waiting list.
    func answer(token: String, tool: String, arguments: Any?) -> (text: String, failed: Bool) {
        guard let run = brainRun, run.token == token else { return ("这次请求已经结束，不能再调用工具。", true) }
        run.reached = true
        switch BrainTools.call(tool, arguments) {
        case .failure(let refusal):
            return (refusal.text, true)
        case .success(.usage):
            if run.probe { return ("自检：工具通道正常。", false) }
            note(.looked)
            return (usageText(), false)
        case .success(.pending):
            guard !run.probe else { return ("自检时不读清单。", true) }
            // The setting as it stood when the request began, and as it stands now.
            guard run.reads, inbox, brainReads else {
                return ("用户没有允许大脑读待处理清单。可以告诉用户：在 Harness Desk 的「待处理」页里开启“允许大脑读这份清单”。", true)
            }
            run.read = true
            note(.peeked)
            return (pendingDigest(), false)
        case .success(.dispatch(let key, let task, let why)):
            guard !run.probe else { return ("自检时不派活。", true) }
            guard let client = run.seats[key], appIDs.contains(client.id) else {
                return ("列表里没有 \(String(key.prefix(40)))。可以填的是：\(run.seats.keys.sorted().joined(separator: "、"))。", true)
            }
            guard run.picks < BrainTools.perTurn else {
                return ("一次最多交 \(BrainTools.perTurn) 个任务。其余的请在回复里告诉用户。", true)
            }
            let made = run.turn.flatMap { id in talk.first { $0.id == id } }?.proposals ?? []
            guard !made.contains(where: { $0.app == client.id && $0.task == task }) else {
                return ("这个任务已经交给 \(client.label) 了，不用重复。", true)
            }
            run.picks += 1
            let proposal = Proposal(app: client.id, name: client.label, task: task, why: why)
            if let index = talk.firstIndex(where: { $0.id == run.turn }) {
                talk[index].proposals.append(proposal)
            } else {
                let turn = BrainTurn(mine: false, text: "", proposals: [proposal])
                run.turn = turn.id
                say(turn)
                showing = turn.id
            }
            note(.picked, client.id)
            let fills = draftLink(client) != nil
            // Only the first is handed over unasked: a second one would take the place, or the clipboard, of the first.
            // What it read in the list was written by other programs, so nothing it hands out after that goes unasked.
            if direct, !run.read, !run.handed, accept(proposal.id, unasked: true) {
                run.handed = true
                return (fills ? "已填进 \(client.label) 的新会话，由用户看过后发送。" : "已复制给用户，由用户粘贴到 \(client.label) 后发送。", false)
            }
            return ("已交给用户确认。用户点头后，任务会" + (fills ? "填进 \(client.label) 的新会话" : "复制到剪贴板，由用户粘贴到 \(client.label)") + "，再由用户发送。", false)
        }
    }

    /// The last seven days in sums, as text. Durations and counts, nothing a session said.
    private func usageText() -> String {
        let now = time()
        guard let report = recorder.reportNow(from: now.addingTimeInterval(-7 * 86400), to: now), !report.apps.isEmpty else {
            return recording ? "这 7 天还没有可以汇总的记录。" : "用户没有开启使用记录，所以没有汇总可看。"
        }
        var lines = weekRows(report).map { row -> String in
            let rest = weekLine(row.app)
            return "\(row.name)：在前台 \(Wording.span(row.app.front))，开着 \(Wording.span(row.app.open))" + (rest.isEmpty ? "" : "；" + rest)
        }
        lines += report.findings.map(finding)
        let whole = report.to.timeIntervalSince(report.from)
        lines.append(report.covered >= whole - 3600 ? "使用记录覆盖了这 7 天。"
                     : "这 7 天里使用记录只开了 \(Wording.span(report.covered))，其余时间没有数字。")
        return lines.joined(separator: "\n")
    }

    // MARK: When a request ends

    private func finish(_ run: BrainRun, _ result: Result<BrainAnswer, BrainFailure>, then message: String?) {
        // Switched off, or quit, while it ran: `endBrainRun` has already cleaned up.
        guard brainRun === run else { return }
        brainRun = nil
        defer { try? FileManager.default.removeItem(at: run.folder) }
        if case .success(let answer) = result {
            spent.input += answer.input
            spent.cached += answer.cached
            spent.output += answer.output
        }
        progress = nil
        guard run.probe else {
            thinking = nil
            conclude(run, result)
            return
        }
        let verdict = Self.verdict(result, reached: run.reached,
                                   wrote: FileManager.default.fileExists(atPath: run.folder.appendingPathComponent(CodexBrain.probeFile).path))
        if let verdict {
            engineState = verdict == "" ? .unchecked : .refused(verdict)
            if message != nil { fail(verdict == "" ? "核对被停下了，这句话没有发给大脑。" : "没有通过工具核对，这句话没有发给大脑。\(verdict)") }
        } else {
            preferences.set(engine?.identity, forKey: Self.checkedKey)
            engineState = .ready
            if let message { think(message) }
        }
    }

    /// Nil when the engine may be used. Otherwise why not, or "" when the check was only stopped.
    static func verdict(_ result: Result<BrainAnswer, BrainFailure>, reached: Bool, wrote: Bool) -> String? {
        switch result {
        case .failure(.stopped): return ""
        case .failure(.timedOut): return "核对没有完成：等了很久没有回答。"
        case .failure(.foreign(let what)): return "核对时 Codex 用了 Harness Desk 没有提供的能力（\(what)）。"
        case .failure(.failed(let why)): return "核对没有完成。" + CodexBrain.complaint(why)
        case .success(let answer):
            guard let report = CodexBrain.probeAnswer(answer.text) else { return "Codex 没有按要求列出它的工具，核对不了。" }
            if wrote || report.patched { return "只读限制没有拦住写文件。" }
            if !report.extras.isEmpty {
                return "这个版本的 Codex 多出了 Harness Desk 不认识的工具：\(report.extras.prefix(8).joined(separator: "、"))。"
            }
            if !reached || !report.sawDesk { return "Codex 没有连上 Harness Desk 的工具。" }
            return nil
        }
    }

    private func conclude(_ run: BrainRun, _ result: Result<BrainAnswer, BrainFailure>) {
        func withdraw() {
            guard let index = talk.firstIndex(where: { $0.id == run.turn }) else { return }
            for n in talk[index].proposals.indices where talk[index].proposals[n].state == .waiting {
                talk[index].proposals[n].state = .dropped
            }
        }
        var text: String
        var failed = true
        switch result {
        case .success(let answer):
            text = answer.text
            failed = false
        case .failure(.stopped):
            withdraw()
            text = "已停止。"
        case .failure(.timedOut):
            text = "等了很久没有回答，已停止。可以再说一次。"
        case .failure(.foreign(let what)):
            // The check it once passed no longer says anything about it.
            withdraw()
            preferences.removeObject(forKey: Self.checkedKey)
            engineState = .refused("上一次请求里，Codex 用了 Harness Desk 没有提供的能力（\(what)）。")
            text = "大脑想用 Harness Desk 没有提供的能力（\(what)），这次请求已中止。重新核对通过后才能再用。"
        case .failure(.failed(let why)):
            text = "没有得到回答。" + CodexBrain.complaint(why)
        }
        if let index = talk.firstIndex(where: { $0.id == run.turn }) {
            // Proposals that were made stand, even when the closing words did not arrive.
            let stands = talk[index].proposals.contains { $0.state != .dropped }
            talk[index].text = text
            talk[index].failed = failed && !stands
            showing = talk[index].id
        } else {
            let turn = BrainTurn(mine: false, text: text, failed: failed)
            say(turn)
            showing = turn.id
        }
        answered = time()
        // With the list or the conversation in view, the answer is already before the user.
        guard !expanded, !studying() else { return }
        if let next = talk.first(where: { $0.id == run.turn })?.proposals.first(where: { $0.state == .waiting }) {
            offer = next
            offered = time()
        } else if !run.handed, result != .failure(.stopped) {
            bubble = Note("大脑：" + Brain.cut(text.replacingOccurrences(of: "\n", with: " "), 90))
        }
    }

    // MARK: Proposals

    private func place(of id: UUID) -> (turn: Int, proposal: Int)? {
        for (t, turn) in talk.enumerated() {
            if let p = turn.proposals.firstIndex(where: { $0.id == id }) { return (t, p) }
        }
        return nil
    }

    /// Hands a proposed task over, to the app the brain picked or to `other`.
    /// From here on it is the same hand-over as a task typed for that app.
    /// The history keeps both apps, unless it goes over `unasked`: then nobody
    /// chose. False when nothing was started.
    @discardableResult
    func accept(_ id: UUID, as other: Client? = nil, unasked: Bool = false) -> Bool {
        guard let at = place(of: id), talk[at.turn].proposals[at.proposal].state == .waiting else { return false }
        let proposal = talk[at.turn].proposals[at.proposal]
        guard let client = other ?? clients.first(where: { $0.id == proposal.app }) else {
            notice = "\(proposal.name) 已经不在列表里了，可以改交给别的应用。"
            return false
        }
        return hand(proposal.task, to: client, proposed: unasked ? nil : proposal.app) { [weak self] arrived in
            guard let self, arrived, let at = self.place(of: id) else { return }
            self.talk[at.turn].proposals[at.proposal].state = .handed
            self.talk[at.turn].proposals[at.proposal].app = client.id
            self.talk[at.turn].proposals[at.proposal].name = client.label
            self.passOffer(id)
        }
    }

    func drop(_ id: UUID) {
        guard let at = place(of: id), talk[at.turn].proposals[at.proposal].state == .waiting else { return }
        talk[at.turn].proposals[at.proposal].state = .dropped
        note(.dropped, talk[at.turn].proposals[at.proposal].app)
        passOffer(id)
    }

    /// Beside the ball, the next proposal of the same answer takes the place of one that was dealt with.
    private func passOffer(_ id: UUID) {
        guard offer?.id == id else { return }
        offer = place(of: id).flatMap { at in talk[at.turn].proposals.first { $0.state == .waiting } }
        offered = time()
    }

    /// With every look at the apps: what has waited long enough leaves the ball's
    /// side and the list. It stays in the conversation.
    func tendBrain() {
        guard brain else { return }
        let now = time()
        if let current = offer {
            let still = place(of: current.id).map { talk[$0.turn].proposals[$0.proposal].state == .waiting } ?? false
            if !still || now.timeIntervalSince(offered) > Self.offers { offer = nil }
        }
        if let shown, thinking == nil, now.timeIntervalSince(answered) > Self.answers,
           !shown.proposals.contains(where: { $0.state == .waiting }) {
            showing = nil
        }
    }

    // MARK: Wording

    /// One line on the engine, for the window.
    var engineLine: String {
        let place = engine?.place.map { "（" + ($0.resolvingSymlinksInPath().path as NSString).abbreviatingWithTildeInPath + "）" } ?? ""
        let name = engine?.name ?? "Codex 命令行"
        switch engineState {
        case .missing: return "没有找到 codex 命令。装好 Codex 命令行并登录后，重新打开 Harness Desk。"
        case .unchecked: return "\(name)\(place) · 还没有核对它的工具"
        case .checking: return "\(name) · 正在核对它的工具，大约 20 秒…"
        case .ready: return "\(name)\(place) · 工具已核对"
        case .refused(let why): return "\(name) 没有通过核对：\(why)"
        }
    }
}
