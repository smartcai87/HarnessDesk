import AppKit
import SwiftUI
import HarnessCore

final class ClickThroughHosting<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let desk = Desk()
    private var window: NSWindow!
    private var status: NSStatusItem!
    private var dot: NSView!

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        installStatusItem()
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x:0,y:0,width:1366,height:800)
        let frame = screen.insetBy(dx: min(42,screen.width * 0.025),dy:min(34,screen.height * 0.035))
        let style: NSWindow.StyleMask = [.titled,.closable,.resizable,.miniaturizable,.fullSizeContentView]
        window = NSWindow(contentRect:frame,styleMask:style,backing:.buffered,defer:false)
        window.title = "Harness Desk"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.collectionBehavior = [.fullScreenNone,.moveToActiveSpace]
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width:min(1020,frame.width),height:min(630,frame.height))
        window.contentView = ClickThroughHosting(rootView:DeskView(desk:desk))
        window.setFrame(frame,display:false)
        window.setFrameAutosaveName("HarnessDeskWorkspace")
        window.delegate = self
        #if DEBUG
        if CommandLine.arguments.contains("--guide-smoke") {
            let guide = AccessibilityGuide()
            Task { await guide.renderCheck() }
            return
        }
        if CommandLine.arguments.contains("--sort-smoke") {
            bringForward()
            Task { await runSortSmoke(window) }
            return
        }
        #endif
        desk.host = window
        desk.onBadge = { [weak self] count in self?.updateBadge(count) }
        desk.start()
        bringForward()
        #if DEBUG
        if CommandLine.arguments.contains("--smoke") {
            Task { await runSmoke(desk) }
        }
        if CommandLine.arguments.contains("--render-check") {
            desk.access = false
            DispatchQueue.main.asyncAfter(deadline:.now()+0.7) { [self] in
                guard let view = window.contentView else { exit(2) }
                let rep = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:Int(view.bounds.width),
                    pixelsHigh:Int(view.bounds.height),bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,
                    isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
                view.cacheDisplay(in:view.bounds,to:rep)
                let url = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/preview.png")
                try! rep.representation(using:.png,properties:[:])!.write(to:url)
                print("render",view.bounds.size,"clients",desk.clients.count,"unread",desk.total,desk.reports.map { ($0.key.label, $0.value.available) })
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
            ("显示工作台",#selector(bringForward),"0"),("添加应用…",#selector(addApp),"n"),
            ("还原窗口",#selector(restore),"r"),("最小化",#selector(NSWindow.performMiniaturize(_:)),"m"),
            ("关闭工作台",#selector(NSWindow.performClose(_:)),"w")
        ] {
            let item = file.addItem(withTitle:title,action:action,keyEquivalent:key)
            if ["0","n","r"].contains(key) { item.target = self }
        }
        for menu in [appMenu,file] {
            let entry = NSMenuItem()
            entry.submenu = menu
            bar.addItem(entry)
        }
        NSApp.mainMenu = bar
    }

    private func installStatusItem() {
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        guard let button = status.button else { return }
        button.image = NSImage(systemSymbolName:"rectangle.split.2x1.fill",accessibilityDescription:"Harness Desk")
        button.target = self
        button.action = #selector(statusClick)
        button.sendAction(on:[.leftMouseUp,.rightMouseUp])
        dot = NSView(frame:NSRect(x:button.bounds.maxX - 8,y:button.bounds.maxY - 9,width:8,height:8))
        dot.autoresizingMask = [.minXMargin,.minYMargin]
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.layer?.backgroundColor = NSColor.systemRed.cgColor
        dot.layer?.borderColor = NSColor.windowBackgroundColor.cgColor
        dot.layer?.borderWidth = 1
        button.addSubview(dot)
        updateBadge(0)
    }

    private func updateBadge(_ n: Int) {
        NSApp.dockTile.badgeLabel = n > 0 ? String(n) : nil
        dot?.isHidden = n == 0
        status.button?.toolTip = n > 0 ? "Harness Desk · \(n) 个会话待查看" : "Harness Desk · 右键打开菜单"
    }
    @objc private func statusClick() {
        guard NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true else {
            bringForward()
            return
        }
        let menu = NSMenu()
        func add(_ title: String,_ action: Selector) {
            let item = menu.addItem(withTitle:title,action:action,keyEquivalent:"")
            item.target = self
        }
        add("显示工作台",#selector(bringForward))
        if desk.total > 0 { add("全部已读",#selector(clear)) }
        if desk.current != nil { add("还原窗口",#selector(restore)) }
        menu.addItem(.separator())
        add("辅助功能设置…",#selector(settings))
        add("退出 Harness Desk",#selector(quit))
        status.menu = menu
        status.button?.performClick(nil)
        status.menu = nil
    }
    @objc private func addApp() { bringForward(); desk.add() }
    @objc private func clear() { desk.read() }
    @objc private func restore() { desk.release() }
    @objc private func settings() { desk.settings() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func bringForward() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps:true)
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        desk.layoutSoon(raise:true)
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        bringForward()
        return true
    }
    func windowDidBecomeKey(_ notification:Notification) { desk.layoutSoon(raise:true) }
    func windowDidMove(_ notification:Notification) { desk.layoutSoon(raise:true) }
    func windowDidEndLiveResize(_ notification:Notification) { desk.layoutSoon(raise:true) }
    func windowDidResize(_ notification:Notification) { desk.layoutSoon(raise:true) }
    func windowWillMiniaturize(_ notification:Notification) { desk.suspend() }
    func windowDidDeminiaturize(_ notification:Notification) { desk.resume() }
    func applicationDidHide(_ notification:Notification) { desk.suspend() }
    func applicationDidUnhide(_ notification:Notification) { if window.isVisible { desk.resume() } }
    func windowWillClose(_ notification:Notification) { desk.release() }
    func applicationWillTerminate(_ notification:Notification) { desk.release() }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = Application()
    application.setActivationPolicy(.regular)
    application.delegate = delegate
    withExtendedLifetime(delegate) { application.run() }
}
