import AppKit
import SwiftUI
import ApplicationServices
import HarnessCore

/// A separate nonactivating panel. It needs neither AX access to System Settings
/// nor screen capture. Look only at window geometry while this guide is open.
@MainActor
final class AccessibilityGuide {
    private static let settingsID = "com.apple.systempreferences"
    /// The page has the same address either way, but another name since macOS 27.3.
    nonisolated static let way: GuideCourse.Way = if #available(macOS 27.3, *) { .choose } else { .drop }
    private var panel: NSPanel?
    private var timer: Timer?
    private var started = Date.distantPast
    private var dragging = false
    private var course = GuideCourse(way)

    /// What the Finder calls an app, and macOS where one is to be chosen.
    static func name(_ app: URL) -> String {
        let name = FileManager.default.displayName(atPath: app.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    /// `apps` are those Harness Desk needs access to.
    func open(for apps: [URL]) -> Bool {
        dismiss()
        guard Self.openSettings() else { return false }
        if !AXIsProcessTrusted() {
            present(for: Bundle.main.bundleURL, apps: apps.map(Self.name))
            update()
        }
        return true
    }

    private static func openSettings() -> Bool {
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility").map(NSWorkspace.shared.open) == true
    }

    private func present(for appURL: URL, apps: [String], way: GuideCourse.Way = way) {
        guard appURL.isFileURL, appURL.pathExtension.lowercased() == "app",
              FileManager.default.fileExists(atPath: appURL.path) else { return }
        let close: () -> Void = { [weak self] in self?.dismiss() }
        let content: NSView = switch way {
        case .drop: ClickThroughHosting(rootView: GuideBar(appURL: appURL, onDrag: { [weak self] in self?.dragging = $0 }, close: close))
        case .choose: ClickThroughHosting(rootView: GuideSteps(icon: NSWorkspace.shared.icon(forFile: appURL.path), name: Self.name(appURL),
                                                                apps: apps, close: close))
        }
        let bar = NSPanel(contentRect: CGRect(origin: .zero, size: content.fittingSize),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        bar.title = "Harness Desk · 辅助功能"
        bar.isReleasedWhenClosed = false
        bar.isFloatingPanel = true
        bar.level = .floating
        bar.hidesOnDeactivate = false
        bar.isMovable = false
        bar.isOpaque = false
        bar.backgroundColor = .clear
        bar.hasShadow = true
        bar.animationBehavior = .none
        bar.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        bar.contentView = content
        panel = bar
        started = Date()
        course = GuideCourse(way)
        let tick = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        timer = tick
        RunLoop.main.add(tick, forMode: .common)
    }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
        dragging = false
    }

    private func update() {
        guard let panel, !dragging else { return }
        let windows = Self.frontWindows()
        let settings: GuideCourse.Settings = windows != nil ? .front
            : NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsID).isEmpty ? .gone : .behind
        switch course.next(after: Date().timeIntervalSince(started), settings: settings, windows: windows ?? [], trusted: AXIsProcessTrusted()) {
        case .over: dismiss()
        // Never float over unrelated apps.
        case .away: panel.orderOut(nil)
        case .at(let window): place(panel, with: window)
        }
    }

    private func place(_ panel: NSPanel, with window: CGRect?) {
        func overlap(_ screen: NSScreen) -> CGFloat {
            let part = screen.frame.intersection(window ?? .null)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let screen = window == nil ? NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.screens.first
            : NSScreen.screens.max(by: { overlap($0) < overlap($1) }) else { return }
        let next = GuidePlacement.frame(panel.frame.size, under: window, beside: course.way == .choose, on: screen.visibleFrame)
        if panel.frame != next { panel.setFrame(next, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    /// The windows of System Settings while it is in front, from the front to the back, else nil. Only where they are and how large.
    private static func frontWindows() -> [CGRect]? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == settingsID else { return nil }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.compactMap { record in
            guard record[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  record[kCGWindowLayer as String] as? Int == 0,
                  let dict = record[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict),
                  // Not the suggestions under a search field.
                  bounds.width > 250, bounds.height > 150 else { return nil }
            return GuidePlacement.appKitFrame(bounds, primaryTop: top)
        }
    }
}

/// The button that puts the guide away.
private struct GuideClose: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.secondary)
                .frame(width: 26, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("关闭添加提示")
    }
}

private extension View {
    func guideCard() -> some View {
        background(.thickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false))
    }
}

/// What to do on macOS 27.3 and later. The second window macOS brings up is where it goes wrong: its list is empty,
/// its blue button is large, and pressed right away it takes back what was added.
struct GuideSteps: View {
    let icon: NSImage
    let name: String
    let apps: [String]
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(nsImage: icon).resizable().frame(width: 24, height: 24).accessibilityHidden(true)
                Text("把 \(name) 加进这个列表").font(.system(size: 14, weight: .semibold))
                Spacer(minLength: 0)
                GuideClose(action: close)
            }
            step(1, Text("点列表底部的「+」→「选取App…」→ \(name) →「添加」。已经有它的话，先选中它点「−」。"))
            step(2, Text("点「选取App」，会再弹出一个空列表。\(Text("先点它左下角的「+」").bold())，\(apps.isEmpty ? "加上要用的应用，都选「始终」。" : "加上这些应用，都选「始终」：")"),
                 apps.joined(separator: "、"))
            step(3, Text("加完再点「完成」。空着就点，等于没授权。"))
            Text("不想逐个加，第 2 步改点「覆盖系统保护」，再照提示确认。那样它能控制整台 Mac。")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 14).padding(.trailing, 12).padding(.top, 8).padding(.bottom, 13)
        .frame(width: 360)
        .guideCard()
    }

    private func step(_ number: Int, _ text: Text, _ names: String = "") -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("\(number)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                .frame(width: 17, height: 17).background(.blue, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                text
                if !names.isEmpty { Text(names).fontWeight(.medium).lineLimit(4) }
            }
            .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What to do on earlier systems.
