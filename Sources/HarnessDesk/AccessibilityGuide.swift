import AppKit
import SwiftUI
import ApplicationServices
import HarnessCore

/// A separate nonactivating panel. It needs neither AX access to System Settings
/// nor screen capture. Look only at window geometry while this guide is open.
@MainActor
final class AccessibilityGuide {
    private static let settingsID = "com.apple.systempreferences"
    private var panel: NSPanel?
    private var timer: Timer?
    private var started = Date.distantPast
    private var dragging = false
    private var attached = false

    func open() -> Bool {
        dismiss()
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
              NSWorkspace.shared.open(url) else { return false }
        if !AXIsProcessTrusted() {
            present(for: Bundle.main.bundleURL)
            updatePosition()
        }
        return true
    }

    private func present(for appURL: URL) {
        guard appURL.isFileURL, appURL.pathExtension.lowercased() == "app",
              FileManager.default.fileExists(atPath: appURL.path) else { return }
        let bar = NSPanel(contentRect: CGRect(origin: .zero, size: GuidePlacement.size),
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
        bar.contentView = ClickThroughHosting(rootView: GuideBar(
            appURL: appURL,
            onDrag: { [weak self] in self?.dragging = $0 },
            close: { [weak self] in self?.dismiss() }
        ))
        panel = bar
        started = Date()
        let tick = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updatePosition() }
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
        attached = false
    }

    private func updatePosition() {
        guard let panel, !dragging else { return }
        let elapsed = Date().timeIntervalSince(started)
        guard elapsed < 120, !AXIsProcessTrusted() else { dismiss(); return }
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == Self.settingsID else {
            // Give Settings time to launch; never float over unrelated apps.
            if panel.isVisible || elapsed > 10 { dismiss() }
            return
        }
        let screens = NSScreen.screens
        guard let primary = screens.first else { return }
        let settings = Self.windowBounds(pid: app.processIdentifier).map {
            GuidePlacement.appKitFrame($0, primaryTop: primary.frame.maxY)
        }
        if settings == nil {
            if attached { dismiss(); return }
            if elapsed < 1.2 { return }
        }
        let screen: NSScreen
        if let settings {
            attached = true
            func overlap(_ s: NSScreen) -> CGFloat {
                let part = s.frame.intersection(settings)
                return part.isNull ? 0 : part.width * part.height
            }
            screen = screens.max { overlap($0) < overlap($1) } ?? primary
        } else {
            screen = screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? primary
        }
        let next = GuidePlacement.frame(under: settings, on: screen.visibleFrame)
        if panel.frame != next { panel.setFrame(next, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    private static func windowBounds(pid: pid_t) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                     kCGNullWindowID) as? [[String: Any]] else { return nil }
        for record in list {
            guard record[kCGWindowOwnerPID as String] as? pid_t == pid,
                  record[kCGWindowLayer as String] as? Int == 0,
                  let dict = record[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dict),
                  bounds.width > 420, bounds.height > 300 else { continue }
            return bounds
        }
        return nil
    }
}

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
            Button(action: close) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.secondary)
                    .frame(width: 26, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("关闭添加提示")
        }
        .padding(.horizontal, 12)
        .frame(width: GuidePlacement.size.width, height: GuidePlacement.size.height)
        .background(.thickMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false))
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
        let url = root.appendingPathComponent("dist/local/Harness Desk Local.app", isDirectory: true)
        present(for: url)
        timer?.invalidate()
        guard let bar = panel, let content = bar.contentView else { print("Missing panel"); exit(1) }
        bar.center()
        bar.orderFrontRegardless()
        try? await Task.sleep(nanoseconds: 350_000_000)
        func findIcon(in parent: NSView) -> BundleDragView? {
            if let icon = parent as? BundleDragView { return icon }
            for sub in parent.subviews { if let found = findIcon(in: sub) { return found } }
            return nil
        }
        guard let icon = findIcon(in: content), icon.bounds.width > 36, !bar.isKeyWindow else {
            print("Invalid icon or panel focus"); exit(1)
        }
        let center = icon.convert(CGPoint(x: icon.bounds.midX, y: icon.bounds.midY), to: content)
        guard content.hitTest(center) === icon else { print("Drag target obscured"); exit(1) }
        let pasteboard = NSPasteboard.withUniqueName()
        guard let writer = icon.makeDraggingItem().item as? NSPasteboardWriting else { exit(1) }
        guard pasteboard.writeObjects([writer]),
              let file = pasteboard.string(forType: .fileURL), URL(string: file)?.path == url.path else {
            print("Missing .app file URL"); exit(1)
        }
        pasteboard.releaseGlobally()
        guard let image = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { exit(1) }
        content.cacheDisplay(in: content.bounds, to: image)
        try! image.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(".build/guide.png"))
        if CommandLine.arguments.contains("--preview-settings") {
            bar.orderOut(nil)
            guard let link = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
                  NSWorkspace.shared.open(link) else { exit(1) }
            var visible = false
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == Self.settingsID,
                      let bounds = Self.windowBounds(pid: app.processIdentifier), let primary = NSScreen.screens.first
                else { continue }
                let frame = GuidePlacement.appKitFrame(bounds, primaryTop: primary.frame.maxY)
                guard let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x:frame.midX, y:frame.midY)) }) else { continue }
                let target = GuidePlacement.frame(under: frame, on: screen.visibleFrame)
                bar.setFrame(target, display: true)
                bar.orderFrontRegardless()
                try? await Task.sleep(nanoseconds: 650_000_000)
                guard bar.isVisible, !bar.isKeyWindow, screen.visibleFrame.contains(bar.frame),
                      NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.settingsID else { exit(1) }
                print("PASS: Settings still active, panel visible, gap",frame.minY - bar.frame.maxY,
                      "center delta",bar.frame.midX - frame.midX)
                visible = true
                break
            }
            guard visible else { print("Could not locate Settings window"); exit(1) }
        }
        dismiss()
        guard !bar.isVisible && panel == nil && timer == nil else { exit(1) }
        print("PASS: nonactivating panel, icon hit test, file URL, dismissal")
        NSApp.terminate(nil)
    }
}
#endif
