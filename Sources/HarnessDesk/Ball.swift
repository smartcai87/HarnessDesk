import AppKit
import Combine
import SwiftUI
import HarnessCore

/// A click on any of these panels leaves the app in front in front. Only the open
/// list takes the keyboard, and it gives it back as soon as it closes.
final class FloatingPanel: NSPanel {
    var keyable = false
    var cancel: (() -> Void)?

    static func make(_ size: CGSize, keyable: Bool) -> FloatingPanel {
        let panel = FloatingPanel(contentRect: CGRect(origin: .zero, size: size),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.keyable = keyable
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        return panel
    }

    override var canBecomeKey: Bool { keyable }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { cancel?() }
    /// When a click last went through, on any of the panels.
    private static var clicked: TimeInterval = 0
    /// Whether the last press was the second half of a double click.
    private(set) static var again = false
    /// By the second half of a double click something else may be in that place. In a text it goes on meaning
    /// what it always does. The ball and the rows can still be held and dragged by it, but take it for no click.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            Self.again = event.clickCount > 1 && event.timestamp - Self.clicked < Desk.secondHalf
            if Self.again {
                let hit = contentView?.hitTest(event.locationInWindow)
                guard hit is NSText || hit is BallHandleView || hit is RowPressView else { return }
            } else { Self.clicked = event.timestamp }
        }
        super.sendEvent(event)
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancel?() } else { super.keyDown(with: event) }
    }
}

/// Owns the ball, the list and the notes beside it. None of them moves another app's window.
@MainActor
final class BallController: NSObject, NSWindowDelegate {
    private enum Keys {
        static let edge = "ballEdge", lift = "ballLift", screen = "ballScreen", hidden = "ballHidden"
    }
    private let desk: Desk
    private let preferences: UserDefaults
    let ball = FloatingPanel.make(BallPlacement.ball, keyable: false)
    let list = FloatingPanel.make(CGSize(width: BallPlacement.listWidth, height: 240), keyable: true)
    /// Says what just happened, or what has come to wait for the user. Of these
    /// the second kind can be clicked. Clicks pass through any other.
    let bubble = FloatingPanel.make(CGSize(width: 200, height: 34), keyable: false)
    /// Says that an app is about to be quit, with a button that stops it. It takes clicks at once.
    let warning = FloatingPanel.make(CGSize(width: 240, height: 40), keyable: false)
    /// A proposal of the brain's, while the list is closed. It takes clicks too.
    let offer = FloatingPanel.make(CGSize(width: 240, height: 70), keyable: false)
    private var offered: UUID?
    private var warned: Closing?
    private var fade: DispatchWorkItem?
    /// How long a note stays.
    private static let stay: TimeInterval = 6
    /// Where the pointer is. A check answers for itself.
    var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    /// Where the pointer was at the last look, and since when it has been there.
    private var rest = (at: CGPoint.zero, since: TimeInterval(0))
    private var placement: BallPlacement
    private var watching = Set<AnyCancellable>()
    private var screens: NSObjectProtocol?
    private let firstRun: Bool
    var menu: (() -> NSMenu?)?
    private(set) var hidden: Bool