private struct GuideBar: View {
    let appURL: URL
    let onDrag: (Bool) -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 11) {
            BundleIcon(appURL: appURL, onDrag: onDrag)
                .frame(width: 48, height: 48)
                .background(.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.blue.opacity(0.6),
                         style: StrokeStyle(lineWidth: 1, dash: [3,3])).allowsHitTesting(false))
                .help("按住图标，拖到「辅助功能」列表中")
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up").font(.system(size: 13, weight: .bold)).foregroundStyle(.blue)
                    Text("拖动图标到上方列表").font(.system(size: 14, weight: .semibold))
                }
                Text("添加 Harness Desk 后打开开关").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            GuideClose(action: close)
        }
        .padding(.horizontal, 12)
        .frame(width: 344, height: 68)
        .guideCard()
    }
}

private struct BundleIcon: NSViewRepresentable {
    let appURL: URL
    let onDrag: (Bool) -> Void
    func makeNSView(context: Context) -> BundleDragView {
        BundleDragView(url: appURL, onDrag: onDrag)
    }
    func updateNSView(_ view: BundleDragView, context: Context) {}
}

/// Export a Finder-compatible file URL. The icon is only the drag preview.
final class BundleDragView: NSView, NSDraggingSource {
    private let url: URL
    private let icon: NSImage
    private let onDrag: (Bool) -> Void
    private var origin: CGPoint?

