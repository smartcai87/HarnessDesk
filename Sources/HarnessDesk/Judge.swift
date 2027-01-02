import Foundation
import HarnessCore
import Security

/// Puts a ballot to a decision model.
protocol Judge: AnyObject {
    /// Asks once. `done` hears the answer later, on the main queue, and exactly once.
    func ask(_ ballot: Decision.Ballot, key: String,
             done: @escaping @MainActor (Result<Decision.Verdict, Decision.Trouble>) -> Void) -> BrainTask
}

extension URLSessionTask: BrainTask {
    func stop() { cancel() }
}

/// Google's Gemini Decision. This is the only place where Harness Desk opens a
/// connection of its own: one address, one kind of request, and nothing in it
/// but the ballot and the user's key.
final class GoogleJudge: Judge {
    private let session: URLSession
    private let patience: TimeInterval
    private let stayPut = StayPut()

    /// `patience` is how long one request may take from beginning to end. A
    /// check brings a configuration that answers for the service.
    init(configuration: URLSessionConfiguration = .ephemeral, patience: TimeInterval = 8) {
        // Nothing is remembered between requests, on disk or in memory.
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = patience
        configuration.timeoutIntervalForResource = patience
        self.patience = patience
        session = URLSession(configuration: configuration)
    }

    deinit { session.invalidateAndCancel() }

    func ask(_ ballot: Decision.Ballot, key: String,
             done: @escaping @MainActor (Result<Decision.Verdict, Decision.Trouble>) -> Void) -> BrainTask {
        var request = URLRequest(url: Decision.address, timeoutInterval: patience)
        request.httpMethod = "POST"
        request.httpBody = ballot.body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // In a header and never in the address, which others may write down.
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        // Left alone, these would name this version of macOS and the user's languages.
        request.setValue("HarnessDesk", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        let task = session.dataTask(with: request) { data, response, error in
            let result: Result<Decision.Verdict, Decision.Trouble>
            if let error {
                result = .failure(Self.trouble(error))
            } else {
                result = Decision.read(data ?? Data(), status: (response as? HTTPURLResponse)?.statusCode ?? 0, for: ballot, secret: key)
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(result) } }
        }
        task.delegate = stayPut
        task.resume()
        return task
    }

    static func trouble(_ error: Error) -> Decision.Trouble {
        switch (error as? URLError)?.code {
        case .cancelled?: return .stopped
        case .notConnectedToInternet?, .dataNotAllowed?, .internationalRoamingOff?: return .offline
        case .timedOut?: return .late
        default: return .unreachable
        }
    }

    /// Follows no redirect: the key and the words are for the one address they were sent to.
    private final class StayPut: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }
}

/// Where the user's key is kept. Each of these may wait for the user to answer
/// macOS, so none is for the main thread.
protocol KeyStore: AnyObject, Sendable {
    /// Nil inside when there is no key.
    func read() -> Result<String?, Decision.Trouble>
    /// Takes the place of a key that is there. Says what went wrong, or nil.
    func keep(_ key: String) -> String?
    func forget() -> String?
}

/// The login keychain of this Mac. The entry stays on this Mac and belongs to
/// the build that made it: another build, unless it is signed the same way, has
/// to be let in by the user first, and macOS asks them.
final class Keychain: KeyStore {
    private let service: String
    private var place: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key"]
    }

    init(service: String = (Bundle.main.bundleIdentifier ?? "dev.smart.HarnessDesk.debug") + ".gemini") {
        self.service = service
    }

    func read() -> Result<String?, Decision.Trouble> {
        var found: CFTypeRef?
        let query = place.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        return Self.outcome(SecItemCopyMatching(query as CFDictionary, &found), found as? Data)
    }

    func keep(_ key: String) -> String? {
        // A new entry and not a changed one, so that it belongs to this build.
        if let why = forget() { return why }
        let entry = place.merging([kSecAttrLabel: "Harness Desk · Gemini 密钥", kSecValueData: Data(key.utf8)]) { $1 }
        let status = SecItemAdd(entry as CFDictionary, nil)
        return status == errSecSuccess ? nil : Self.words(status)
    }

    func forget() -> String? {
        let status = SecItemDelete(place as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound ? nil : Self.words(status)
    }

    static func outcome(_ status: OSStatus, _ data: Data?) -> Result<String?, Decision.Trouble> {
        switch status {
        case errSecSuccess:
            guard let key = data.flatMap({ String(data: $0, encoding: .utf8) }), !key.isEmpty else { return .failure(.locked("里面的内容读不懂")) }
            return .success(key)
        case errSecItemNotFound: return .success(nil)
        default: return .failure(.locked(words(status)))
        }
    }

    static func words(_ status: OSStatus) -> String {
        switch status {
        case errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed: return "没有得到允许"
        default: return (SecCopyErrorMessageString(status, nil) as String? ?? "出错了") + "（\(status)）"
        }
    }
}

