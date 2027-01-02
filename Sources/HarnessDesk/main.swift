import AppKit
import SwiftUI
import HarnessCore

final class ClickThroughHosting<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class Application: NSObject, NSApplicationDelegate {
    /// Checks drive this model too. None of them may reach the user's own history.
    private let desk = Desk(usage: Application.checking ? nil : UsageRecorder.standard,
                            rules: Application.checking ? nil : HookBridge.folder)
    private static var checking: Bool {
        #if DEBUG
        return CommandLine.arguments.dropFirst().contains { $0.hasSuffix("smoke") || $0 == "--render-check" }
        #else
        return false
        #endif
    }
    private var ball: BallController?
    private lazy var study = DeskWindow(desk: desk)
    private var status: NSStatusItem!
    private var dot: NSView!
    private var previousActivity: Activity?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        installStatusItem()
        #if DEBUG
        if CommandLine.arguments.contains("--guide-smoke") {
            let guide = AccessibilityGuide()
            Task { await guide.renderCheck() }
            return
        }
        if CommandLine.arguments.contains("--status-smoke") {
            Task { await runStatusSmoke() }
            return
        }
        if CommandLine.arguments.contains("--sort-smoke") {
            Task { await runSortSmoke() }
            return
        }
        if CommandLine.arguments.contains("--ball-smoke") {
            Task { await runBallSmoke() }
            return
        }
        if CommandLine.arguments.contains("--usage-smoke") {
            Task { await runUsageSmoke() }
            return
        }
        if CommandLine.arguments.contains("--handoff-smoke") {
            Task { await runHandoffSmoke() }
            return
        }
        if CommandLine.arguments.contains("--butler-smoke") {
            Task { await runButlerSmoke() }
            return
        }
        if CommandLine.arguments.contains("--brain-smoke") {
            Task { await runBrainSmoke() }
            return
        }
        if CommandLine.arguments.contains("--inbox-smoke") {
            Task { await runInboxSmoke() }
            return
        }
        #endif
        // The old main window is gone, and so is the frame it saved.
        UserDefaults.standard.removeObject(forKey: "NSWindow Frame HarnessDeskWorkspace")
        let ball = BallController(desk: desk)
        ball.menu = { [weak self] in self?.menu() }
        self.ball = ball
        desk.onBadge = { [weak self] summary in self?.updateBadge(summary) }
        desk.openButler = { [weak self] in self?.study.show(.butler) }
        desk.openBrain = { [weak self] in self?.study.show(.brain) }
        desk.openInbox = { [weak self] in self?.study.show(.inbox) }
        desk.studying = { [weak self] in self?.study.conversing == true }
        // Only the app itself may reach the real command line, the network and the keychain. Checks bring stand-ins,
        // unless one is asked for the real command line.
        if !Self.checking {
            desk.engine = CodexEngine()
            desk.judge = GoogleJudge()
            desk.keys = Keychain()
        }
        desk.live = true
        desk.start()
        ball.present()
        #if DEBUG
        if CommandLine.arguments.contains("--smoke") {
            Task { await runSmoke(desk) }
        }
        if CommandLine.arguments.contains("--render-check") {
            desk.access = false
            Task { [self] in
                try? await Task.sleep(nanoseconds:700_000_000)
                let url = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/preview.png")
                guard let image = await renderPreview(ListView(desk: desk)) else { exit(2) }
                try! image.write(to:url)
                print("render clients",desk.clients.count,"unread",desk.total,desk.reports.map { ($0.key.label, $0.value.available) })
                NSApp.terminate(nil)
            }
        }
        #endif
    }

    private func installMenu() {
        let bar = NSMenu()
        let appMenu = NSMenu(title:"Harness Desk")
        appMenu.addItem(withTitle:"关于 Harness Desk",action:#selector(NSApplication.orderFrontStandardAboutPanel(_:)),keyEquivalent:"")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"隐藏 Harness Desk",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(withTitle:"退出 Harness Desk",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let file = NSMenu(title:"窗口")
        for (title, action, key) in [
            ("显示悬浮球",#selector(bringForward),"0"),("添加应用…",#selector(addApp),"n")
        ] {
            file.addItem(withTitle:title,action:action,keyEquivalent:key).target = self
        }
        for menu in [appMenu,Self.editMenu(),file] {
            let entry = NSMenuItem()
            entry.submenu = menu
            bar.addItem(entry)
        }
        NSApp.mainMenu = bar
    }

    /// Without these entries no text field here knows ⌘V and its like. They go to whatever is being typed in.
    static func editMenu() -> NSMenu {
        let menu = NSMenu(title:"编辑")
        menu.addItem(withTitle:"撤销",action:Selector(("undo:")),keyEquivalent:"z")
        menu.addItem(withTitle:"重做",action:Selector(("redo:")),keyEquivalent:"Z")
        menu.addItem(.separator())
        menu.addItem(withTitle:"剪切",action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        menu.addItem(withTitle:"拷贝",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        menu.addItem(withTitle:"粘贴",action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        menu.addItem(withTitle:"全选",action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        return menu
    }

    private func installStatusItem() {
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        guard let button = status.button else { return }
        button.image = NSImage(systemSymbolName:Brand.symbol,accessibilityDescription:"Harness Desk")
        button.target = self
        button.action = #selector(statusClick)
        button.sendAction(on:[.leftMouseUp,.rightMouseUp])
        dot = NSView(frame:NSRect(x:button.bounds.maxX - 8,y:button.bounds.maxY - 9,width:8,height:8))
        dot.autoresizingMask = [.minXMargin,.minYMargin]
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.layer?.borderColor = NSColor.windowBackgroundColor.cgColor
        dot.layer?.borderWidth = 1
        button.addSubview(dot)
        updateBadge(Report())
    }

    func resetHooks(_ source: Source) { desk.resetHooks(source) }
    /// Whether the waiting list is on, and whether rules may answer requests, for the hooks dialog.
    var reading: (list: Bool, allows: Bool) { (desk.inbox, desk.book.allows) }

    private func updateBadge(_ report: Report) {
        NSApp.dockTile.badgeLabel = report.count > 0 ? String(report.count) : nil
        dot?.isHidden = report.activity == nil
        status.button?.toolTip = report.activity == nil ? "Harness Desk · 右键打开菜单" : "Harness Desk · " + report.details
        let kind = report.activity
        guard previousActivity != kind else { return }
        previousActivity = kind
        dot.layer?.removeAnimation(forKey: "attention")
        guard let kind else { return }
        dot.layer?.backgroundColor = kind.badgeColor.cgColor
        guard kind == .approval || kind == .processing,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = kind == .approval ? 0.38 : 0.58
        pulse.duration = kind == .approval ? 0.85 : 1.25
        pulse.autoreverses = true
        pulse.goOn()
        dot.layer?.add(pulse, forKey: "attention")
    }
    @objc private func statusClick() {
        guard NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true else {
            if ball?.hidden == true { bringForward() } else { ball?.toggle() }
            return
        }
        status.menu = menu()
        status.button?.performClick(nil)
        status.menu = nil
    }

    /// The menu bar icon and the ball open the same menu.
    private func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String,_ action: Selector) {
            let item = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
            item.target = self
        }
        for client in desk.clients {
            guard let source = client.source, let report = desk.reports[source], report.activity != nil else { continue }
            let item = NSMenuItem(title: "\(client.name) · \(report.details)", action: #selector(showClient(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = client.id
            menu.addItem(item)
        }
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        add(ball?.hidden == true ? "显示悬浮球" : "隐藏悬浮球",#selector(toggleBall))
        if desk.total > 0 { add("全部已读",#selector(clear)) }
        menu.addItem(.separator())
        for source in Source.allCases where source.adapter.hooks != nil {
            menu.addItem(MenuAction.item("\(source.label) 增强提醒…") { [weak self] in self?.configure(source) })
        }
        let thinker = MenuAction.item("大脑…") { [weak self] in self?.study.show(.brain) }
        thinker.state = desk.brain ? .on : .off
        menu.addItem(thinker)
        let keeper = MenuAction.item("管家…") { [weak self] in self?.study.show(.butler) }
        keeper.state = desk.butler ? .on : .off
        menu.addItem(keeper)
        let waiting = MenuAction.item("待处理…") { [weak self] in self?.study.show(.inbox) }
        waiting.state = desk.inbox ? .on : .off
        menu.addItem(waiting)
        let usage = MenuAction.item("使用记录…") { [weak self] in self?.desk.configureUsage() }
        usage.state = desk.recording ? .on : .off
        menu.addItem(usage)
        add("辅助功能设置…",#selector(settings))
        add("退出 Harness Desk",#selector(quit))
        return menu
    }
    @objc private func showClient(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let client = desk.clients.first(where: { $0.id == id }) else { return }
        desk.show(client)
    }
    @objc private func toggleBall() { ball?.setHidden(ball?.hidden == false) }
    @objc private func addApp() { desk.add() }
    @objc private func clear() { desk.read() }
    @objc private func settings() { desk.settings() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func bringForward() { ball?.reveal() }
    func applicationWillTerminate(_ notification: Notification) { desk.stop() }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        bringForward()
        return true
    }
}

if CommandLine.arguments.dropFirst().first == "--harness-desk-event" {
    if CommandLine.arguments.count == 3 { HookBridge.send(CommandLine.arguments[2]) }
    exit(0)
}

#if DEBUG
// A check runs this in place of the real command line.
if CommandLine.arguments.dropFirst().first == CodexStandIn.argument {
    CodexStandIn.run(Array(CommandLine.arguments.dropFirst(2)))
}
#endif

// The brain's command line starts this program again to serve Harness Desk's tools.
if CommandLine.arguments.dropFirst().first == ToolBridge.argument {
    ToolBridge.serve(Array(CommandLine.arguments.dropFirst()))
    exit(0)
}

MainActor.assumeIsolated {
    #if DEBUG
    Interrupted.app = NSWorkspace.shared.frontmostApplication
    #endif
    let application = NSApplication.shared
    let delegate = Application()
    application.setActivationPolicy(.regular)
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
