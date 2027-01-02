import AppKit
import Combine
import SwiftUI
import HarnessCore
import UniformTypeIdentifiers
import ApplicationServices

struct Client: Identifiable {
    let id: String
    let name: String
    let url: URL
    let icon: NSImage
    /// The supported client this app is. A check may let a test app stand in for one.
    var source: Source?
    /// The short name used in a sentence.
    var label: String { source?.label ?? name }

    init?(_ url: URL) {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
              id != Bundle.main.bundleIdentifier, id != "com.apple.finder",
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL" else { return nil }
        self.id = id
        self.url = url
        self.source = Source(rawValue: id)
        self.name = source?.adapter.title ?? url.deletingPathExtension().lastPathComponent
        self.icon = NSWorkspace.shared.icon(forFile: url.path)
    }

    /// An app that only a check knows. Looking one up at its place makes macOS
    /// note it down for good, and it would do that for every made-up app of every run.
    init(id: String, name: String, url: URL, icon: NSImage, source: Source? = nil) {
        self.id = id
        self.name = name
        self.url = url
        self.icon = icon
        self.source = source
    }

    static var defaults: [Client] {
        ["ChatGPT","Antigravity","DeepSeek Harness","Claude","Orbit","magpie"].compactMap {
            Client(URL(fileURLWithPath: "/Applications/" + $0 + ".app"))
        }
    }
    var running: NSRunningApplication? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier:id)
        return apps.first(where: { $0.isActive }) ?? apps.first
    }
}

/// The last task handed over. It lives in memory only, so that a draft that did
/// not show up in the app can be copied instead of typed again.
struct Handed: Equatable {
    let task: String
    /// The app's short name.
    let name: String
    /// False when a link put the task in a new session.
    let pasted: Bool
    let at: Date
}

/// A few words beside the ball.
struct Note: Equatable {
    let text: String
    /// The waiting item the words are about. A click on the note opens it.
    let item: Pending?

    init(_ text: String, about item: Pending? = nil) {
        self.text = text
        self.item = item
    }
}

@MainActor
final class Desk: ObservableObject {
    @Published var clients: [Client]
    /// Whether the list beside the ball is open.
    @Published var expanded = false
    @Published private(set) var focusedID: String?
    @Published var access = AXIsProcessTrusted()
    @Published var notice: String?
    @Published private(set) var opening: String?
    @Published var editing = false
    @Published var running = Set<String>()
    @Published var reports: [Source: Report] = [:]
    /// What the sessions of each client were doing at the last look. Unlike
    /// `reports` it is not blank for the app in front.
    var works: [Source: Report] = [:]
    @Published var drag: SidebarDrag?
    /// Whether usage history is being kept. Off until the user switches it on.
    @Published private(set) var recording = false
    /// The task being typed. It lives here so that closing the list does not lose it.
    @Published var task = ""
    /// A listed app, or `brainTarget` while the brain picks the app.
    @Published private(set) var targetID: String?
    @Published private(set) var handed: Handed?
    /// Said beside the ball for a few seconds.
    @Published var bubble: Note?