    init(desk: Desk, preferences: UserDefaults = .standard) {
        self.desk = desk
        self.preferences = preferences
        firstRun = preferences.object(forKey: Keys.lift) == nil
        let edge = preferences.string(forKey: Keys.edge).flatMap(BallPlacement.Edge.init(rawValue:)) ?? .right
        placement = firstRun ? BallPlacement() : BallPlacement(edge: edge, lift: preferences.double(forKey: Keys.lift))
        hidden = preferences.bool(forKey: Keys.hidden)
        super.init()
        let handle = BallHandle(click: { [weak self] in self?.toggle() },
                                lift: { [weak self] in
                                    self?.desk.expanded = false
                                    self?.desk.bubble = nil
                                    self?.warning.orderOut(nil)
                                    self?.offer.orderOut(nil)
                                },
                                drop: { [weak self] in self?.settle() },
                                menu: { [weak self] in self?.menu?() })
        ball.contentView = ClickThroughHosting(rootView: BallView(desk: desk, handle: handle))
        let rows = ClickThroughHosting(rootView: ListView(desk: desk))
        // The list is sized here. Automatic limits would fight a short display.
        rows.sizingOptions = [.intrinsicContentSize]
        list.contentView = rows
        list.delegate = self
        list.cancel = { [weak self] in self?.desk.expanded = false }
        // The note comes up while another app is in front, and its tooltip says where a click leads.
        bubble.allowsToolTipsWhenApplicationIsInactive = true
        desk.$expanded.removeDuplicates().dropFirst()
            .sink { [weak self] open in self?.apply(open) }.store(in: &watching)
        desk.$bubble.dropFirst().sink { [weak self] note in self?.say(note) }.store(in: &watching)
        desk.$closing.removeDuplicates().dropFirst()
            .sink { [weak self] closing in self.map { $0.warn(closing, listOpen: $0.desk.expanded) } }.store(in: &watching)
        desk.$offer.removeDuplicates().dropFirst()
            .sink { [weak self] proposal in self.map { $0.suggest(proposal, listOpen: $0.desk.expanded) } }.store(in: &watching)
        // Rows, notices and the manage mode change the height. The badge changes the ball's outline.
        desk.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self else { return }
                if self.list.isVisible { self.fit() }
                self.ball.invalidateShadow()
            }.store(in: &watching)
        screens = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.place() } }
    }

    /// The first launch opens the list once so that the ball explains itself.
    func present() {
        if firstRun {
            // Pin the display now. The main display follows the keyboard and would let the ball wander.
            if let screen, let number = Self.number(of: screen) { preferences.set(number, forKey: Keys.screen) }
            save()
        }
        place()
        if firstRun, !hidden { desk.expanded = true }
    }

    func toggle() { desk.expanded.toggle() }

    /// From the Dock or the menu bar: bring the ball back if it was hidden, then open the list.
    func reveal() {
        setHidden(false)
        desk.expanded = true
    }

    func setHidden(_ flag: Bool) {
        if flag { desk.expanded = false }
        hidden = flag
        preferences.set(flag, forKey: Keys.hidden)
        place()
    }

    private var screen: NSScreen? {
        let saved = preferences.object(forKey: Keys.screen) as? Int
        // While that display is not connected, stay on the one the ball is on. The main display follows the keyboard.
        return NSScreen.screens.first { saved != nil && Self.number(of: $0) == saved }
            ?? (ball.isVisible ? ball.screen : nil) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private static func number(of screen: NSScreen) -> Int? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.intValue
    }

    private func place(animated: Bool = false) {
        // The note belongs to where the ball was.
        if bubble.isVisible { desk.bubble = nil }
        guard !hidden, let screen else {
            ball.orderOut(nil)
            // A proposal goes with the ball. The notice of an app about to be quit does not.
            warn(desk.closing, listOpen: desk.expanded)
            return
        }
        let frame = placement.frame(in: screen.visibleFrame)
        if ball.frame != frame {
            if animated {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.18
                    ball.animator().setFrame(frame, display: true)
                }
            } else { ball.setFrame(frame, display: true) }
        }
        if !ball.isVisible { ball.orderFrontRegardless() }
        if list.isVisible { fit() }
        warn(desk.closing, listOpen: desk.expanded)
    }

    private func fit() {
        guard let rows = list.contentView, let screen else { return }
        let frame = BallPlacement.list(beside: placement.frame(in: screen.visibleFrame),
                                       size: rows.fittingSize, in: screen.visibleFrame)
        if list.frame != frame {
            list.setFrame(frame, display: true)
            list.invalidateShadow()
        }
    }

    /// The notice for an app about to be quit, where the list opens. It stays
    /// until the app is quit or kept, and makes way while the list is open: the
    /// list says the same under its task row. It also waits for a note, which is
    /// gone in seconds. A hidden ball does not hide it, since no app is quit
    /// without a notice.
    private func warn(_ closing: Closing?, listOpen: Bool) {
        guard let closing, !listOpen, !bubble.isVisible, let screen else {
            warning.orderOut(nil)
            if closing == nil { warned = nil }
            suggest(desk.offer, listOpen: listOpen)
            return
        }
        offer.orderOut(nil)
        let line = ClickThroughHosting(rootView: ClosingView(desk: desk, closing: closing))
        line.sizingOptions = [.intrinsicContentSize]
        warning.setFrame(BallPlacement.note(beside: placement.frame(in: screen.visibleFrame),
                                            size: line.fittingSize, in: screen.visibleFrame), display: false)
        warning.contentView = line
        warning.invalidateShadow()
        warning.orderFrontRegardless()
        guard warned != closing else { return }
        warned = closing
        NSAccessibility.post(element: warning, notification: .announcementRequested,
                             userInfo: [.announcement: desk.closingText(closing), .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// A task the brain would hand over, where the list opens, with its two
    /// buttons. It makes way for the list, which shows the same, for a note, and
    /// for the notice of an app about to be quit.
    private func suggest(_ proposal: Proposal?, listOpen: Bool) {
        guard let proposal, !listOpen, !hidden, !bubble.isVisible, !warning.isVisible, let screen else {
            offer.orderOut(nil)
            if proposal == nil { offered = nil }
            return
        }
        let line = ClickThroughHosting(rootView: OfferView(desk: desk, proposal: proposal))
        line.sizingOptions = [.intrinsicContentSize]
        offer.setFrame(BallPlacement.note(beside: placement.frame(in: screen.visibleFrame),
                                          size: line.fittingSize, in: screen.visibleFrame), display: false)
        offer.contentView = line
        offer.invalidateShadow()
        offer.orderFrontRegardless()
        guard offered != proposal.id else { return }
        offered = proposal.id
        NSAccessibility.post(element: offer, notification: .announcementRequested,
                             userInfo: [.announcement: desk.asks(proposal) ? "大脑问：这件事交给谁？" : "大脑建议把任务交给 \(proposal.name)",
                                        .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// A line beside the ball, where the list opens. It leaves by itself, shown or
    /// not, and nothing takes its place before: a click meant for it would land on
    /// that. The notice of an app about to be quit and a proposal, which stay
    /// longer, make way for it and come back.
    private func say(_ note: Note?) {
        bubble.ignoresMouseEvents = true
        guard let note else {
            fade?.cancel()
            bubble.orderOut(nil)
            // The item may carry a request's command, which is not kept longer than needed.
            bubble.contentView = nil
            return
        }
        rest = (pointer(), ProcessInfo.processInfo.systemUptime)
        dismiss(after: Self.stay)
        guard !hidden, let screen else { bubble.orderOut(nil); return }
        warning.orderOut(nil)
        offer.orderOut(nil)
        let line = ClickThroughHosting(rootView: BubbleView(note: note, hint: note.item.map(desk.hint) ?? "",
                                                            open: { [weak self] in self?.follow($0) }))
        // Sized here, before the panel can squeeze the line into its old width.
        line.sizingOptions = [.intrinsicContentSize]
        bubble.setFrame(BallPlacement.note(beside: placement.frame(in: screen.visibleFrame),
                                           size: line.fittingSize, in: screen.visibleFrame), display: false)
        bubble.contentView = line
        bubble.invalidateShadow()
        bubble.orderFrontRegardless()
        if note.item != nil {
            // A click that was already on its way to something else still gets there.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.desk.bubble == note else { return }
                self.bubble.ignoresMouseEvents = false
            }
        }
        // It is gone in a few seconds, so a screen reader is told what it says.
        NSAccessibility.post(element: bubble, notification: .announcementRequested,
                             userInfo: [.announcement: note.text, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
    }

    /// Takes the note down after a while. If it can be clicked and the pointer has
    /// just come to it, it stays a little longer: the click would land on whatever
    /// is behind. A pointer that only lies there does not hold it.
    private func dismiss(after wait: TimeInterval, regardless: Bool = false) {
        fade?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let at = self.pointer(), now = ProcessInfo.processInfo.systemUptime
            if at != self.rest.at { self.rest = (at, now) }
            let held = self.bubble.isVisible && !self.bubble.ignoresMouseEvents && self.bubble.frame.contains(at)
                && now - self.rest.since < Self.stay
            if held, !regardless { self.dismiss(after: 1); return }
            self.desk.bubble = nil
            // What waited for the note to go follows it, and not the card that is to come back.
            self.desk.tendBrain()
            if !self.warning.isVisible { self.warn(self.desk.closing, listOpen: self.desk.expanded) }
        }
        fade = work
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    /// A click on the note leads to what it is about. The note stays for a moment
    /// to take the second half of a double click.
    private func follow(_ item: Pending) {
        desk.open(item)
        dismiss(after: 0.4, regardless: true)
    }

    private func apply(_ open: Bool) {
        guard open else {
            list.orderOut(nil)
            if desk.editing { desk.editing = false }
            // A note on what was just done in the list goes first. What makes way for it comes back after it.
            if !bubble.isVisible { warn(desk.closing, listOpen: false) }
            return
        }
        desk.bubble = nil
        warning.orderOut(nil)
        offer.orderOut(nil)
        // After "Hide Harness Desk" nothing of ours is on screen. Come back without taking focus.
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        if hidden { setHidden(false) }
        fit()
        list.orderFrontRegardless()
        list.makeKey()
    }

    private func settle() {
        let center = CGPoint(x: ball.frame.midX, y: ball.frame.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? ball.screen ?? screen
        else { return }
        placement = BallPlacement(dropped: ball.frame, in: screen.visibleFrame)
        if let number = Self.number(of: screen) { preferences.set(number, forKey: Keys.screen) }
        save()
        place(animated: true)
    }

    private func save() {
        preferences.set(placement.edge.rawValue, forKey: Keys.edge)
        preferences.set(Double(placement.lift), forKey: Keys.lift)
    }

    // Clicking another window, switching apps or changing desktops all take the keyboard away.
    func windowDidResignKey(_ notification: Notification) { desk.expanded = false }
}

/// Mouse handling for the ball: a click toggles the list, a drag moves the ball,
/// the secondary button opens the same menu as the menu bar icon.
struct BallHandle: NSViewRepresentable {
    let click: () -> Void
    let lift: () -> Void
    let drop: () -> Void
    let menu: () -> NSMenu?
    var details = ""

    func makeNSView(context: Context) -> BallHandleView { BallHandleView() }
    func updateNSView(_ view: BallHandleView, context: Context) {
        view.click = click
        view.lift = lift
        view.drop = drop
        view.menuSource = menu
        view.setAccessibilityValue(details)
        view.toolTip = details.isEmpty ? "Harness Desk" : "Harness Desk · " + details
    }
}

final class BallHandleView: NSView {
    var click: (() -> Void)?
    var lift: (() -> Void)?
    var drop: (() -> Void)?
    var menuSource: (() -> NSMenu?)?
    private var grip: CGPoint?
    private var start = CGPoint.zero
    private var moved = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Harness Desk 悬浮球")
    }
    required init?(coder: NSCoder) { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func accessibilityPerformPress() -> Bool { click?(); return true }
    override func menu(for event: NSEvent) -> NSMenu? { menuSource?() }

    // The window moves under the pointer, so measure on the screen, not inside the window.
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        if event.modifierFlags.contains(.control), let menu = menuSource?() {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        start = NSEvent.mouseLocation
        grip = CGPoint(x: start.x - window.frame.minX, y: start.y - window.frame.minY)
        moved = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let grip, let window else { return }
        let pointer = NSEvent.mouseLocation
        if !moved {
            guard hypot(pointer.x - start.x, pointer.y - start.y) > 4 else { return }
            moved = true
            lift?()
        }
        window.setFrameOrigin(CGPoint(x: pointer.x - grip.x, y: pointer.y - grip.y))
    }
    override func mouseUp(with event: NSEvent) {
        guard grip != nil else { return }
        grip = nil
        if moved { drop?() } else if !FloatingPanel.again { click?() }
    }
}
