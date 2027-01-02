import AppKit
import UniformTypeIdentifiers
import XCTest
@testable import HarnessCore
@testable import HarnessDesk

/// Answers for the decision service, in the service's own format.
final class JudgeStandIn: Judge {
    struct Asked {
        let input: String
        let questions: [String: Any]
        /// Everything that is sent, as text.
        let body: String
        let key: String
    }

    final class Request: BrainTask {
        var stopped = false
        func stop() { stopped = true }
    }

    private(set) var asked = [Asked]()
    private(set) var requests = [Request]()
    /// What it makes of a question. Nil leaves the question unanswered until `release`.
    var reply: (Asked) -> Result<[String: Any], Decision.Trouble>? = { _ in .failure(.down) }
    private var held = [(Asked, Decision.Ballot, @MainActor (Result<Decision.Verdict, Decision.Trouble>) -> Void)]()

    func ask(_ ballot: Decision.Ballot, key: String,
             done: @escaping @MainActor (Result<Decision.Verdict, Decision.Trouble>) -> Void) -> BrainTask {
        let body = try! JSONSerialization.jsonObject(with: ballot.body) as! [String: Any]
        let one = Asked(input: body["input"] as! String, questions: body["questions"] as! [String: Any],
                        body: String(decoding: ballot.body, as: UTF8.self), key: key)
        asked.append(one)
        requests.append(Request())
        held.append((one, ballot, done))
        release()
        return requests.last!
    }

    /// Answers what has been waiting, as far as `reply` has something to say.
    func release() {
        held.removeAll { one, ballot, done in
            guard let made = reply(one) else { return false }
            let result = made.flatMap { answers -> Result<Decision.Verdict, Decision.Trouble> in
                let whole: [String: Any] = ["answers": Self.fit(answers, one.questions), "usage": ["total_input_tokens": 100]]
                return Decision.read(try! JSONSerialization.data(withJSONObject: whole), status: 200, for: ballot)
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { done(result) } }
            return true
        }
    }

    /// The answers for a sentence: what kind it is, how the apps share the odds,
    /// and how sure it is that the user wants one of them, or does not.
    static func answers(_ kind: Decision.Kind = .task, _ apps: [String: Double] = [:], wants: [String: Double] = [:], bars: [String: Double] = [:],
                        follows: Double = 0, depends: Double = 0) -> [String: Any] {
        var made: [String: Any] = ["kind": ["type": "choice", "probabilities": [kind.rawValue: 1.0]],
                                   "follows": ["type": "noul", "noul": follows], "depends": ["type": "noul", "noul": depends],
                                   "wants": wants, "bars": bars]
        if !apps.isEmpty { made["app"] = ["type": "choice", "probabilities": apps] }
        return made
    }

    /// What is said of an app goes under the name of the question that is about it.
    private static func fit(_ answers: [String: Any], _ questions: [String: Any]) -> [String: Any] {
        var made = answers
        let wants = made.removeValue(forKey: "wants") as? [String: Double] ?? [:], bars = made.removeValue(forKey: "bars") as? [String: Double] ?? [:]
        for (name, question) in questions where name.hasPrefix("named_") {
            let text = (question as? [String: Any])?["instructions"] as? String ?? ""
            func chance(_ of: [String: Double]) -> Double { of.first { text.contains("可能指的是 \($0.key)") }?.value ?? 0 }
            let (yes, no) = (chance(wants), chance(bars))
            made[name] = ["type": "choice", "probabilities": [Decision.Wish.wanted.rawValue: yes, Decision.Wish.barred.rawValue: no,
                                                               Decision.Wish.topic.rawValue: 1 - yes - no]]
        }
        return made
    }
}

/// A place for the key that is not the user's keychain.
final class Shelf: KeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: String?
    private var count = 0
    private var refusal: String?
    private let door = DispatchSemaphore(value: 1), window = DispatchSemaphore(value: 1)

    init(_ key: String? = nil) { kept = key }
    var key: String? { lock.withLock { kept } }
    var reads: Int { lock.withLock { count } }
    func refuse(_ why: String?) { lock.withLock { refusal = why } }
    /// While it is shut, putting a key there and taking it out wait, as they do for macOS to be answered.
    /// Or only reading does, and what comes out in the end is the key that was there when it began.
    func shut(reading: Bool = false) { (reading ? window : door).wait() }
    func open(reading: Bool = false) { (reading ? window : door).signal() }

    func read() -> Result<String?, Decision.Trouble> {
        let found: Result<String?, Decision.Trouble> = lock.withLock {
            count += 1
            return refusal.map { .failure(.locked($0)) } ?? .success(kept)
        }
        window.wait()
        window.signal()
        return found
    }
    func keep(_ key: String) -> String? {
        door.wait()
        defer { door.signal() }
        return lock.withLock {
            if refusal == nil { kept = key }
            return refusal
        }
    }
    func forget() -> String? {
        door.wait()
        defer { door.signal() }
        return lock.withLock {
            if refusal == nil { kept = nil }
            return refusal
        }
    }
}

/// The model that can talk. It calls Harness Desk's tools the way the command
/// line would. Like the real one it is only ever used from the main thread.
final class TalkerStandIn: BrainEngine {
    final class Request: BrainTask {
        var stopped: (() -> Void)?
        func stop() { stopped?() }
    }