    // The butler. Until the user switches it on, none of this but the week's sums is read, counted or shown.
    @Published var butler = false
    /// What each client last wrote down about its limits.
    @Published var quotas: [Source: Quota] = [:]
    /// Whole minutes each open app has rested.
    @Published var quiet: [String: Int] = [:]
    /// How long an app rests before it is pointed out, and quit if the user asked for that.
    @Published var idleAfter: TimeInterval = 4 * 3600
    /// Apps the user allowed to be quit once they have rested that long.
    @Published var retirees = Set<String>()
    /// The app that is about to be quit, while its notice is up.
    @Published var closing: Closing?
    /// Apps that were quit for resting and have not been opened since.
    @Published var retired = Set<String>()
    @Published var advice: [Advice] = []
    /// Bytes each open app holds, with the processes it started.
    @Published var memory: [String: UInt64] = [:]
    /// Sums over the last seven days of usage history, once asked for.
    @Published var week: UsageReport?
    // The brain. Until the user switches it on, nothing here runs.
    @Published var brain = false
    @Published var engineState = EngineState.missing
    /// The conversation with the brain, in memory only.
    @Published var talk: [BrainTurn] = []
    /// When the request under way began.
    @Published var thinking: Date? { didSet { if oldValue != nil, thinking == nil { idleSince = Date() } } }
    /// What that request is doing, in a few words.
    @Published var progress: String?
    /// The brain's turn the list shows under the task line.
    @Published var showing: UUID?
    /// The proposal that waits beside the ball while the list is closed. Whichever is there is not in line for it any more.
    @Published var offer: Proposal? { didSet { turnedAway.removeAll { $0 == offer?.id } } }
    /// Hand a task over as soon as the brain has picked, without a click in between.
    @Published var direct = false
    /// What else the user asks for when work is divided, in their own words. It goes along with every request.
    @Published var habits = ""
    @Published var spent = BrainSpend()
    // The decision model that picks the app. Until the user switches it on and
    // brings a key, Harness Desk opens no connection of its own.
    @Published var judges = false
    /// A key was put into the Keychain and, as far as is known, is still there.
    @Published var keyed = false
    /// What the user wrote each app is for, by bundle identifier.
    @Published var duties = [String: String]()
    @Published var judgeSpend = JudgeSpend()
    /// For as long as the key is being put away or taken out, that is what is said, whatever is switched meanwhile.
    @Published var trial: Trial? { didSet { if rekeying, trial == nil { trial = .running } } }
    // The waiting list. Until the user switches it on, nothing a session said is
    // read, and a hook passes on nothing but a session's state.
    @Published var inbox = false
    /// The sessions that wait for the user, the most pressing first.
    @Published var pending: [Pending] = []
    /// Take a result its client calls finished off the unread count.
    @Published var tidies = false
    /// The rules that may answer a request for leave, and whether they are in force.
    @Published var book = RuleBook()
    /// What the rules answered, newest first. The same as the record on disk.
    @Published var handled: [Handled] = []
    /// Results that were filed without the user, newest first. In memory only.
    @Published var tidied: [Tidied] = []
    /// Let the brain read the waiting list when the user asks it about it.
    @Published var brainReads = false
    var openInbox: (() -> Void)?
    /// Where the rule book and its record are kept. Nil in a check that brings none.
    let rulesFolder: URL?
    /// Items that already had their note beside the ball, each with what it asked for.
    var reminded: [String: Ask?]?
    /// Requests that only a window's buttons gave away, with when each was first seen.
    var glimpsed = [String: Date]()

    /// What thinks for the brain. A model made for a check has none, so no check
    /// reaches a real service unless it is handed an engine.
    var engine: BrainEngine? { didSet { survey() } }
    var brainRun: BrainRun?
    var toolBridge: ToolBridge?
    /// What asks the decision model, and where its key is. A model made for a
    /// check has neither, so no check reaches the network or the user's keychain.
    var judge: Judge?
    var keys: KeyStore?
    /// The key, once it was read. In memory only.
    var key: String?
    /// Changes when the key does, so that one read before is not taken for the new one.
    var keyRound = 0
    /// The look into the Keychain that is under way.
    var unlocking: Unlocking?
    /// The key is being put away or taken out, so for now there is none to use.
    var rekeying = false
    /// The question about what the user just said, and the one that tries the key.
    var weighing: Weighing?, trying: Weighing?
    /// Tasks in the conversation that wait for a pick, and the question about the first of them.
    var undecided = [UUID](), deciding: Weighing?
    /// The brain has read the waiting list in this conversation. What its model writes may repeat words from there.
    var heard = false
    /// How many tasks were handed over so far, or copied once more. By this a
    /// pick that took long can tell that it comes too late to go unasked.
    private(set) var handovers = 0
    /// Tasks on their way to an app that is not there yet. Their cards are not put beside the ball meanwhile.
    var leaving = Set<UUID>()
    /// Cards that found another answer's in their place beside the ball, or had to make room for it, and have their turn yet to come.
    var turnedAway = [UUID]()
    /// What the brain said while a note was up beside the ball, or about to be. It is said after that.
    var unsaid: String?
    /// When the last request ended, and the send button took the place of the one that stops it.
    var idleSince = Date.distantPast
    var offered = Date.distantPast
    var answered = Date.distantPast

