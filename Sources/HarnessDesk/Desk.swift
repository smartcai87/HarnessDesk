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
    var source: Source? { Source(rawValue: id) }

    init?(_ url: URL) {
        guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
              id != Bundle.main.bundleIdentifier, id != "com.apple.finder",
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL" else { return nil }
        self.id = id
        self.url = url
        self.name = id == Source.codex.rawValue ? "ChatGPT / Codex" : url.deletingPathExtension().lastPathComponent
        self.icon = NSWorkspace.shared.icon(forFile: url.path)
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

@MainActor
final class Desk: ObservableObject {
    @Published var clients: [Client]
    @Published var selected: String?
    @Published private(set) var focusedID: String?
    @Published var access = AXIsProcessTrusted()
    @Published var notice: String?
    @Published var opening = false
    @Published var editing = false
    @Published var running = Set<String>()
    @Published var reports: [Source: Report] = [:]
    @Published var windowChoices: [TargetWindow] = []
    @Published var selectedWindow: Int?
    @Published var placed = false
    @Published var drag: SidebarDrag?
    var trackingRow = false
    weak var host: NSWindow?
    var onBadge: ((Report) -> Void)?
    private var hookBridge: HookBridge?
    private var version = 0
    private let manager = WindowManager()
    private let accessGuide = AccessibilityGuide()
    private let worker = SignalWorker()

    private var token = 0
    private var polling = false
    private var timer: Timer?
    private var focusChanges: AnyCancellable?
    private var deferredLayout: DispatchWorkItem?
    private let preferences: UserDefaults
    private static let storageKey = "managedApps"
    private var appIDs: Set<String> { Set(clients.map(\.id)) }
    var current: Client? { clients.first { $0.id == selected } }
    var summary: Report { Report.combined(clients.compactMap { $0.source.flatMap { reports[$0] } }) }
    var total: Int { summary.count }
    var stage: CGRect? {
        guard let host, let top = NSScreen.screens.first?.frame.maxY else { return nil }
        return Layout.stage(for:host.frame,primaryTop:top)
    }

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        if let paths = preferences.stringArray(forKey: Self.storageKey) {
            var ids = Set<String>()
            clients = paths.compactMap { Client(URL(fileURLWithPath:$0)) }
                .filter { ids.insert($0.id).inserted }
        } else { clients = Client.defaults }
    }

    func start() {
        focusChanges = NSWorkspace.shared.notificationCenter
            .publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.syncFocus() else { return }
                self.poll()
            }
        hookBridge = HookBridge { [weak self] event in
            guard let self, self.clients.contains(where: { $0.source == event.source }) else { return }
            let reader = self.worker
            let received = Date()
            reader.queue.async { reader.monitor.record(event, at: received) }
            self.poll()
        }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval:2.5,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        let granted = AXIsProcessTrusted()
        if granted != access {
            access = granted
            if granted { accessGuide.dismiss() }
            if granted, let current, host?.isVisible == true, !opening { show(current) }
        }
        let ids = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier)).intersection(appIDs)
        if ids != running { running = ids }
        if let selected, !ids.contains(selected), !opening { release() }
        if let app = current?.running, access, !opening, host?.isVisible == true, !NSApp.isHidden {
            let windows = TargetWindow.list(in:app)
            if windows.map(\.id) != windowChoices.map(\.id) { windowChoices = windows }
            if let old = selectedWindow, !windows.contains(where: { $0.id == old }) {
                placed = false
                selectedWindow = nil
                notice = "原窗口已关闭，点左侧应用重新打开。"
            }
        }
        poll()
    }

    func resetHooks(_ source: Source) {
        let reader = worker
        reader.queue.async { reader.monitor.resetLiveEvents(source) }
        token += 1
        poll()
    }

    // Sidebar selection survives Cmd-Tab. Only the actual foreground app is muted.
    @discardableResult
    private func syncFocus() -> Bool {
        updateFocus(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    func updateFocus(_ bundleID: String?, at date: Date = Date()) -> Bool {
        let id = bundleID.flatMap { appIDs.contains($0) ? $0 : nil }
        guard id != focusedID else { return false }
        focusedID = id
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
        let processes = Dictionary(uniqueKeysWithValues: clients.compactMap { client -> (Source, pid_t)? in
            guard let source = client.source, let app = client.running else { return nil }
            return (source, app.processIdentifier)
        })
        let inspect = access
        let reader = worker
        reader.queue.async { [weak self] in
            let result = Dictionary(uniqueKeysWithValues: sources.map { source -> (Source, Report) in
                var report = reader.monitor.poll(source)
                if let pid = processes[source] {
                    if inspect && source.rawValue != foreground {
                        report.observeControls(ControlProbe.activity(pid: pid))
                    }
                } else {
                    report.hideLiveActivity()
                    reader.monitor.resetLiveEvents(source)
                }
                return (source, report)
            })
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.polling = false
                // Focus can change while local files and accessibility controls are being read.
                self.syncFocus()
                guard snapshotToken == self.token else { self.poll(); return }
                if self.reports != result { self.reports = result; self.onBadge?(self.summary) }
            }
        }
    }

    func read(_ client: Client? = nil) {
        let sources = (client.map { [$0] } ?? clients).compactMap(\.source)
        token += 1
        for source in sources { reports[source]?.count = 0 }
        onBadge?(summary)
        let reader = worker
        reader.queue.async { sources.forEach { reader.monitor.clear($0) } }
    }

    func show(_ client: Client, window: TargetWindow? = nil) {
        guard host != nil, appIDs.contains(client.id) else { return }
        version += 1
        let ticket = version
        editing = false
        notice = nil
        opening = true
        selectedWindow = nil
        windowChoices = []
        selected = client.id
        placed = false
        host?.orderFront(nil)
        let request = NSWorkspace.OpenConfiguration()
        request.activates = true
        request.addsToRecentItems = false
        let activate: (NSRunningApplication) -> Void = { [weak self] app in
            guard let self, self.version == ticket else { return }
            self.manager.reveal(app)
            self.arrange(app,client:client,preferred:window,ticket:ticket,attempt:0)
        }
        if let app = client.running, !access || !TargetWindow.list(in: app).isEmpty {
            activate(app)
        } else {
            NSWorkspace.shared.openApplication(at:client.url,configuration:request) { [weak self] app, error in
                DispatchQueue.main.async {
                    guard let self, ticket == self.version else { return }
                    guard let app, error == nil else {
                        self.release()
                        self.notice = "打开失败，请检查应用是否还在原来的位置。"
                        return
                    }
                    activate(app)
                }
            }
        }
    }

    private func arrange(_ app: NSRunningApplication, client: Client, preferred: TargetWindow?,
                         ticket: Int, attempt: Int) {
        guard version == ticket, !app.isTerminated, let stage else {
            if version == ticket { release() }
            return
        }
        let windows = TargetWindow.list(in:app)
        let target = manager.choose(app,windows:windows,preferred:preferred)
        if access && target == nil && attempt < 24 {
            DispatchQueue.main.asyncAfter(deadline:.now() + 0.25) { [weak self] in
                self?.arrange(app,client:client,preferred:preferred,ticket:ticket,attempt:attempt+1)
            }
            return
        }
        opening = false
        running.insert(client.id)
        if access, target == nil {
            release()
            notice = "未找到可管理的窗口，请先在 \(client.name) 中打开主窗口。"
            return
        }
        manager.hideOthers(appIDs,except:client.id)
        if let target {
            windowChoices = windows
            selectedWindow = target.id
            place(target,app:app,rect:stage,raise:true)
            placed = true
        } else {
            notice = "当前仅能切换 App，授权后可自动排列。"
        }
        // A newly launched app may restore its saved size just after it first becomes visible.
        DispatchQueue.main.asyncAfter(deadline:.now()+0.78) { [weak self] in
            guard let self, self.version == ticket else { return }
            if app.isActive || NSApp.isActive { self.align(raise:true) }
        }
    }

    func layoutSoon(raise: Bool) {
        deferredLayout?.cancel()
        let ticket = version
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.version == ticket, self.host?.attachedSheet == nil,
                  self.host?.inLiveResize == false else { return }
            self.align(raise:raise)
        }
        deferredLayout = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:work)
    }

    func align(raise: Bool) {
        guard !trackingRow, !opening, access, let current, let app = current.running, let stage,
              host?.isVisible == true, host?.isMiniaturized == false, !NSApp.isHidden,
              let target = windowChoices.first(where: { $0.id == selectedWindow }) else { return }
        if raise && NSApp.isActive { manager.reveal(app) }
        place(target,app:app,rect:stage,raise:raise)
    }

    private func place(_ target: TargetWindow, app: NSRunningApplication, rect: CGRect, raise: Bool) {
        let ticket = version
        notice = manager.place(target,of:app,in:rect,raise:raise) { [weak self] message in
            guard let self, ticket == self.version, self.stage == rect else { return }
            self.notice = message
        }
    }

    func suspend() {
        guard selected != nil else { return }
        version += 1
        opening = false
        manager.hideOthers(appIDs,except:nil)
    }

    func resume() {
        if let current { show(current,window:windowChoices.first(where: { $0.id == selectedWindow })) }
    }

    func release() {
        version += 1
        deferredLayout?.cancel()
        manager.restore()
        selected = nil
        opening = false
        windowChoices = []
        selectedWindow = nil
        placed = false
        notice = nil
    }

    func add() {
        guard let host else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath:"/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.message = "添加可切换的应用。其他 App 仅支持窗口管理。"
        panel.beginSheetModal(for:host) { [weak self] response in
            guard let self, response == .OK else { return }
            for url in panel.urls {
                guard let client = Client(url), !self.appIDs.contains(client.id) else { continue }
                self.clients.append(client)
            }
            self.persist()
        }
    }
    func remove(_ client: Client) {
        if selected != nil { release() }
        read(client)
        clients.removeAll { $0.id == client.id }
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
        deferredLayout?.cancel()
        if !accessGuide.open() { notice = "请在系统设置的「隐私与安全性」中打开「辅助功能」。" }
    }
    func revealApp() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
}

// Each access to the non-Sendable reader is serialized through this queue.
private final class SignalWorker: @unchecked Sendable {
    let queue = DispatchQueue(label:"dev.smart.harnessdesk.signals",qos:.utility)
    let monitor = Monitor()
}
