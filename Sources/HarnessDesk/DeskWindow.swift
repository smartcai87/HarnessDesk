import AppKit
import SwiftUI
import HarnessCore

/// Which part of the window is showing.
final class WindowTab: ObservableObject {
    enum Choice: String { case brain, inbox, butler }
    @Published var choice = Choice.brain
    /// What is being typed to the brain, and whether its settings are open. Here a look at another tab does not lose it.
    @Published var draft = ""
    @Published var unfolded = false
}

/// The one ordinary window: the whole conversation with the brain, the list of
/// what waits for the user, and the butler's limits, rests and seven days.
@MainActor
final class DeskWindow {
    private let desk: Desk
    /// Checks leave nothing in the preferences, the window's place included.
    private let remembers: Bool
    let tab = WindowTab()
    private(set) var window: NSWindow?
    /// The conversation is on screen and has the keyboard.
    var conversing: Bool { window?.isKeyWindow == true && tab.choice == .brain }

    init(desk: Desk, remembers: Bool = true) {
        self.desk = desk
        self.remembers = remembers
    }

    func show(_ choice: WindowTab.Choice) {
        tab.choice = choice
        if window == nil {
            let made = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 540, height: 640),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            made.title = "Harness Desk"
            made.isReleasedWhenClosed = false
            made.center()
            if remembers { made.setFrameAutosaveName("HarnessDeskButler") }
            // The conversation opens at its end, so the window has its size before.
            made.contentView = NSHostingView(rootView: WindowView(desk: desk, tab: tab))
            // A closed window goes on living, and with it a key half typed in the settings. Folded, they forget it.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: made, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.tab.unfolded = false }
            }
            window = made
        }
        if choice == .butler { desk.loadWeek() }
        // The click that led here did not make Harness Desk the active app.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct WindowView: View {
    @ObservedObject var desk: Desk
    @ObservedObject var tab: WindowTab

    var body: some View {
        VStack(spacing: 0) {
            Picker("内容", selection: $tab.choice) {
                Text("大脑").tag(WindowTab.Choice.brain)
                Text("待处理").tag(WindowTab.Choice.inbox)
                Text("管家").tag(WindowTab.Choice.butler)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().padding(.top, 10).padding(.bottom, 2)
            switch tab.choice {
            case .brain: BrainView(desk: desk, tab: tab)
            case .inbox: InboxView(desk: desk)
            case .butler: ButlerView(desk: desk)
            }
        }
        .onChange(of: tab.choice) { _, choice in if choice == .butler { desk.loadWeek() } }
    }
}
