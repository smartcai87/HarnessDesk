import AppKit
import SwiftUI
import HarnessCore

/// Handles the primary button only. Keep the SwiftUI button underneath for
/// keyboard access, VoiceOver and the existing context menu.
struct RowPress: NSViewRepresentable {
    let desk: Desk
    let id: String
    let click: () -> Void

    func makeNSView(context: Context) -> RowPressView { RowPressView() }
    func updateNSView(_ view: RowPressView, context: Context) {
        view.desk = desk
        view.id = id
        view.click = click
    }
    static func dismantleNSView(_ view: RowPressView, coordinator: ()) { view.cancel() }
}

final class RowPressView: NSView {
    weak var desk: Desk?
    var id = ""
    var click: (() -> Void)?
    private var start: CGPoint?
    private var startY: CGFloat = 0
    private var pointer = CGPoint.zero
    private var timer: Timer?
    private var keyMonitor: Any?
    private var lifted = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent else { return super.hitTest(point) }
        if event.type == .rightMouseDown || event.type == .rightMouseUp ||
            (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) { return nil }
        return super.hitTest(point)
    }

    // Use document coordinates so that the moving row never tracks its own offset.
    private var documentY: CGFloat {
        guard let doc = enclosingScrollView?.documentView else { return -pointer.y }
        let y = doc.convert(pointer, from: nil).y
        return doc.isFlipped ? y : -y
    }

    override func mouseDown(with event: NSEvent) {
        guard let desk, !desk.trackingRow else { return }
        start = event.locationInWindow
        pointer = event.locationInWindow
        startY = documentY
        desk.trackingRow = true
        NotificationCenter.default.addObserver(self, selector: #selector(cancel),
            name: NSWindow.didResignKeyNotification, object: window)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, event.keyCode == 53 else { return event }
            self.cancel()
            return nil
        }
        let hold = Timer(timeInterval: 0.30, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.lift() }
        }
        timer = hold
        RunLoop.main.add(hold, forMode: .common)
    }

    private func lift() {
        guard start != nil, desk != nil else { return }
        lifted = true
        NSCursor.closedHand.push()
        updatePreview()
        let scroll = Timer(timeInterval: 1.0/30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrollNearEdge() }
        }
        timer = scroll
        RunLoop.main.add(scroll, forMode: .common)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        pointer = event.locationInWindow
        if lifted { updatePreview() }
        else if hypot(pointer.x - start.x, pointer.y - start.y) > 8 { cancel() }
    }

    private func updatePreview() {
        guard let desk, let index = desk.clients.firstIndex(where: { $0.id == id }) else { cancel(); return }
        desk.drag = SidebarDrag(source: index, count: desk.clients.count, distance: documentY - startY)
    }

    private func scrollNearEdge() {
        guard lifted, let scroll = enclosingScrollView, let doc = scroll.documentView else { return }
        let clip = scroll.contentView
        guard doc.bounds.height > clip.bounds.height else { return }
        let p = clip.convert(pointer, from: nil)
        guard p.x >= clip.bounds.minX, p.x <= clip.bounds.maxX else { return }
        let delta: CGFloat
        if p.y < clip.bounds.minY + 24 { delta = -9 }
        else if p.y > clip.bounds.maxY - 24 { delta = 9 }
        else { return }
        let next = clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: delta))
        guard clip.bounds.origin != next.origin else { return }
        clip.scroll(to: next.origin)
        scroll.reflectScrolledClipView(clip)
        updatePreview()
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        pointer = event.locationInWindow
        let point = convert(pointer, from: nil)
        if lifted {
            updatePreview()
            finish(commit: point.x >= -24 && point.x <= bounds.width + 24, tap: false)
        } else {
            finish(commit: false, tap: bounds.contains(point))
        }
    }

    @objc func cancel() { finish(commit: false, tap: false) }

    private func finish(commit: Bool, tap: Bool) {
        guard start != nil else { return }
        start = nil
        timer?.invalidate()
        timer = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        desk?.trackingRow = false
        if lifted {
            NSCursor.pop()
            lifted = false
            withAnimation(.easeOut(duration: 0.16)) { desk?.finishDrag(id: id, commit: commit) }
        }
        if tap { click?() }
        else if window?.isKeyWindow == true { desk?.layoutSoon(raise: true) }
    }
}