/// What the decision model's requests used since Harness Desk started, or since
/// the brain was last switched on if that was later.
struct JudgeSpend: Equatable {
    var requests = 0
    var tokens = 0
}

/// How trying the key, or putting it away, went.
enum Trial: Equatable {
    case running
    case passed(String)
    case failed(String)
}

/// One look into the Keychain, and everyone who waits for what it finds. macOS
/// may be asking the user meanwhile, and once is enough.
@MainActor
final class Unlocking {
    fileprivate let round: Int
    fileprivate var waiting = [(Result<String, Decision.Trouble>) -> Void]()
    fileprivate init(round: Int) { self.round = round }
}

/// One question to the decision model, from fetching the key to the answer.
final class Weighing {
    /// The words it is about, when they are what the user just said.
    fileprivate let said: Utterance?
    fileprivate var task: BrainTask?
    fileprivate var over = false

    fileprivate init(_ said: Utterance?) { self.said = said }

    /// Whatever still comes back is not heard any more.
    func stop() {
        over = true
        task?.stop()
    }
}

/// The decision model that picks the app, if the user switched that on and
/// brought a key. Without both, Harness Desk opens no connection.
extension Desk {
    static let judgesKey = "brainJudges", keyedKey = "brainJudgeKeyed", dutiesKey = "brainDuties"
    /// About keys, and where one is made.
    static let keyPage = URL(string: "https://aistudio.google.com/docs/api-key")!

    /// The decision model picks. Otherwise the brain's own model does, also
    /// while the key is being put away or taken out.
    var decides: Bool { judges && keyed && !rekeying && judge != nil && keys != nil }

    // MARK: Settings

    func setJudges(_ on: Bool) {
        preferences.set(on, forKey: Self.judgesKey)
        guard on != judges else { return }
        judges = on
        trial = nil
        if !on { leaveJudge("决策模型刚被关掉") }
    }

    /// From here on the decision model is not asked any more, and what it was
    /// just being asked is not waited for. What the user said goes to the model
    /// that can talk, and a task that has no app yet is put to the user.
    private func leaveJudge(_ why: String) {
        letGo()
        trying?.stop()
        trying = nil
        giveUpChoosing(why)
        if let said = stopWeighing() { converse(said) }
    }

    /// Takes the key out of memory. One that is being read right now is not kept either.
    func letGo() {
        key = nil
        keyRound += 1
    }

    func duty(of client: Client) -> String { duties[client.id] ?? "" }

    func setDuty(_ text: String, for client: Client) {
        let kept = String(text.prefix(Decision.dutyLimit))
        duties[client.id] = kept.isEmpty ? nil : kept
        preferences.set(duties, forKey: Self.dutiesKey)
    }

    private func setKeyed(_ on: Bool) {
        keyed = on
        preferences.set(on, forKey: Self.keyedKey)
    }