    /// How long the notice stays up before the app is asked to quit.
    var closingLead: TimeInterval = 300
    /// Checks let a test app stand in for a client whose turns can be seen,
    /// and let hours pass on a clock of their own.
    var showsWork: (Client) -> Bool = { $0.source?.adapter.showsWork == true }
    var time: () -> Date = { Date() }
    var openButler: (() -> Void)?
    var openBrain: (() -> Void)?
    /// Whether the window with the conversation is the one being typed in.
    var studying: () -> Bool = { false }
    var clock = IdleClock()
    /// Asked to quit and not seen gone yet, with when it was asked.
    var retiring = [String: Date]()
    /// When limits and memory were last read.
    var sampled = Date.distantPast
    /// Checks use a clipboard of their own.
    var pasteboard = NSPasteboard.general
    /// Checks give a test app a link of its own.
    var draftLink: (Client) -> DraftLink? = { $0.source?.adapter.draft }
    /// The same for the link that shows the session of a waiting item.
    var sessionLink: (Pending) -> URL? = { $0.source.adapter.link(to: $0.session) }
    let recorder: UsageRecorder
    var trackingRow = false
    /// Checks build their own model. Only the running app may switch real apps.
    var live = false
    var onBadge: ((Report) -> Void)?
    private var hookBridge: HookBridge?
    /// Checks name a port of their own, so that no real client reaches them.
    var hookPort = HookBridge.standardName
    private var version = 0
    /// The apps that were called to the front and have not answered yet: by `version`, since when.
    private var calls = [Int: Date]()
    private let accessGuide = AccessibilityGuide()
    private let worker: SignalWorker
    /// Which app is in front. A check answers for itself, so that it does not depend on what the user is doing.
    var frontmost: () -> String? = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
    /// The process of a listed app that is open. A check answers for itself here too.
    var opened: (Client) -> pid_t? = { $0.running?.processIdentifier }
    /// Opens an app and hands it a link, if there is one. A check answers for itself, so that nothing comes up.
    var launch: (URL, URL?, NSWorkspace.OpenConfiguration, @escaping @Sendable (NSRunningApplication?, Error?) -> Void) -> Void = { app, link, request, done in
        if let link {
            NSWorkspace.shared.open([link], withApplicationAt: app, configuration: request, completionHandler: done)
        } else {
            NSWorkspace.shared.openApplication(at: app, configuration: request, completionHandler: done)
        }
    }
    /// Whether this process may read other apps' controls. A check that names the user's apps says no.
    var trusted: () -> Bool = { AXIsProcessTrusted() }

    /// The task on its way to an app that is not there yet.
    private(set) var errand: (number: Int, task: String, app: Client, since: Date)?
    private var token = 0
    private var polling = false
    private var timer: Timer?
    private var focusChanges: AnyCancellable?
    private var screenChanges: AnyCancellable?
    private var expired = Date.distantPast
    let preferences: UserDefaults
    private static let storageKey = "managedApps"
    private static let targetKey = "dispatchTarget"
    static let recordingKey = "recordUsage"
    /// How long the last task stays in memory.
    static let keepsHanded: TimeInterval = 600
    var appIDs: Set<String> { Set(clients.map(\.id)) }
    var summary: Report { Report.combined(clients.compactMap { $0.source.flatMap { reports[$0] } }) }
    var total: Int { summary.count }

