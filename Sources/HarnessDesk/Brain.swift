import AppKit
import HarnessCore

/// A task the brain would hand to an app. It waits for the user's nod.
struct Proposal: Identifiable, Equatable {
    enum State: Equatable {
        /// The decision model is still being asked which app it is to be.
        case choosing
        case waiting, handed, dropped
    }
    let id = UUID()
    /// The app's bundle identifier and its short name. Empty while there is no pick.
    var app: String
    var name: String
    let task: String
    var why: String?
    var state = State.waiting
    /// The app that came second.
    var rival: String?
    /// No app stands out, or none could be picked, so the user is asked.
    var open = false
    /// The task is what the user said, word for word.
    var own = false
    /// The reason is Harness Desk's, out of what the decision model said.
    var weighed = false
    /// Written after the brain had read the waiting list. Such words are not sent to the decision model.
    var sealed = false
    /// The user handed it over with a click.
    var chosen = false
    /// It only went to the clipboard, and is to be pasted.
    var pasted = false
    /// The apps the user does not want for it.
    var without = Set<String>()
    /// How many tasks had been handed over when the user said the words it comes from.
    var before = 0

    /// The user is to name the app.
    mutating func ask(_ why: String?) {
        (state, open, weighed) = (.waiting, true, why != nil)
        self.why = why
    }

    /// It is not to be handed over any more, so there is no reason left to give.
    mutating func discard() {
        state = .dropped
        why = nil
    }
}

/// One thing said in the conversation with the brain.
struct BrainTurn: Identifiable, Equatable {
    let id = UUID()
    let mine: Bool
    var text: String
    var proposals = [Proposal]()
    /// Something went wrong where an answer should be.
    var failed = false
    /// The text says what went wrong. It is no part of the conversation, though there may be cards with it that are.
    var broken = false
    /// A remark of Harness Desk's own. It is no part of the conversation.
    var aside: String?
    /// It was typed in the list's task line, and not in the window.
    var listed = false
}

/// What the user said, on its way to the model that can talk.
struct Utterance: Equatable {
    var text: String
    /// What the decision model made of it.
    var verdict: Decision.Verdict?
    /// Why the decision model had nothing to say, though the user wants it to pick.
    var trouble: Decision.Trouble?
    /// When the user said it, if some time has gone by since.
    var since: Date?
    /// How many tasks had been handed over by then.
    var before = 0
    /// The user said that it is no task, so none may come of it.
    var noTask = false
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
    /// The user pressed stop. An answer that is on its way already comes too late.
    var stopped = false
    /// The user lets this request read the waiting list.
    let reads: Bool
    /// A decision model picks the apps for its tasks.
    let judged: Bool
    /// What the user said. Nil for a check of the tools that nobody waits for.
    var said: Utterance?

    init(folder: URL, probe: Bool, seats: [String: Client], reads: Bool = false, judged: Bool = false, said: Utterance? = nil) {
        self.folder = folder
        self.probe = probe
        self.seats = seats
        self.reads = reads
        self.judged = judged
        self.said = said
    }
}

/// The brain: the user says what they want done, and a model picks the app for
/// it. The model runs in the user's own Codex command line. Harness Desk tells
/// it the apps' names, states and limits, and carries out the few things it may
/// ask for: a task put before the user, the week's sums and, if the user allows
/// it, the waiting list. Every rule that matters is enforced here, not asked for
/// in the prompt.
///
/// The user may leave the pick to a decision model instead (`Judge.swift`). That
/// one is asked first, and a plain task never reaches the talking model at all.
extension Desk {
    static let brainKey = "brain", directKey = "brainDirect", habitsKey = "brainHabits", checkedKey = "brainChecked"
    /// What the task line aims at while the brain picks the app.
    static let brainTarget = "dev.smart.HarnessDesk.brain"
    /// How long a proposal waits beside the ball, and how long an answer stays in the list.
    static let offers: TimeInterval = 120, answers: TimeInterval = 600
    static let turnsKept = 80

