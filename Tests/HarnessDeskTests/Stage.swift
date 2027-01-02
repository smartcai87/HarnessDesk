import AppKit
import SwiftUI
import XCTest
@testable import HarnessDesk

/// A real window with real views in it that nobody sees. It lies far outside of
/// every display and never has the keyboard, in a process that is never the
/// active one: nothing is taken from whoever sits at this Mac. What is in it is
/// found by the name VoiceOver reads out, and operated with events.
@MainActor
final class Stage {
    /// One element, as it is told to VoiceOver.
    struct Part {
        let role: NSAccessibility.Role?
        /// What it is called, or what it says.
        let name: String
        let value: String
        let enabled: Bool
        /// Within the window.
        let place: CGRect
        let element: NSAccessibilityProtocol
        var on: Bool { value == "1" }
    }

    let window: NSWindow
    private let host: NSView

    /// With `panel` it is a window of the same kind as the list beside the ball, only that it can never have the keyboard.
    init<Content: View>(_ content: Content, size: CGSize, panel: Bool = false) {
        _ = NSApplication.shared
        Self.listen(true)
        host = ClickThroughHosting(rootView: content.frame(width: size.width, height: size.height, alignment: .topLeading))
        host.frame.size = size
        window = panel ? FloatingPanel.make(size, keyable: false)
            : NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.setFrame(CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: size), display: false)
        window.orderFrontRegardless()
    }

    func close() {
        window.orderOut(nil)
        window.contentView = nil
        Self.listen(false)
    }

    /// The views only name what is in them while someone listens.
    private static func listen(_ on: Bool) {
        NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: NSNumber(value: on), with: "AXEnhancedUserInterface")
    }

    /// Everything there is, from the top down.
    var parts: [Part] {
        host.layoutSubtreeIfNeeded()
        var found = [Part]()
        func look(_ thing: Any) {
            // Views and elements alike answer to these names, though not every one to each of them.
            guard let one = thing as? NSObject, one.responds(to: NSSelectorFromString("accessibilityFrame")) else { return }
            func knows(_ name: String) -> Bool { one.responds(to: NSSelectorFromString(name)) }
            func ask(_ name: String) -> Any? { knows(name) ? one.perform(NSSelectorFromString(name))?.takeUnretainedValue() : nil }
            let element = unsafeBitCast(one, to: NSAccessibilityProtocol.self)
            let role = (ask("accessibilityRole") as? String).map(NSAccessibility.Role.init(rawValue:))
            let value = ask("accessibilityValue").map { "\($0)" } ?? ""
            func text(_ name: String) -> String? { ask(name).flatMap { ($0 as? NSAttributedString)?.string ?? $0 as? String } }
            // A field without a name of its own is read out by what stands in it while it is empty, a switch by the words beside it.
            let beside = (ask("accessibilityTitleUIElement") as? NSObject).flatMap {
                $0.responds(to: NSSelectorFromString("accessibilityValue")) ? $0.perform(NSSelectorFromString("accessibilityValue"))?.takeUnretainedValue() as? String : nil
            }
            let label = (["accessibilityTitle", "accessibilityLabel", "accessibilityPlaceholderValue"].map(text) + [beside]).compactMap { $0 }.first { !$0.isEmpty }
            if one !== host {
                found.append(Part(role: role, name: label ?? (role == .staticText ? value : ""), value: value,
                                  enabled: knows("isAccessibilityEnabled") && element.isAccessibilityEnabled(),
                                  place: window.convertFromScreen(element.accessibilityFrame()), element: element))
            }
            (ask("accessibilityChildren") as? [Any] ?? []).forEach(look)
        }
        look(host)
        return found
    }
    func part(_ name: String) -> Part? { parts.first { $0.name == name } }
    /// A click on it would go where it can be seen: within the window, and not scrolled out of its box.
    func inSight(_ name: String) -> Bool {
        guard let part = part(name) else { return false }
        var seen = host.bounds, next = parent(part.element)
        while let one = next, one !== host {
            if (one.responds(to: NSSelectorFromString("accessibilityRole")) ? one.perform(NSSelectorFromString("accessibilityRole"))?.takeUnretainedValue() as? String : nil)
                == NSAccessibility.Role.scrollArea.rawValue {
                seen = seen.intersection(window.convertFromScreen(unsafeBitCast(one, to: NSAccessibilityProtocol.self).accessibilityFrame()))
            }
            next = parent(one)
        }
        return seen.contains(CGPoint(x: part.place.midX, y: part.place.midY))
    }
    private func parent(_ thing: Any) -> NSObject? {
        guard let one = thing as? NSObject, one.responds(to: NSSelectorFromString("accessibilityParent")) else { return nil }
        return one.perform(NSSelectorFromString("accessibilityParent"))?.takeUnretainedValue() as? NSObject
    }
    /// Everything it says.
    var words: String { parts.filter { $0.role == .staticText }.map(\.value).joined(separator: "\n") }
    var controls: [Part] { parts.filter { [.button, .checkBox, .link, .menuButton, .popUpButton, .textField, .textArea].contains($0.role) } }

    /// Lets the views take note of what has happened.
    func pause(_ seconds: Double = 0.05) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    /// Waits until something of that name is there.
    func shows(_ name: String) async -> Bool { await eventually { self.part(name) != nil } }
    /// Waits until what has just come takes clicks, with something to spare for a slow Mac.
    func settle() async { await pause(Desk.secondHalf + 0.5) }

    /// Turns the wheel over the tallest box there is. SwiftUI is told that a hand began and ended it.
    func scroll(to y: CGFloat) async {
        guard let box = all(host).compactMap({ $0 as? NSScrollView }).max(by: { $0.frame.height < $1.frame.height }) else { return }
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: box)
        box.contentView.scroll(to: CGPoint(x: 0, y: y))
        box.reflectScrolledClipView(box.contentView)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: box)
        await pause()
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: box)
        await pause()
    }
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

    /// A click of the mouse in the middle of it, or several in a row.
    @discardableResult
    func click(_ name: String, times: Int = 1, file: StaticString = #filePath, line: UInt = #line) async -> Bool {
        guard let part = part(name) else { XCTFail("there is no “\(name)”", file: file, line: line); return false }
        await click(at: CGPoint(x: part.place.midX, y: part.place.midY), times: times)
        return true
    }

    func click(at point: CGPoint, times: Int = 1) async {
        for count in 1...times {
            press(point, count)
            await pause()
        }
    }

    private func press(_ point: CGPoint, _ count: Int) {
        // A control of AppKit's waits for the second half by itself, so it has to be there already.
        NSApp.postEvent(event(.leftMouseUp, point, count), atStart: false)
        window.sendEvent(event(.leftMouseDown, point, count))
        while let left = NSApp.nextEvent(matching: .leftMouseUp, until: nil, inMode: .default, dequeue: true) { window.sendEvent(left) }
    }
    private func event(_ type: NSEvent.EventType, _ point: CGPoint, _ count: Int) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: window.windowNumber, context: nil, eventNumber: count, clickCount: count, pressure: type == .leftMouseUp ? 0 : 1)!
    }

    /// The second press of a double click there, held until something has come of it. False when nothing does.
    func holdAfterAClick(at point: CGPoint, until done: () -> Bool) async -> Bool {
        press(point, 1)
        window.sendEvent(event(.leftMouseDown, point, 2))
        defer { window.sendEvent(event(.leftMouseUp, point, 2)) }
        return await eventually(1, done)
    }

    /// Where AppKit draws the menus, from the top down. The parts only tell where they take clicks.
    var drawnMenus: [CGFloat] { all(host).filter { $0 is NSPopUpButton }.map { $0.convert($0.bounds, to: nil).midY }.sorted(by: >) }

    /// What can be chosen in the menu of that name. It is filled as if it were about to open, and never does.
    func choices(_ name: String) -> [String] {
        let fill = NSSelectorFromString("popUpButtonCell:willShowMenu:")
        guard let place = part(name)?.place,
              let button = all(host).compactMap({ $0 as? NSPopUpButton }).first(where: { $0.convert($0.bounds, to: nil).intersects(place) }),
              let menu = button.menu, let filler = menu.delegate as? NSObject, filler.responds(to: fill) else { return [] }
        filler.perform(fill, with: button.cell, with: menu)
        return menu.items.map(\.title).filter { !$0.isEmpty }
    }

    /// What VoiceOver does when it is told to press it.
    @discardableResult
    func choose(_ name: String) async -> Bool {
        guard let part = part(name) else { return false }
        let done = part.element.accessibilityPerformPress()
        await pause()
        return done
    }

    private func field(_ name: String) -> NSView? {
        guard let place = part(name)?.place else { return nil }
        // Another one may lie in that very place, scrolled out of its box.
        return all(host).filter { ($0 as? NSTextField)?.isEditable == true || ($0 as? NSTextView)?.isEditable == true }
            .first { !$0.visibleRect.isEmpty && $0.convert($0.visibleRect, to: nil).insetBy(dx: -4, dy: -4).contains(CGPoint(x: place.midX, y: place.midY)) }
    }

    /// Types it where the caret is put by going to the field of that name.
    @discardableResult
    func type(_ text: String, into name: String, file: StaticString = #filePath, line: UInt = #line) async -> Bool {
        guard let field = field(name), window.makeFirstResponder(field), let caret = window.firstResponder as? NSTextView else {
            XCTFail("nothing can be typed into “\(name)”", file: file, line: line)
            return false
        }
        caret.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        await pause()
        return true
    }

    /// The Return key, where the caret is.
    func enter() async {
        (window.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await pause()
    }
}