    init(url: URL, onDrag: @escaping (Bool) -> Void) {
        self.url = url
        self.icon = NSWorkspace.shared.icon(forFile: url.path)
        self.onDrag = onDrag
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Harness Desk 应用图标，可拖入辅助功能列表")
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func draw(_ dirtyRect: NSRect) { icon.draw(in: bounds.insetBy(dx: 2, dy: 2)) }
    override func mouseDown(with event: NSEvent) { origin = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { origin = nil }
    override func mouseDragged(with event: NSEvent) {
        guard let origin, hypot(event.locationInWindow.x - origin.x, event.locationInWindow.y - origin.y) >= 3 else { return }
        self.origin = nil
        let item = makeDraggingItem()
        onDrag(true)
        let session = beginDraggingSession(with: [item], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = true
    }
    fileprivate func makeDraggingItem() -> NSDraggingItem {
        let item = NSDraggingItem(pasteboardWriter: url as NSURL)
        item.setDraggingFrame(bounds.insetBy(dx: 2, dy: 2), contents: icon)
        return item
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .link, .generic] : []
    }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        onDrag(false)
    }
}

#if DEBUG
extension AccessibilityGuide {
    /// A private pasteboard exercises the real drag writer without adding a privacy permission.
    func renderCheck() async {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let local = root.appendingPathComponent("dist/local/Harness Desk Local.app", isDirectory: true)
        guard let url = FileManager.default.fileExists(atPath: local.path) ? local
            : NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.smart.HarnessDesk") else { print("No Harness Desk.app to show"); exit(1) }
        func show(_ way: GuideCourse.Way, as picture: String) async -> (bar: NSPanel, content: NSView) {
            dismiss()
            present(for: url, apps: ["ChatGPT", "Claude", "Antigravity", "DeepSeek Harness"], way: way)
            timer?.invalidate()
            guard let bar = panel, let content = bar.contentView else { print("Missing panel"); exit(1) }
            bar.center()
            bar.orderFrontRegardless()
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !bar.isKeyWindow, content.bounds.size == content.fittingSize,
                  let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { print("Invalid panel"); exit(1) }
            content.cacheDisplay(in: content.bounds, to: image)
            try! image.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(".build/" + picture))
            return (bar, content)
        }
        let (bar, content) = await show(.drop, as: "guide.png")
        func findIcon(in parent: NSView) -> BundleDragView? {
            if let icon = parent as? BundleDragView { return icon }
            for sub in parent.subviews { if let found = findIcon(in: sub) { return found } }
            return nil
        }
        guard let icon = findIcon(in: content), icon.bounds.width > 36 else { print("Invalid icon"); exit(1) }
        let center = icon.convert(CGPoint(x: icon.bounds.midX, y: icon.bounds.midY), to: content)
        guard content.hitTest(center) === icon else { print("Drag target obscured"); exit(1) }
        let pasteboard = NSPasteboard.withUniqueName()
        guard let writer = icon.makeDraggingItem().item as? NSPasteboardWriting else { exit(1) }
        guard pasteboard.writeObjects([writer]),
              let file = pasteboard.string(forType: .fileURL), URL(string: file)?.path == url.path else {
            print("Missing .app file URL"); exit(1)
        }
        pasteboard.releaseGlobally()
        let steps = await show(.choose, as: "guide-steps.png").bar
        if CommandLine.arguments.contains("--preview-settings") {
            let bar = Self.way == .choose ? steps : await show(.drop, as: "guide.png").bar
            bar.orderOut(nil)
            guard Self.openSettings() else { exit(1) }
            var visible = false
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard let window = Self.frontWindows()?.first else { continue }
                place(bar, with: window)
                try? await Task.sleep(nanoseconds: 650_000_000)
                guard bar.isVisible, !bar.isKeyWindow, NSScreen.screens.contains(where: { $0.visibleFrame.contains(bar.frame) }),
                      Self.frontWindows() != nil else { exit(1) }
                print("PASS: Settings still active, panel visible at", bar.frame, "with the window at", window)
                visible = true
                break
            }
            guard visible else { print("Could not locate Settings window"); exit(1) }
        }
        dismiss()
        guard !bar.isVisible, !steps.isVisible, panel == nil, timer == nil else { exit(1) }
        print("PASS: nonactivating panels, icon hit test, file URL, dismissal")
        NSApp.terminate(nil)
    }
}
#endif