    /// Puts a key the user typed into the Keychain. `done` hears whether it is there.
    func keepKey(_ typed: String, done: @escaping (Bool) -> Void = { _ in }) {
        guard let typed = Decision.key(typed) else {
            trial = .failed("这不像一个密钥。密钥是一长串字母和数字，中间没有空格。")
            return done(false)
        }
        guard let keys, trial != .running, !rekeying else { return done(false) }
        trial = .running
        rekeying = true
        letGo()
        let round = keyRound
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let why = keys.keep(typed)
            DispatchQueue.main.async {
                guard let self else { return }
                self.rekeying = false
                self.setKeyed(why == nil)
                self.trial = why.map { .failed("没有存进钥匙串：\($0)") }
                // It was only just typed, so macOS need not be asked for it again.
                if why == nil, self.judges, round == self.keyRound { self.key = typed }
                // Tasks that were waiting for a pick are asked about with the new key.
                if self.decides { self.chooseNext() } else { self.giveUpChoosing("没有密钥，问不了决策模型") }
                done(why == nil)
            }
        }
    }

    /// Takes the key out of the Keychain again. From the click on it is not used any more.
    func forgetKey() {
        guard let keys, trial != .running, !rekeying else { return }
        trial = .running
        rekeying = true
        leaveJudge("刚点了删除密钥")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let why = keys.forget()
            DispatchQueue.main.async {
                guard let self else { return }
                self.rekeying = false
                if why == nil { self.setKeyed(false) }
                self.trial = why.map { .failed("没有从钥匙串里删掉：\($0)") }
            }
        }
    }

    /// One real request with a sentence of Harness Desk's own, to see whether the key works.
    func tryKey() {
        guard decides, trial != .running else { return }
        let apps = candidates()
        guard let ballot = Decision.ballot(Decision.sample, spoken: true, candidates: apps, habits: habits) else {
            trial = .failed("列表里还没有应用，没有什么可问的。")
            return
        }
        trial = .running
        trying = consult(ballot) { [weak self] result in
            guard let self else { return }
            self.trying = nil
            switch result {
            case .failure(let trouble): self.trial = .failed(trouble.text + "。")
            case .success(let verdict):
                let choice = Decision.settle(verdict, candidates: apps)
                func name(_ id: String?) -> String { apps.first { $0.id == id }?.name ?? "" }
                let pick = choice.map { $0.open ? "\(name($0.app)) 和 \(name($0.rival)) 都合适，会让你来定。" : "会选 \(name($0.app))。\($0.why)" }
                self.trial = .passed("能用，这次用了 \(verdict.tokens) 个 token。用“\(Decision.sample)”试了一次："
                                     + (verdict.isTask ? pick ?? "没有应用可选。" : "它没有认出这是一件要做的事。"))
            }
        }
    }

    // MARK: One question

    /// The listed apps with what is known about them. Only names, makers and duties are sent.
    /// `given` says which got another task out of the same words, and `without` which the user does not want.
    func candidates(given: [String: Decision.Given] = [:], without: Set<String> = []) -> [Decision.Candidate] {
        let now = time()
        return clients.map { client in
            Decision.Candidate(id: client.id, name: client.label, source: client.source, duty: duties[client.id],
                               open: running.contains(client.id), showsWork: showsWork(client),
                               report: client.source.flatMap { focusedID == client.id ? works[$0] : reports[$0] },
                               quota: butler ? client.source.flatMap { quotas[$0] } : nil,
                               given: given[client.id], barred: without.contains(client.id), now: now)
        }
    }

    /// Asks the decision model once. `then` hears the answer, unless the question is stopped.
    func consult(_ ballot: Decision.Ballot, about said: Utterance? = nil,
                 then: @escaping (Result<Decision.Verdict, Decision.Trouble>) -> Void) -> Weighing {
        let weighing = Weighing(said)
        func close(_ result: Result<Decision.Verdict, Decision.Trouble>) {
            guard !weighing.over else { return }
            weighing.over = true
            then(result)
        }
        unlock { [weak self] found in
            guard let self, !weighing.over else { return }
            switch found {
            case .failure(let trouble): close(.failure(trouble))
            case .success(let key):
                // Whatever went on in the meantime, nothing leaves this Mac with the switch off.
                guard self.decides, let judge = self.judge else { return close(.failure(.stopped)) }
                if self.weighing === weighing { self.progress = "在问决策模型…" }
                self.judgeSpend.requests += 1
                weighing.task = judge.ask(ballot, key: key) { [weak self] result in
                    if case .success(let verdict) = result { self?.judgeSpend.tokens += verdict.tokens }
                    close(result)
                }
            }
        }
        return weighing
    }

    /// The key from memory, or else from the Keychain, where macOS may ask the user first.
    /// `then` is always called later, never before this returns.
    private func unlock(_ then: @escaping (Result<String, Decision.Trouble>) -> Void) {
        guard key == nil, let keys else {
            let found = key.map { Result<String, Decision.Trouble>.success($0) } ?? .failure(.locked("这里没有钥匙串"))
            DispatchQueue.main.async { then(found) }
            return
        }
        if let unlocking, unlocking.round == keyRound { return unlocking.waiting.append(then) }
        let look = Unlocking(round: keyRound)
        look.waiting = [then]
        unlocking = look
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = keys.read()
            DispatchQueue.main.async {
                if self?.unlocking === look { self?.unlocking = nil }
                let key = self?.unlocked(found, in: look.round) ?? .failure(.stopped)
                look.waiting.forEach { $0(key) }
            }
        }
    }

    /// What a look into the Keychain that began in this round is good for by now.
    private func unlocked(_ found: Result<String?, Decision.Trouble>, in round: Int) -> Result<String, Decision.Trouble> {
        guard judges else { return .failure(.stopped) }
        guard round == keyRound else { return .failure(.locked("它刚被换掉或删掉")) }
        switch found {
        case .failure(let trouble): return .failure(trouble)
        case .success(nil):
            setKeyed(false)
            return .failure(.locked("它已经不在那里了"))
        case .success(let found?):
            key = found
            return .success(found)
        }
    }

    // MARK: What the user just said

    /// Has the decision model look at what the user said. A task goes straight
    /// before the user, in their own words. Anything else, and anything that
    /// needs what was said before it, goes on to the model that can talk.
    func weigh(_ said: Utterance, follows: Bool) {
        guard let ballot = Decision.ballot(said.text, spoken: true, follows: follows, candidates: candidates(), habits: habits, past: past) else {
            return converse(said)
        }
        var said = said
        said.since = time()
        thinking = said.since
        progress = "正在从钥匙串取密钥…"
        weighing = consult(ballot, about: said) { [weak self] result in
            guard let self else { return }
            self.weighing = nil
            self.thinking = nil
            self.progress = nil
            switch result {
            case .failure(let trouble): said.trouble = trouble
            case .success(let verdict):
                said.verdict = verdict
                if verdict.isTask, let choice = Decision.settle(verdict, candidates: self.candidates()) { return self.put(said, choice) }
            }
            self.converse(said)
        }
    }

    /// The tasks of this conversation that the user handed over with a click, and to whom.
    private var past: [Decision.Past] {
        talk.flatMap(\.proposals).filter { $0.state == .handed && $0.chosen && !$0.sealed && appIDs.contains($0.app) }
            .map { Decision.Past(task: $0.task, app: $0.name) }
    }

    /// Puts the user's own words before them, for the app that was settled on.
    private func put(_ said: Utterance, _ choice: Decision.Choice) {
        var proposal = Proposal(app: "", name: "", task: said.text, why: nil, own: true, before: said.before)
        fill(&proposal, choice)
        // The history gets a line for a pick, and none when the user is asked.
        if !choice.open { note(.picked, choice.app) }
        let turn = BrainTurn(mine: false, text: "", proposals: [proposal])
        say(turn)
        showing = turn.id
        answered = time()
        if choice.sure, acceptUnasked(proposal.id) { return }
        bringUp(proposal)
    }

    /// Writes down which app it is to be, and nothing else.
    private func fill(_ proposal: inout Proposal, _ choice: Decision.Choice) {
        proposal.app = choice.app
        proposal.name = clients.first { $0.id == choice.app }?.label ?? ""
        proposal.rival = choice.rival
        proposal.open = choice.open
        proposal.why = choice.why
        proposal.weighed = true
        proposal.state = .waiting
    }

    /// The user's own words with whatever is known about where they belong, for
    /// when the model that can talk has nothing to say. Nil when they hold nothing to do.
    func ownWords(_ said: Utterance) -> Proposal? {
        guard judges, !clients.isEmpty, said.verdict?.hasWork ?? (said.trouble != nil) else { return nil }
        var proposal = Proposal(app: "", name: "", task: said.text, why: "没有挑出应用，你来定。", open: true, own: true, weighed: true, before: said.before)
        var verdict = said.verdict
        // If it hangs on states, the decision model picked without knowing them. What it made of the names the user gave still holds.
        if verdict?.needsStates == true { verdict?.ranking = [] }
        if let choice = verdict.flatMap({ Decision.settle($0, candidates: candidates()) }) { fill(&proposal, choice) }
        return proposal
    }

    /// For words that were taken for a task and are none: the card goes, and the model that can talk answers them.
    func answerInstead(_ id: UUID) {
        guard thinking == nil, engineState != .checking, let at = place(of: id) else { return }
        let proposal = talk[at.turn].proposals[at.proposal]
        guard proposal.own, proposal.state == .waiting else { return }
        drop(id)
        // What was said stands last in the conversation while it is being answered.
        if at.turn == talk.count - 1, talk[at.turn].proposals.count == 1, talk[at.turn].text.isEmpty { talk.removeLast() }
        else { say(BrainTurn(mine: true, text: proposal.task, listed: talk[..<at.turn].last(where: \.mine)?.listed == true)) }
        showing = nil
        converse(Utterance(text: proposal.task, before: handovers, noTask: true))
    }

    // MARK: Tasks the talking model wrote

    /// Has the decision model pick for a task that stands in the conversation without an app.
    func choose(_ id: UUID) {
        undecided.append(id)
        chooseNext()
    }

    /// One at a time and in order, so that each knows who already got one.
    private func chooseNext() {
        guard deciding == nil, !rekeying, let id = undecided.first else { return }
        guard let at = place(of: id), talk[at.turn].proposals[at.proposal].state == .choosing else {
            undecided.removeFirst()
            return chooseNext()
        }
        let without = talk[at.turn].proposals[at.proposal].without
        let apps = candidates(given: given(beside: id), without: without)
        guard let ballot = Decision.ballot(talk[at.turn].proposals[at.proposal].task, spoken: false, candidates: apps, habits: habits, past: past) else {
            settle(id, Decision.settle(nil, candidates: apps))
            return chooseNext()
        }
        deciding = consult(ballot) { [weak self] result in
            guard let self else { return }
            self.deciding = nil
            switch result {
            case .success(let verdict):
                self.settle(id, Decision.settle(verdict, candidates: self.candidates(given: self.given(beside: id), without: without)))
            // The others would fare no better.
            case .failure(let trouble): self.giveUpChoosing(trouble.text)
            }
            self.chooseNext()
        }
    }

    /// The apps that got another task out of the same answer, or are to get one.
    private func given(beside id: UUID) -> [String: Decision.Given] {
        guard let at = place(of: id) else { return [:] }
        return talk[at.turn].proposals.reduce(into: [:]) { found, other in
            if other.state == .handed { found[other.app] = .handed }
            else if other.state == .waiting, !other.open, found[other.app] == nil { found[other.app] = .proposed }
        }
    }

    /// Ends the wait of one task. Without a choice the user is asked. The caller
    /// sees to the next one, which has to know what became of this one.
    private func settle(_ id: UUID, _ choice: Decision.Choice?, because why: String = "没有挑出应用，你来定。") {
        forget(id)
        guard let at = place(of: id), talk[at.turn].proposals[at.proposal].state == .choosing else { return }
        if let choice {
            fill(&talk[at.turn].proposals[at.proposal], choice)
            if !choice.open { note(.picked, choice.app) }
        } else { talk[at.turn].proposals[at.proposal].ask(why) }
        if choice?.sure == true, acceptUnasked(id) { return }
        recall(id)
    }

    /// Every task that still waits for an app is put to the user, with the reason.
    func giveUpChoosing(_ why: String) {
        deciding?.stop()
        deciding = nil
        for id in undecided { settle(id, nil, because: why + "，你来定。") }
    }

    /// Takes a task off the queue, along with the question about it.
    private func forget(_ id: UUID) {
        if undecided.first == id { deciding?.stop(); deciding = nil }
        undecided.removeAll { $0 == id }
    }

    /// One task needs no pick any more.
    func stopChoosing(_ id: UUID) {
        guard undecided.contains(id) else { return }
        forget(id)
        chooseNext()
    }

    /// The user names an app without waiting for the pick. Until the task is
    /// there, and should it never get there, the card is a question.
    func overtake(_ id: UUID) {
        forget(id)
        if let at = place(of: id) { talk[at.turn].proposals[at.proposal].ask(nil) }
        chooseNext()
    }

    /// Ends the question about what the user just said, and gives the words back. Nil when there is none.
    func stopWeighing() -> Utterance? {
        guard let current = weighing else { return nil }
        current.stop()
        weighing = nil
        thinking = nil
        progress = nil
        return current.said
    }

    /// Ends every question that is still open and forgets the tasks it was about,
    /// for when the conversation goes with them.
    func endWeighing() {
        deciding?.stop()
        deciding = nil
        undecided = []
        _ = stopWeighing()
    }
}