    /// `usage` is where the history would go, and `rules` the folder of the rule
    /// book. Checks pass none or a temporary place, and may name another home
    /// folder for the clients' files to be read from.
    init(preferences: UserDefaults = .standard, usage: URL? = nil, rules: URL? = nil, home: URL? = nil) {
        self.preferences = preferences
        recorder = UsageRecorder(file: usage)
        rulesFolder = rules
        worker = SignalWorker(home: home)
        if let paths = preferences.stringArray(forKey: Self.storageKey) {
            var ids = Set<String>()
            clients = paths.compactMap { Client(URL(fileURLWithPath:$0)) }
                .filter { ids.insert($0.id).inserted }
        } else { clients = Client.defaults }
        targetID = preferences.string(forKey: Self.targetKey)
        butler = preferences.bool(forKey: Self.butlerKey)
        let hours = preferences.integer(forKey: Self.idleKey)
        if Self.idleChoices.contains(hours) { idleAfter = Double(hours) * 3600 }
        retirees = Set(preferences.stringArray(forKey: Self.retireKey) ?? [])
        brain = preferences.bool(forKey: Self.brainKey)
        direct = preferences.bool(forKey: Self.directKey)
        habits = preferences.string(forKey: Self.habitsKey) ?? ""
        judges = preferences.bool(forKey: Self.judgesKey)
        keyed = preferences.bool(forKey: Self.keyedKey)
        duties = preferences.object(forKey: Self.dutiesKey) as? [String: String] ?? [:]
        inbox = preferences.bool(forKey: Self.inboxKey)
        tidies = preferences.bool(forKey: Self.tidiesKey)
        brainReads = preferences.bool(forKey: Self.brainReadsKey)
        recorder.failed = { [weak self] in self?.recordingFailed() }
    }