    /// One request under way.
    struct Turn {
        let prompt: String
        let helper: [String]
        let call: @MainActor (String, Any?) -> (text: String, failed: Bool)
        let done: (Result<BrainAnswer, BrainFailure>) -> Void
        var judged: Bool { helper.contains(ToolBridge.judging) }
        var said: String { prompt.components(separatedBy: "【用户这次说】\n").last ?? "" }
    }

    let name = "Codex 命令行"
    var place: URL? = URL(fileURLWithPath: "/nowhere/codex")
    var identity: String? { place == nil ? nil : "stand-in" }
    private(set) var turns = [Turn]()
    /// It takes its time to be gone once it is told to stop, until `done` is called.
    var lingers = false
    /// What it does with a request.
    var work: @MainActor (Turn) -> Void = { $0.done(.success(BrainAnswer(text: "好。"))) }
    weak var desk: Desk?

    func run(_ prompt: String, helper: [String], folder: URL, tool: @escaping @MainActor (String) -> Void,
             done: @escaping @MainActor (Result<BrainAnswer, BrainFailure>) -> Void) -> BrainTask {
        let request = Request()
        var over = false
        func finish(_ result: Result<BrainAnswer, BrainFailure>) {
            guard !over else { return }
            over = true
            DispatchQueue.main.async { MainActor.assumeIsolated { done(result) } }
        }
        request.stopped = { [weak self] in if self?.lingers != true { finish(.failure(.stopped)) } }
        let turn = Turn(prompt: prompt, helper: helper, call: { [weak self] in
            self?.desk?.answer(token: helper[2], tool: $0, arguments: $1) ?? ("gone", true)
        }, done: finish)
        turns.append(turn)
        // The real one starts a process, and never answers before `run` returns.
        DispatchQueue.main.async { [self] in MainActor.assumeIsolated { work(turn) } }
        return request
    }
}

/// A model of the app with three listed apps, none of them real, and nothing of
/// the user's within reach: no files, no keychain, no network, no clipboard.
@MainActor
final class Scene {
    nonisolated static let secret = "made-up-key-0123456789"
    let folder: URL
    let desk: Desk
    let judge = JudgeStandIn()
    let shelf: Shelf
    let talker = TalkerStandIn()
    let preferences = ScratchDefaults()
    private(set) var opened = [(app: String, link: URL?)]()

    init(key: String? = Scene.secret, judges: Bool = true) throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("dev.smart.HarnessDesk.tests." + UUID().uuidString)
        shelf = Shelf(key)
        preferences.set(true, forKey: Desk.brainKey)
        preferences.set(judges, forKey: Desk.judgesKey)
        preferences.set(key != nil, forKey: Desk.keyedKey)
        preferences.set("stand-in", forKey: Desk.checkedKey)
        preferences.set([String](), forKey: "managedApps")
        desk = Desk(preferences: preferences, usage: folder.appendingPathComponent("usage.sqlite"), home: folder)
        desk.clients = try [("One", Source.codex), ("Two", .claude), ("Three", .antigravity)].map(app)
        desk.pasteboard = NSPasteboard(name: .init("test.harness." + UUID().uuidString))
        desk.draftLink = { _ in nil }
        desk.showsWork = { _ in true }
        desk.trusted = { false }
        desk.access = false
        desk.frontmost = { nil }
        desk.live = true
        desk.judge = judge
        desk.keys = shelf
        talker.desk = desk
        desk.engine = talker
        desk.launch = { [weak self] app, link, _, done in
            self?.opened.append((app.lastPathComponent, link))
            done(NSRunningApplication.current, nil)
        }
        desk.aimAtBrain()
    }

    /// An app that is no more than a file in the folder of this scene. macOS never hears of it.
    func app(_ name: String, _ source: Source?) throws -> Client {
        let place = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: place)
        return Client(id: "test.harness." + name.lowercased(), name: name, url: place, icon: NSWorkspace.shared.icon(for: .applicationBundle), source: source)
    }

    func close() {
        desk.stop()
        desk.pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: folder)
    }

    /// What the usage history has, once recording was switched on. Ends the recording.
    func history() throws -> [UsageEvent.Kind] {
        desk.stop()
        return try UsageStore(file: folder.appendingPathComponent("usage.sqlite")).events().map(\.kind)
    }

    var card: Proposal? { desk.talk.last?.proposals.last }
    func client(_ name: String) throws -> Client { try XCTUnwrap(desk.clients.first { $0.label == name }) }
    func id(_ name: String) throws -> String { try client(name).id }

    /// Says something and waits until nothing is under way any more.
    func say(_ text: String) async { desk.ask(text); await settle() }

    func settle() async {
        _ = await eventually {
            self.desk.thinking == nil && self.desk.brainRun == nil && self.desk.undecided.isEmpty && self.desk.engineState != .checking
        }
    }
}

/// Waits until it is so, for as long as a slow machine may need.
@MainActor
func eventually(_ limit: Double = 5, _ condition: () -> Bool) async -> Bool {
    let end = Date().addingTimeInterval(limit)
    while !condition() {
        if Date() > end { return false }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return true
}