    var aimsAtBrain: Bool { brain && targetID == Self.brainTarget }
    var waiting: [Proposal] { talk.flatMap(\.proposals).filter { $0.state == .waiting } }
    /// How many cards besides this one still need the user, or are about to.
    func more(than id: UUID) -> Int {
        talk.flatMap(\.proposals).filter { [.waiting, .choosing].contains($0.state) && $0.id != id }.count
    }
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
            clearTalk()
            letGo()
            trial = nil
            spent = BrainSpend()
            judgeSpend = JudgeSpend()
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
        let follows = !talk.isEmpty
        say(BrainTurn(mine: true, text: message, listed: typed == nil))
        showing = nil
        offer = nil
        unsaid = nil
        notice = nil
        note(.asked)
        let said = Utterance(text: message, before: handovers)
        if decides { weigh(said, follows: follows) } else { converse(said) }
    }

    /// Puts what the user said to the model that can talk.
    func converse(_ said: Utterance) {
        survey()
        switch engineState {
        case .ready: think(said)
        case .unchecked, .refused: checkEngine(then: said)
        case .missing: fail("没有找到 codex 命令。装好 Codex 命令行并登录后，重新打开 Harness Desk 再试。", said)
        // The check was asked for while the decision model still had the words.
        case .checking: brainRun?.said = said
        }
    }

    /// Ends the request the user is waiting for. Picks for what was said before it go on.
    func stopThinking() {
        if stopWeighing() != nil { fail("已停止。", quietly: true) }
        guard let run = brainRun else { return }
        run.stopped = true
        // The command line may take a moment to be gone. Its tasks are off the table at once.
        withdraw(run)
        run.task?.stop()
    }

    /// Words that nothing came of go back into the task line, if they were typed there and it has not been put to another use since.
    private func giveBack() {
        if aimsAtBrain, task.isEmpty, shown?.failed == true, let said = talk.last(where: \.mine), said.listed { task = said.text }
    }

    /// Ends whatever request is under way and forgets it. Its answer, if one still comes, is dropped.
    func endBrainRun() {
        endWeighing()
        trying?.stop()
        trying = nil
        if trial == .running { trial = nil }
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
        clearTalk()
    }

    private func clearTalk() {
        endWeighing()
        talk = []
        showing = nil
        offer = nil
        turnedAway = []
        unsaid = nil
        heard = false
    }

    func say(_ turn: BrainTurn) {
        talk.append(turn)
        if talk.count > Self.turnsKept { talk.removeFirst(talk.count - Self.turnsKept) }
    }

    /// For as long as this, a click may still be the second half of a double click.
    /// However slow the mouse is set to be, no button is dead for more than a second.
    static var secondHalf: TimeInterval { min(NSEvent.doubleClickInterval, 1) }

    /// For the send buttons. The second half of a double click on stop sends
    /// nothing, and neither does a click on it that came just too late.
    func unlessStopping(_ send: () -> Void) {
        if Date().timeIntervalSince(idleSince) >= Self.secondHalf { send() }
    }

    /// For the stop buttons, which take the place of those. The second half of a double click on send stops nothing.
    func unlessSending(_ stop: () -> Void) {
        if let thinking, time().timeIntervalSince(thinking) >= Self.secondHalf { stop() }
    }

    /// Says what went wrong. With a decision model in charge, what the user
    /// `said` is still put before them, so that a task can be handed over anyway.
    private func fail(_ text: String, _ said: Utterance? = nil, quietly: Bool = false) {
        let own = said.flatMap(ownWords)
        let turn = BrainTurn(mine: false, text: text, proposals: own.map { [$0] } ?? [], failed: own == nil, broken: true, aside: said.flatMap(aside))
        say(turn)
        showing = turn.id
        giveBack()
        answered = time()
        guard let own else {
            if !quietly { mention(text) }
            return
        }
        if !own.open { note(.picked, own.app) }
        bringUp(own)
        // From here on Codex has to be checked again. The card alone would not tell.
        if case .refused = engineState { mention(text) }
    }

    /// Says beside the ball what the brain said, unless the list or the conversation has it before the user already.
    /// An app that is on its way comes up in front of both, so it is said after that. A note has its time first as well.
    private func mention(_ text: String) {
        unsaid = nil
        if !arriving, expanded || studying() { return }
        if arriving || bubble != nil { unsaid = text; return }
        bubble = Note("大脑：" + Brain.cut(text.replacingOccurrences(of: "\n", with: " "), 90))
    }

    /// Why the decision model did not pick, when it should have.
    private func aside(_ said: Utterance) -> String? { said.trouble.map { "决策模型这次没用上：\($0.text)。" } }

    /// Opens the list with the answer this card belongs to.
    func openCard(_ id: UUID) {
        if let at = place(of: id) { showing = talk[at.turn].id }
        expanded = true
    }

    /// Whether a card is before the user already: in the conversation, or in the list if that shows its answer.
    /// An app that is on its way comes up in front of both, and what is new there by then would not be seen.
    private func inView(_ id: UUID) -> Bool {
        !arriving && (studying() || expanded && shown?.proposals.contains { $0.id == id } == true)
    }

    /// Whether a card has something to ask the user just now.
    private func isDue(_ proposal: Proposal) -> Bool { proposal.state == .waiting && !leaving.contains(proposal.id) }

    /// Puts a proposal beside the ball, unless it is in view. While the list shows something else, it comes up once that closes.
    /// The card that was there has another turn after it.
    func bringUp(_ proposal: Proposal) {
        guard !inView(proposal.id) else { return }
        let there = offer
        offer = proposal
        offered = time()
        if let there { lineUp(there.id, first: true) }
    }

    /// Brings up a card that waits and that nobody was looking at. The end of the
    /// answer it belongs to does the same, and a card that is there already stays.
    /// If that is another answer's, this one has its turn after it.
    func recall(_ id: UUID) {
        guard let at = place(of: id), isDue(talk[at.turn].proposals[at.proposal]), brainRun?.turn != talk[at.turn].id else { return }
        if offer == nil { bringUp(talk[at.turn].proposals[at.proposal]) } else { lineUp(id) }
    }

    /// Beside the ball there is room for one card. This one has its turn later, unless it is in view, or follows the one that is there anyway.
    private func lineUp(_ id: UUID, first: Bool = false) {
        guard let at = place(of: id), !inView(id), !turnedAway.contains(id),
              !talk[at.turn].proposals.contains(where: { $0.id == offer?.id }) else { return }
        turnedAway.insert(id, at: first ? 0 : turnedAway.count)
    }

    /// The next card that has not had its turn beside the ball, if it still waits.
    /// If it was dealt with meanwhile, that is the next one of its answer.
    private func passedBy() -> Proposal? {
        while !turnedAway.isEmpty {
            let id = turnedAway.removeFirst()
            guard let at = place(of: id) else { continue }
            let made = talk[at.turn].proposals
            if let next = isDue(made[at.proposal]) ? made[at.proposal] : made.first(where: isDue) { return next }
        }
        return nil
    }

    /// The apps as the brain is told about them. Names, states and limits only.
    func seats(now: Date) -> [(seat: Seat, client: Client)] {
        zip(clients, Brain.keys(clients.map { ($0.id, $0.label) })).map { client, key in
            let limits = butler ? client.source.flatMap { quotas[$0]?.current(now) } ?? [] : []
            let inFront = focusedID == client.id
            let state = Seat.state(open: running.contains(client.id), inFront: inFront,
                                   watched: client.source != nil, showsWork: showsWork(client),
                                   report: client.source.flatMap { inFront ? works[$0] : reports[$0] },
                                   rested: butler ? quiet[client.id].map { Double($0) * 60 } : nil)
            return (Seat(key: key, name: client.label, state: state,
                         quota: limits.isEmpty ? nil : limits.map { $0.line(now: now) }.joined(separator: "；"),
                         duty: duties[client.id],
                         fills: draftLink(client) != nil), client)
        }
    }

    private func think(_ said: Utterance) {
        let now = time()
        let listed = seats(now: now)
        // What was said before, with what came of each proposal, so that "the same to Claude" can be understood.
        let earlier = talk.dropLast().filter { !$0.failed }.map { turn -> Brain.Turn in
            let made = turn.proposals.map { proposal in
                (proposal.name.isEmpty || proposal.open ? "〔问用户交给谁：" : "〔提议交给 \(proposal.name)：") + proposal.task + "〕"
                    + (proposal.state == .handed ? "（已交过去）" : proposal.state == .dropped ? "（用户没有采纳）" : "（等用户确认）")
            }
            return Brain.Turn(mine: turn.mine, text: ([turn.broken ? "" : turn.text] + made).filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        let reads = inbox && brainReads
        // It picks by itself when the decision model has just failed, when the
        // pick hangs on what only this one is told, and once its words may
        // repeat what a session said in the waiting list.
        let judged = decides && said.trouble == nil && said.verdict?.needsStates != true && !heard
        start(Brain.prompt(seats: listed.map(\.seat), turns: earlier, message: said.text, noTask: said.noTask, habits: habits, reads: reads, judged: judged, now: now),
              probe: false, seats: Dictionary(listed.map { ($0.seat.key, $0.client) }, uniquingKeysWith: { first, _ in first }),
              reads: reads, judged: judged, said: said)
    }

    /// Asks the engine what tools it has. Nothing is asked of the brain until that
    /// answer says: Harness Desk's own, and nothing that reaches further.
    func checkEngine(then said: Utterance? = nil) {
        guard brain, brainRun == nil else { return }
        survey()
        guard engineState != .missing else {
            if said != nil { fail("没有找到 codex 命令，这句话没有发给 Codex。", said) }
            return
        }
        start(CodexBrain.probe, probe: true, seats: [:], said: said)
    }

    private func start(_ prompt: String, probe: Bool, seats: [String: Client], reads: Bool = false, judged: Bool = false, said: Utterance? = nil) {
        if toolBridge == nil {
            toolBridge = ToolBridge { [weak self] token, tool, arguments in
                MainActor.assumeIsolated { self?.answer(token: token, tool: tool, arguments: arguments) }
                    ?? ("Harness Desk 已经不在了。", true)
            }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("dev.smart.HarnessDesk.brain." + UUID().uuidString)
        guard let engine, let toolBridge,
              (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else {
            fail("大脑这次没能开始：工具通道或临时文件夹没有建好。", said)
            return
        }
        let run = BrainRun(folder: folder, probe: probe, seats: seats, reads: reads, judged: judged, said: said)
        brainRun = run
        if probe { engineState = .checking } else { thinking = said?.since ?? time() }
        progress = nil
        spent.requests += 1
        run.task = engine.run(prompt, helper: toolBridge.helper(token: run.token, pending: reads, judged: judged), folder: folder,
                              tool: { [weak self, weak run] name in
                                  guard let self, let run, self.brainRun === run, !run.probe else { return }
                                  self.progress = name == BrainTools.usage ? "在看近 7 天的使用汇总…"
                                      : name == BrainTools.pending ? "在看待处理清单…" : judged ? "在整理任务…" : "在挑合适的应用…"
                              },
                              done: { [weak self] result in self?.finish(run, result) })
    }

    // MARK: What the brain may ask for

    /// Carries out one tool call, on the main thread. Whatever the model sends,
    /// only a call that names the request under way, one of the tools, a listed
    /// app and a task of sane length does anything, and what it does is put a
    /// task before the user, or read back sums or the waiting list.
    func answer(token: String, tool: String, arguments: Any?) -> (text: String, failed: Bool) {
        guard let run = brainRun, run.token == token, !run.stopped else { return ("这次请求已经结束，不能再调用工具。", true) }
        run.reached = true
        // After a look at the waiting list a task needs its app: its words may come from there, and those are not sent on.
        switch BrainTools.call(tool, arguments, judged: run.judged && decides && !heard) {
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
            heard = true
            note(.peeked)
            return (pendingDigest(), false)
        case .success(.dispatch(let key, let task, let why, let not)):
            guard !run.probe else { return ("自检时不派活。", true) }
            guard run.said?.noTask != true else { return ("用户说了这不是任务，请直接回答。", true) }
            func listed(_ key: String) -> Client? { run.seats[key].flatMap { appIDs.contains($0.id) ? $0 : nil } }
            if let stranger = ([key].compactMap { $0 } + not).first(where: { listed($0) == nil }) {
                return ("列表里没有 \(String(stranger.prefix(40)))。可以填的是：\(run.seats.keys.sorted().joined(separator: "、"))。", true)
            }
            let client = key.flatMap(listed), without = Set(not.compactMap { listed($0)?.id })
            guard clients.contains(where: { !without.contains($0.id) }) else {
                return ("除了这些，列表里没有别的应用了。请把这一点告诉用户。", true)
            }
            guard run.picks < BrainTools.perTurn else {
                return ("一次最多交 \(BrainTools.perTurn) 个任务。其余的请在回复里告诉用户。", true)
            }
            let made = run.turn.flatMap { id in talk.first { $0.id == id } }?.proposals ?? []
            guard !made.contains(where: { $0.task == task && (client == nil || $0.app == client?.id) }) else {
                return ("这个任务已经交给\(client.map { " \($0.label) 了" } ?? "用户了")，不用重复。", true)
            }
            run.picks += 1
            let proposal = Proposal(app: client?.id ?? "", name: client?.label ?? "", task: task, why: why,
                                    state: client == nil ? .choosing : .waiting, sealed: heard, without: without, before: run.said?.before ?? handovers)
            if let index = talk.firstIndex(where: { $0.id == run.turn }) {
                talk[index].proposals.append(proposal)
            } else {
                let turn = BrainTurn(mine: false, text: "", proposals: [proposal], aside: run.said.flatMap(aside))
                run.turn = turn.id
                say(turn)
                showing = turn.id
            }
            guard let client else {
                choose(proposal.id)
                let mayGo = direct && made.isEmpty
                return ("已记下。Harness Desk 会挑一个应用，\(mayGo ? "把握大就直接交过去，不大就请用户确认" : "再请用户确认")。回复里不要猜交给了谁。", false)
            }
            note(.picked, client.id)
            let fills = Handoff(task, link: draftLink(client)) != .paste
            if acceptUnasked(proposal.id) {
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

    private func finish(_ run: BrainRun, _ result: Result<BrainAnswer, BrainFailure>) {
        // Switched off, or quit, while it ran: `endBrainRun` has already cleaned up.
        guard brainRun === run else { return }
        brainRun = nil
        defer { try? FileManager.default.removeItem(at: run.folder) }
        if case .success(let answer) = result {
            spent.input += answer.input
            spent.cached += answer.cached
            spent.output += answer.output
        }
        // Whatever came of it, the user has stopped it. Only that it reached past its tools still counts.
        var result = result
        if run.stopped, !Self.isForeign(result) { result = .failure(.stopped) }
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
            if run.said != nil {
                fail(verdict == "" ? "核对被停下了，这句话没有发给 Codex。" : "没有通过工具核对，这句话没有发给 Codex。\(verdict)", run.said, quietly: verdict == "")
            }
        } else {
            preferences.set(engine?.identity, forKey: Self.checkedKey)
            engineState = .ready
            if let said = run.said { think(said) }
        }
    }

    private static func isForeign(_ result: Result<BrainAnswer, BrainFailure>) -> Bool {
        if case .failure(.foreign) = result { return true }
        return false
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

    /// Takes back the tasks of a request that are not with an app yet.
    private func withdraw(_ run: BrainRun) {
        guard let index = talk.firstIndex(where: { $0.id == run.turn }) else { return }
        var ids = [UUID]()
        for n in talk[index].proposals.indices where [.waiting, .choosing].contains(talk[index].proposals[n].state) {
            talk[index].proposals[n].discard()
            ids.append(talk[index].proposals[n].id)
        }
        ids.forEach(stopChoosing)
    }

    private func conclude(_ run: BrainRun, _ result: Result<BrainAnswer, BrainFailure>) {
        var text: String
        var failed = true
        switch result {
        case .success(let answer):
            text = answer.text
            failed = false
        case .failure(.stopped):
            withdraw(run)
            text = "已停止。"
        case .failure(.timedOut):
            text = "等了很久没有回答，已停止。"
        case .failure(.foreign(let what)):
            // The check it once passed no longer says anything about it.
            withdraw(run)
            preferences.removeObject(forKey: Self.checkedKey)
            engineState = .refused("上一次请求里，Codex 用了 Harness Desk 没有提供的能力（\(what)）。")
            text = "Codex 想用 Harness Desk 没有提供的能力（\(what)），这次请求已中止。重新核对它的工具，通过后才能再用。"
        case .failure(.failed(let why)):
            text = "没有得到回答。" + CodexBrain.complaint(why)
        }
        // When nothing came of it, what the user said can still be handed over as it is.
        if failed, !run.stopped, run.turn == nil, let said = run.said, ownWords(said) != nil {
            fail(text, said)
            return
        }
        let made = talk.first { $0.id == run.turn }?.proposals ?? []
        // A task with a card goes over from there. Said once more, it would go over twice.
        if result == .failure(.timedOut), made.allSatisfy({ $0.state == .dropped && !leaving.contains($0.id) }) { text += "可以再说一次。" }
        if let index = talk.firstIndex(where: { $0.id == run.turn }) {
            // Proposals that were made stand, even when the closing words did not arrive.
            let stands = talk[index].proposals.contains { $0.state != .dropped }
            talk[index].text = text
            talk[index].failed = failed && !stands
            talk[index].broken = failed
            showing = talk[index].id
        } else {
            let turn = BrainTurn(mine: false, text: text, failed: failed, broken: failed, aside: run.said.flatMap(aside))
            say(turn)
            showing = turn.id
        }
        giveBack()
        answered = time()
        if let next = made.first(where: isDue) {
            bringUp(next)
        } else if result != .failure(.stopped), !made.contains(where: { $0.state == .choosing }),
                  failed || made.isEmpty || Brief.closesOnQuestion(text) {
            // Of tasks that have all been dealt with, Codex says no more than the user knows by now, unless it asks something.
            mention(text)
        }
    }

    // MARK: Proposals

    func place(of id: UUID) -> (turn: Int, proposal: Int)? {
        for (t, turn) in talk.enumerated() {
            if let p = turn.proposals.firstIndex(where: { $0.id == id }) { return (t, p) }
        }
        return nil
    }

    /// What a card says when the app it was for did not come up.
    static let missed = "刚才没有交成，可以再试一次，或者改交给别的应用。"

    /// Hands a proposed task over, to the app that was picked or to `other`.
    /// From here on it is the same hand-over as a task typed for that app.
    /// The history keeps both apps, unless it goes over `unasked`, when nobody
    /// chose, or there was no pick to begin with. False when nothing was started.
    @discardableResult
    func accept(_ id: UUID, as other: Client? = nil, unasked: Bool = false) -> Bool {
        guard let at = place(of: id) else { return false }
        let proposal = talk[at.turn].proposals[at.proposal]
        // The user need not wait for the pick to name an app themselves.
        guard proposal.state == .waiting || (proposal.state == .choosing && other != nil) else { return false }
        guard let client = other ?? clients.first(where: { $0.id == proposal.app }) else {
            warn(proposal.name.isEmpty ? "还没有选交给谁。" : "\(proposal.name) 已经不在列表里了，可以改交给别的应用。")
            return false
        }
        guard !underWay else {
            // Another card may hold the very same words, for another app.
            if leaving.contains(id) { sayWhyNot(proposal.task, for: client) } else { warn(Self.waitsForAnother) }
            return false
        }
        let early = proposal.state == .choosing
        if early { overtake(id) }
        /// Without a pick to fall back on, the card has to go on asking. When it
        /// went over unasked, nobody has seen it yet.
        func missed() {
            if let at = place(of: id), talk[at.turn].proposals[at.proposal].state == .waiting {
                talk[at.turn].proposals[at.proposal].why = early ? "刚才没有交成，请再选一个应用。" : Self.missed
            }
            recall(id)
        }
        let picked = unasked || proposal.open || proposal.app.isEmpty ? nil : proposal.app
        let pasted = Handoff(proposal.task, link: draftLink(client)) == .paste
        let started = hand(proposal.task, to: client, proposed: picked) { [weak self] arrived in
            guard let self else { return }
            self.leaving.remove(id)
            guard arrived else { return missed() }
            guard let at = self.place(of: id) else { return }
            self.talk[at.turn].proposals[at.proposal].state = .handed
            self.talk[at.turn].proposals[at.proposal].app = client.id
            self.talk[at.turn].proposals[at.proposal].name = client.label
            self.talk[at.turn].proposals[at.proposal].open = false
            self.talk[at.turn].proposals[at.proposal].chosen = !unasked
            self.talk[at.turn].proposals[at.proposal].pasted = pasted
            // The reason was for another app, or for asking, or for trying once more.
            if proposal.open || client.id != proposal.app || self.talk[at.turn].proposals[at.proposal].why == Self.missed {
                self.talk[at.turn].proposals[at.proposal].why = nil
            }
            self.passOffer(id)
        }
        if started {
            leaving.insert(id)
        } else { missed() }
        return started
    }

    /// Hands a task over without a click, if the user allows that at all. Then
    /// too it is only the first of an answer: a second one would take the place,
    /// or the clipboard, of the first. Nothing goes that the talking model wrote
    /// after it read the waiting list, where the words are other programs'. And
    /// nothing goes once the user has handed over something else meanwhile, or
    /// while the last task has not arrived, however long its app takes.
    func acceptUnasked(_ id: UUID) -> Bool {
        guard direct, let at = place(of: id), at.proposal == 0 else { return false }
        let proposal = talk[at.turn].proposals[at.proposal]
        guard !proposal.sealed, proposal.before == handovers, errand == nil else { return false }
        return accept(id, unasked: true)
    }

    func drop(_ id: UUID) {
        guard let at = place(of: id) else { return }
        let proposal = talk[at.turn].proposals[at.proposal]
        guard [.waiting, .choosing].contains(proposal.state) else { return }
        talk[at.turn].proposals[at.proposal].discard()
        // It counts only if the app does not come up.
        if arriving, leaving.contains(id), let errand, errand.task == proposal.task { warn(Self.goes(to: errand.app.label)) }
        stopChoosing(id)
        // Only a pick can be turned down. Of a question nothing is kept.
        if !proposal.open, !proposal.app.isEmpty { note(.dropped, proposal.app) }
        passOffer(id)
        // The list does not go on showing an answer of which nothing is left to see, unless there is more of it to come.
        if let shown, shown.id == talk[at.turn].id, shown.id != brainRun?.turn, shown.text.isEmpty, shown.aside == nil,
           shown.proposals.allSatisfy({ $0.state == .dropped }) { showing = nil }
    }

    /// Beside the ball, the next proposal of the same answer takes the place of
    /// one that was dealt with. After the last of them it is the turn of those that came up in vain.
    private func passOffer(_ id: UUID) {
        guard offer?.id == id else { return }
        offer = place(of: id).flatMap { at in talk[at.turn].proposals.first(where: isDue) } ?? passedBy()
        offered = time()
    }

    /// With every look at the apps: what has waited long enough leaves the ball's
    /// side and the list. It stays in the conversation.
    func tendBrain() {
        guard brain else { return }
        let now = time()
        if let current = offer {
            // Its time does not run while the list is in the way, or the notice of an app about to be quit.
            if expanded || closing != nil { offered = now }
            let still = place(of: current.id).map { talk[$0.turn].proposals[$0.proposal].state == .waiting } ?? false
            if !still || now.timeIntervalSince(offered) > Self.offers { (offer, offered) = (passedBy(), now) }
        } else if thinking == nil, brainRun == nil, let next = passedBy() {
            bringUp(next)
        }
        if let unsaid { mention(unsaid) }
        if let shown, thinking == nil, now.timeIntervalSince(answered) > Self.answers,
           !shown.proposals.contains(where: { [.waiting, .choosing].contains($0.state) }) {
            showing = nil
        }
    }

    // MARK: Wording

    /// Whether a card has to ask who is to do it: no app stood out, or the one that did is not listed any more.
    func asks(_ proposal: Proposal) -> Bool { proposal.open || proposal.name.isEmpty || isGone(proposal) }

    private func isGone(_ proposal: Proposal) -> Bool {
        proposal.state == .waiting && !proposal.open && !proposal.name.isEmpty && !appIDs.contains(proposal.app)
    }

    /// The reason a card gives.
    func reason(_ proposal: Proposal) -> String? {
        isGone(proposal) ? "\(proposal.name) 已经不在列表里了，请另选一个应用。" : proposal.why
    }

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