    func start() {
        if recorder.file != nil, preferences.bool(forKey: Self.recordingKey), !setRecording(true) {
            notice = "使用记录无法写入，这次没有记录。"
        }
        let workspace = NSWorkspace.shared.notificationCenter
        screenChanges = workspace.publisher(for: NSWorkspace.screensDidSleepNotification).map { _ in UsageEvent.Kind.screenOff }
            .merge(with: workspace.publisher(for: NSWorkspace.screensDidWakeNotification).map { _ in UsageEvent.Kind.screenOn })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] kind in self?.note(kind) }
        focusChanges = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.syncFocus() else { return }
                self.poll()
            }
        hookBridge = HookBridge(name: hookPort, receive: { [weak self] event in
            guard let self, self.clients.contains(where: { $0.source == event.source }) else { return }
            let reader = self.worker
            let received = Date()
            reader.queue.async { reader.monitor.record(event, at: received) }
            self.poll()
        }, asked: { [weak self] message in
            MainActor.assumeIsolated { self?.hear(message) ?? false }
        })
        openBook()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval:2.5,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        let granted = trusted()
        if granted != access { access = granted }
        updateRunning(Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)).intersection(appIDs))
        // Old history goes on schedule even while recording is off.
        if Date().timeIntervalSince(expired) > 86400 {
            expired = Date()
            recorder.expire()
            tidyRecord()
        }
        forgetHanded()
        poll()
        tend()
        tendBrain()
    }

    func updateRunning(_ ids: Set<String>) {
        guard ids != running else { return }
        ids.subtracting(running).sorted().forEach { note(.appOpened, $0) }
        // An app that left the list has its own line for that.
        running.subtracting(ids).intersection(appIDs).sorted().forEach { note(.appQuit, $0) }
        // An app the butler asked to quit is remembered as such until it is opened again.
        let gone = Set(retiring.keys).subtracting(ids)
        let left = retired.union(gone).subtracting(ids)
        if left != retired { retired = left }
        gone.forEach { retiring[$0] = nil }
        running = ids
    }

    /// Starts or stops keeping usage history. False when the history cannot be written.
    @discardableResult
    func setRecording(_ on: Bool) -> Bool {
        if on != recording {
            if on {
                guard recorder.open() else { return false }
                recording = true
                beginHistory()
            } else {
                note(.recordingStopped)
                recording = false
                recorder.close()
            }
            let reader = worker
            reader.queue.async {
                reader.monitor.keepsUsage = on
                _ = reader.monitor.takeUsage()
            }
        }
        preferences.set(on, forKey: Self.recordingKey)
        return true
    }

    /// A history, or a new file of it, opens with what is true at that moment.
    private func beginHistory() {
        note(.recordingStarted)
        running.sorted().forEach { note(.appOpened, $0) }
        if let focusedID { note(.focus, focusedID) }
    }

    /// False when the files could not be deleted.
    func eraseUsage() -> Bool {
        let erased = recorder.erase()
        guard recording else { return erased }
        if recorder.open() { beginHistory() } else { recordingFailed() }
        return erased
    }

    /// The setting stays on, so the next launch tries again.
    private func recordingFailed() {
        guard recording else { return }
        recording = false
        let reader = worker
        reader.queue.async { reader.monitor.keepsUsage = false }
        notice = "使用记录写入失败，已暂停。可在右键菜单的「使用记录…」里重新开启。"
    }

    /// Called as the app quits, so the history says where it ends. A request
    /// of the brain's that is still running is ended with it.
    func stop() {
        endBrainRun()
        guard recording else { return }
        note(.recordingStopped)
        recording = false
        recorder.close()
    }

    func note(_ kind: UsageEvent.Kind, _ app: String? = nil, session: String? = nil, proposed: String? = nil, at date: Date = Date()) {
        guard recording else { return }
        recorder.write([UsageEvent(kind, at: date, app: app, session: session, proposed: proposed)])
    }

    func resetHooks(_ source: Source) {
        let reader = worker
        reader.queue.async { reader.monitor.resetLiveEvents(source) }
        token += 1
        poll()
    }

    // Only the app that is actually in front is muted.
    @discardableResult
    private func syncFocus() -> Bool {
        updateFocus(frontmost())
    }

    func updateFocus(_ bundleID: String?, at date: Date = Date()) -> Bool {
        let id = bundleID.flatMap { appIDs.contains($0) ? $0 : nil }
        guard id != focusedID else { return false }
        focusedID = id
        note(.focus, id, at: date)
        let source = id.flatMap(Source.init(rawValue:))
        token += 1
        if let source { reports[source] = nil }
        onBadge?(summary)
        let reader = worker
        reader.queue.async { reader.monitor.setFocus(source, at: date) }
        return true
    }

    func poll() {
        syncFocus()
        guard !polling else { return }
        polling = true
        let snapshotToken = token
        let foreground = focusedID
        let sources = clients.compactMap(\.source)
        // Limits and memory change slowly, and are read only for the butler.
        let sampling = butler && Date().timeIntervalSince(sampled) >= Self.samples
        let open = clients.filter { $0.source != nil || sampling }.compactMap { client -> (id: String, source: Source?, pid: pid_t)? in
            self.opened(client).map { (client.id, client.source, $0) }
        }
        let processes = Dictionary(uniqueKeysWithValues: open.compactMap { item in item.source.map { ($0, item.pid) } })
        let roots = sampling ? Dictionary(uniqueKeysWithValues: open.map { ($0.id, $0.pid) }) : [:]
        let inspect = access
        let reader = worker
        let recorder = recorder
        reader.queue.async { [weak self] in
            defer { recorder.write(reader.monitor.takeUsage()) }
            let sample: (limits: [Source: Quota], memory: [String: UInt64])? = sampling ? (
                Dictionary(uniqueKeysWithValues: sources.compactMap { source in reader.monitor.quota(source).map { (source, $0) } }),
                MemoryProbe.footprints(roots)) : nil
            var waiting = [Pending](), filed = [Pending](), works = [Source: Report]()
            let result = Dictionary(uniqueKeysWithValues: sources.map { source -> (Source, Report) in
                let survey = reader.monitor.survey(source)
                works[source] = survey.work
                filed += survey.settled
                var report = survey.report
                if let pid = processes[source] {
                    waiting += survey.pending
                    if inspect && source.rawValue != foreground {
                        report.observeControls(ControlProbe.activity(pid: pid))
                    }
                } else {
                    // An app that is not open asks for nothing. Its unread results remain.
                    waiting += survey.pending.filter { $0.kind == .result }
                    report.hideLiveActivity()
                    reader.monitor.resetLiveEvents(source)
                }
                return (source, report)
            })
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.polling = false
                // Neither depends on which app is in front, so a stale poll may still deliver them.
                if let sample, self.butler {
                    self.sampled = Date()
                    if self.quotas != sample.limits { self.quotas = sample.limits }
                    if self.memory != sample.memory { self.memory = sample.memory }
                }
                self.works = works
                // These are off the count already, whatever happened to the focus meanwhile.
                self.file(filed)
                // Focus can change while local files and accessibility controls are being read.
                self.syncFocus()
                guard snapshotToken == self.token else { self.poll(); return }
                if self.reports != result { self.reports = result; self.onBadge?(self.summary) }
                self.take(waiting)
            }
        }
    }

    /// `byHand` is false when the counts go because their app left the list.
    func read(_ client: Client? = nil, byHand: Bool = true) {
        let sources = (client.map { [$0] } ?? clients).compactMap(\.source)
        token += 1
        for source in sources where byHand && reports[source]?.count ?? 0 > 0 { note(.read, source.rawValue) }
        for source in sources { reports[source]?.count = 0 }
        onBadge?(summary)
        let reader = worker
        reader.queue.async { sources.forEach { reader.monitor.clear($0) } }
    }

    /// Tells the reader what it may take in, then looks again.
    func applyReading() {
        let reads = inbox, files = inbox && tidies
        let reader = worker
        reader.queue.async {
            reader.monitor.keepsBriefs = reads
            reader.monitor.settlesDone = files
        }
        poll()
    }

    /// Takes results off the unread count as if they had been opened.
    func settleResults(_ source: Source, _ sessions: [String]) {
        let reader = worker
        reader.queue.async { reader.monitor.settle(source, sessions) }
        token += 1
        poll()
    }

    /// What a hook said a pending request is about, for the list.
    func keep(_ ask: Ask, source: Source, session: String) {
        let reader = worker
        let received = Date()
        reader.queue.async { reader.monitor.record(ask, source: source, session: session, at: received) }
        poll()
    }

    /// The app the next task goes to: the remembered choice while it is listed,
    /// else the first app that takes a draft.
    var target: Client? {
        clients.first { $0.id == targetID } ?? clients.first { draftLink($0) != nil } ?? clients.first
    }

    func aim(at client: Client) {
        targetID = client.id
        preferences.set(client.id, forKey: Self.targetKey)
    }

    /// The task line goes to the brain, which picks the app.
    func aimAtBrain() {
        targetID = Self.brainTarget
        preferences.set(Self.brainTarget, forKey: Self.targetKey)
    }

    /// Return in the task line: to the brain while it picks the app, else straight to the chosen app.
    func submit() {
        if aimsAtBrain { ask() } else { dispatch() }
    }

    /// Hands the typed task to the chosen app.
    func dispatch() {
        guard let client = target, let text = Handoff.task(task) else { return }
        hand(text, to: client)
    }

    /// Hands a task to an app and brings that app forward. With a draft link the
    /// task lands in the composer of a new session, otherwise on the clipboard.
    /// It is never sent from here: that stays with the user. `proposed` is the app
    /// the brain had picked, for the history. False when nothing was started.
    /// `done` hears whether the app took it.
    @discardableResult
    func hand(_ text: String, to client: Client, proposed: String? = nil, done: ((Bool) -> Void)? = nil) -> Bool {
        guard live, appIDs.contains(client.id) else { return false }
        guard !underWay else {
            sayWhyNot(text, for: client)
            return false
        }
        var link: URL?
        if case .draft(let url) = Handoff(text, link: draftLink(client)) { link = url } else {
            pasteboard.clearContents()
            guard pasteboard.setString(text, forType: .string) else {
                warn("任务没能复制到剪贴板，请再试一次。")
                return false
            }
        }
        let name = client.label
        handovers += 1
        let number = handovers
        errand = (number, text, client, time())
        bring(client, link: link) { [weak self] arrived in
            guard let self else { return }
            if self.errand?.number == number { self.errand = nil }
            // What was said of it on its way is not true any more.
            if self.notice == Self.waitsForAnother || self.notice == Self.goes(to: name) { self.notice = nil }
            done?(arrived)
            guard arrived else { return }
            self.note(.dispatched, client.id, proposed: proposed)
            self.handed = Handed(task: text, name: name, pasted: link == nil, at: Date())
            // Anything typed since then is a new task and stays.
            if Handoff.task(self.task) == text { self.task = "" }
            self.bubble = Note(link == nil ? "任务已复制，在 \(name) 里粘贴后发送" : "已填入 \(name) 的新会话，看一眼再发送")
        }
        return true
    }

    /// A task is on its way. Launch Services takes one at a time, and is given a few seconds to answer.
    var underWay: Bool { errand.map { time().timeIntervalSince($0.since) <= 5 } ?? false }
    /// An app is about to come up, with a task or without, in front of whatever is there. After half a minute nobody counts on it any more.
    var arriving: Bool { calls.values.contains { time().timeIntervalSince($0) <= 30 } }
    static let waitsForAnother = "上一个任务还在交过去，稍等再点。"
    static func goes(to name: String) -> String { "这个任务正在交给 \(name)，来不及改了。" }

    /// Nothing comes of a click while a task is on its way, and this says why.
    /// The second half of a double click is about that very task and needs no answer.
    func sayWhyNot(_ text: String, for client: Client) {
        guard let errand else { return }
        if errand.task != text { warn(Self.waitsForAnother) }
        else if errand.app.id != client.id { warn(Self.goes(to: errand.app.label)) }
    }

    /// Says why nothing came of a click: in the list, or beside the ball while that is closed.
    func warn(_ text: String) {
        if expanded { notice = text } else { bubble = Note(text) }
    }

    /// The last task is only kept long enough to be copied again.
    func forgetHanded(now: Date = Date()) {
        if let handed, now.timeIntervalSince(handed.at) > Self.keepsHanded { self.handed = nil }
    }

    /// For a draft that did not show up in the app. The list closes, so that the
    /// note has the place beside the ball to itself.
    func copyHanded() {
        guard let handed else { return }
        pasteboard.clearContents()
        guard pasteboard.setString(handed.task, forType: .string) else { return }
        handovers += 1
        expanded = false
        bubble = Note("已复制上一条任务，可以去粘贴了")
    }

    func show(_ client: Client, window: TargetWindow? = nil) { bring(client, window: window) }

    /// Brings the app forward and leaves every window where it is. Harness Desk is
    /// rarely the active app when a row is clicked, and macOS then refuses a direct
    /// activation request. Opening through Launch Services is still honored. With a
    /// link, that app is handed the link as it comes forward. `session` is the one
    /// the link names, for the history. `handing` hears how a hand-over went, even
    /// if another row was clicked in the meantime.
    func bring(_ client: Client, window: TargetWindow? = nil, link: URL? = nil, session: String? = nil,
               handing: ((Bool) -> Void)? = nil) {
        guard live, appIDs.contains(client.id) else { return }
        version += 1
        let ticket = version
        calls[ticket] = time()
        editing = false
        notice = nil
        opening = client.id
        let app = client.running
        if let app {
            if app.isHidden { app.unhide() }
            if access { Self.surface(app, preferred: window) }
        }
        let request = NSWorkspace.OpenConfiguration()
        request.activates = true
        request.addsToRecentItems = false
        let place = app?.bundleURL ?? client.url
        let finish: @Sendable (NSRunningApplication?, Error?) -> Void = { [weak self] opened, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.calls[ticket] = nil
                let failed = opened == nil || error != nil
                handing?(!failed)
                guard ticket == self.version else { return }
                self.opening = nil
                guard !failed else {
                    let failure = "打开失败，请检查应用是否还在原来的位置。"
                    self.notice = failure
                    // Only the open list shows the notice.
                    if !self.expanded { self.bubble = Note(failure) }
                    return
                }
                if handing == nil { self.note(.switched, client.id, session: session) }
                if self.running.insert(client.id).inserted { self.note(.appOpened, client.id) }
                self.expanded = false
            }
        }
        // About an app that is not there, macOS puts up a window of its own and may
        // answer only once that is closed. Harness Desk says it instead.
        guard FileManager.default.fileExists(atPath: place.path) else { return finish(nil, nil) }
        launch(place, link, request, finish)
    }

    /// A minimized window comes back only when the app has nothing else on screen,
    /// or when that window was asked for by name.
    private static func surface(_ app: NSRunningApplication, preferred: TargetWindow?) {
        let windows = TargetWindow.list(in: app)
        if let preferred, let match = windows.first(where: { CFEqual($0.element, preferred.element) }) {
            if match.minimized { match.setMinimized(false) }
            match.raise()
        } else if !windows.isEmpty, windows.allSatisfy(\.minimized) {
            (windows.first(where: \.main) ?? windows[0]).setMinimized(false)
        }
    }

    /// Window titles are read when the menu opens and are not kept.
    func chooseWindow(of client: Client) {
        guard access, let app = client.running else { show(client); return }
        let windows = TargetWindow.list(in: app)
        guard windows.count > 1 else { show(client, window: windows.first); return }
        let menu = NSMenu()
        for (n, win) in windows.enumerated() {
            let title = win.title
            let item = MenuAction.item(title.isEmpty ? "窗口 \(n + 1)" : String(title.prefix(65))) { [weak self] in
                self?.show(client, window: win)
            }
            if win.main { item.state = .on }
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    func add() {
        expanded = false
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath:"/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.message = "添加可切换的应用。未适配的 App 只能切换，没有任务提醒。"
        // The click that led here did not activate Harness Desk. Stay above the app in front.
        panel.level = .modalPanel
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] response in
            guard let self, response == .OK else { return }
            for url in panel.urls {
                guard let client = Client(url), !self.appIDs.contains(client.id) else { continue }
                self.clients.append(client)
                self.note(.appAdded, client.id)
            }
            self.persist()
            self.expanded = true
        }
    }
    func remove(_ client: Client) {
        read(client, byHand: false)
        clients.removeAll { $0.id == client.id }
        note(.appRemoved, client.id)
        // Leaving the list also takes back the leave to quit it, and what it was said to be for:
        // that could be neither seen nor changed any more.
        setRetires(client, false)
        setDuty("", for: client)
        if let source = client.source { resetHooks(source) }
        persist()
    }
    func finishDrag(id: String, commit: Bool) {
        defer { drag = nil }
        guard commit, let drag, drag.source != drag.destination,
              clients.indices.contains(drag.source), clients[drag.source].id == id,
              clients.indices.contains(drag.destination) else { return }
        clients = drag.applying(to: clients)
        saveOrder()
    }

    private func saveOrder() {
        preferences.set(clients.map { $0.url.path }, forKey: Self.storageKey)
    }

    private func persist() {
        saveOrder()
        token += 1
        onBadge?(summary)
        refresh()
    }

    func settings() {
        guard !accessGuide.open(for: clients.map(\.url)) else { return }
        notice = switch AccessibilityGuide.way {
        case .drop: "请在系统设置的「隐私与安全性」中打开「辅助功能」。"
        case .choose: "请打开系统设置的「隐私与安全」→「系统与App保护覆盖」，把 \(AccessibilityGuide.name(Bundle.main.bundleURL)) 加进去。"
        }
    }
}

/// A menu item does not retain its target, so each item carries its own closure.
final class MenuAction: NSObject {
    private let run: () -> Void
    private init(_ run: @escaping () -> Void) { self.run = run }
    @objc private func fire() { run() }

    static func item(_ title: String, _ run: @escaping () -> Void) -> NSMenuItem {
        let action = MenuAction(run)
        let item = NSMenuItem(title: title, action: #selector(fire), keyEquivalent: "")
        item.target = action
        item.representedObject = action
        return item
    }
}

// Each access to the non-Sendable reader is serialized through this queue.
// The usage history has a queue of its own in `UsageRecorder`.
private final class SignalWorker: @unchecked Sendable {
    let queue = DispatchQueue(label:"dev.smart.harnessdesk.signals",qos:.utility)
    let monitor: Monitor
    init(home: URL?) { monitor = home.map { Monitor(home: $0) } ?? Monitor() }
}
