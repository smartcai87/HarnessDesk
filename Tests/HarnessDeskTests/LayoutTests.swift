import AppKit
import SwiftUI
import XCTest
@testable import HarnessCore
@testable import HarnessDesk

/// The cards in the narrow list and beside the ball, laid out off screen. With
/// HARNESS_PREVIEWS naming a folder, pictures for a look by eye go there.
@MainActor
final class LayoutTests: XCTestCase {
    private var scene: Scene!
    private var desk: Desk { scene.desk }

    override func setUp() async throws {
        _ = NSApplication.shared
        scene = try Scene()
        desk.running = [try scene.id("Codex")]
        // The longest name there is, and a fourth app for the menu.
        desk.clients.append(try scene.app("Four", .deepSeek))
    }
    override func tearDown() async throws { scene.close(); scene = nil }

    private func card(_ app: String, _ rival: String? = nil, open: Bool = false, why: String?, state: Proposal.State = .waiting,
                      weighed: Bool = true, task: String? = nil) throws -> Proposal {
        Proposal(app: app.isEmpty ? "" : try scene.id(app), name: app, task: task ?? "把登录页的表单校验补上：邮箱格式、密码长度不少于 8 位，错误提示放在输入框下方。改完跑一遍测试。",
                 why: why, state: state, rival: try rival.map(scene.id), open: open, own: weighed, weighed: weighed)
    }

    private func cards() throws -> [(name: String, card: Proposal)] {
        [("pick", try card("Codex", "Claude Code", why: "把握 82%，其次 Claude Code 14%。Codex 空着，周额度已用 30%。")),
         ("pick-long", try card("Claude Code", "DeepSeek Harness", why: "和 DeepSeek Harness 差不多（48% 对 44%），DeepSeek Harness 正在做别的事，所以选了 Claude Code。看不出 Claude Code 忙不忙。")),
         ("spent", try card("Claude Code", "Codex", why: "最合适的是 Codex（78%），但它的周额度已用 97%，所以选了 Claude Code。Claude Code 空着。")),
         ("ask", try card("Codex", "Claude Code", open: true, why: "Codex 48%，Claude Code 44%，差不多，你来定。")),
         ("ask-long", try card("Claude Code", "DeepSeek Harness", open: true, why: "Claude Code 48%，DeepSeek Harness 44%，差不多，你来定。")),
         ("ask-many", try card("Codex", "DeepSeek Harness", open: true, why: "Codex 26%，DeepSeek Harness 25%，Claude Code 25%，Antigravity 24%，差不多，你来定。")),
         ("longest", try card("Claude Code", "DeepSeek Harness", why: "你说了不要交给 Antigravity。最合适的是 Codex（52%），但它的 5 小时额度已用 97%。剩下的 Claude Code 和 DeepSeek Harness 差不多，DeepSeek Harness 这次已经分到一件，所以选了 Claude Code。Claude Code 空着，周额度已用 62%。")),
         ("nobody", try card("", open: true, why: "这台 Mac 没有联网，你来定。")),
         ("choosing", try card("", why: nil, state: .choosing)),
         ("handed", try card("Codex", "Claude Code", why: "把握 82%，其次 Claude Code 14%。", state: .handed))]
    }

    func testCardsFitTheListAndTheNoteBesideTheBall() throws {
        let list = BallPlacement.listWidth - 34, note = BallPlacement.listWidth - 20
        // Three more tasks wait, so the note says so beside its title.
        desk.talk = [BrainTurn(mine: false, text: "", proposals: try cards().prefix(3).map(\.card))]
        for (name, card) in try cards() {
            let inList = NSHostingView(rootView: ProposalCard(desk: desk, proposal: card, compact: true).frame(width: list)).fittingSize
            XCTAssertEqual(inList.width, list, accuracy: 0.5, name)
            XCTAssertLessThan(inList.height, 200, name)
            let buttons = NSHostingView(rootView: ProposalButtons(desk: desk, proposal: card, menu: true).frame(width: list - 16)).fittingSize
            XCTAssertEqual(buttons.width, list - 16, accuracy: 0.5, name)
            guard card.state == .waiting else { continue }
            let beside = NSHostingView(rootView: OfferView(desk: desk, proposal: card)).fittingSize
            XCTAssertEqual(beside.width, note, accuracy: 0.5, name)
            XCTAssertLessThan(beside.height, 170, name)
        }
    }

    /// An app the user added may have any name. Its button gives way, and nothing else moves.
    func testANameWithoutEndStaysInItsPlace() throws {
        let room = CGSize(width: BallPlacement.listWidth - 34 - 16, height: 400)
        for name in ["Orbit", "GitHub Copilot – Your AI pair programmer for every project", "腾讯云代码助手 CodeBuddy – 智能编程助手 | 官网首页入口"] {
            let icon = desk.clients[0].icon, place = desk.clients[0].url
            desk.clients[2] = Client(id: "test.harness.long", name: name, url: place, icon: icon)
            for open in [false, true] {
                let one = Proposal(app: try scene.id("Codex"), name: "Codex", task: "改脚本", why: "把握 62%，其次 \(name) 30%。", rival: "test.harness.long",
                                   open: open, own: true, weighed: true)
                for menu in [true, false] {
                    let taken = NSHostingController(rootView: ProposalButtons(desk: desk, proposal: one, menu: menu)).sizeThatFits(in: room)
                    XCTAssertLessThanOrEqual(taken.width, room.width + 0.5, name)
                }
                let list = NSHostingController(rootView: ProposalCard(desk: desk, proposal: one, compact: true)).sizeThatFits(in: CGSize(width: room.width + 16, height: 900))
                XCTAssertLessThanOrEqual(list.width, room.width + 16.5, name)
            }
        }
    }

    /// It may have taken the place of a card that was just turned down. The second half of a double click is not for this one.
    func testACardBesideTheBallTakesNoClickAtFirst() async throws {
        let host = ClickThroughHosting(rootView: OfferView(desk: desk, proposal: try card("Codex", "Claude Code", why: "把握 82%，其次 Claude Code 14%。")))
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        /// Whether a click would find the button that turns the task down. Off screen it is the only one that is a view of its own.
        func takesClicks() -> Bool {
            stride(from: 2, to: host.bounds.width, by: 4).contains { x in
                stride(from: 2, to: host.bounds.height, by: 4).contains { host.hitTest(CGPoint(x: x, y: $0)) is NSButton }
            }
        }
        let begun = Date()
        XCTAssertFalse(takesClicks())
        let settled = await eventually { takesClicks() }
        XCTAssertTrue(settled)
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(begun), Desk.secondHalf)
        window.contentView = nil
    }

    /// What scrolls in the list at this height, from the top down: where it begins, and how much of it can be seen.
    /// The apps are always the last. Above them the cards scroll only where the height is not enough.
    private func scrollers(_ height: CGFloat) -> [(top: CGFloat, height: CGFloat)] {
        let host = NSHostingView(rootView: ListView(desk: desk))
        host.sizingOptions = [.intrinsicContentSize]
        host.frame = CGRect(x: 0, y: 0, width: BallPlacement.listWidth, height: height)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        func all(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return all(host).map { one in
            let place = one.convert(one.bounds, to: host)
            return (host.isFlipped ? place.minY : host.bounds.height - place.maxY, place.height)
        }
    }
    private var wanted: CGFloat { NSHostingView(rootView: ListView(desk: desk)).fittingSize.height }

    /// An answer in the open list: so many cards, and so many lines of Codex's words above them.
    private func answer(cards: Int, lines: Int, judged: Bool, task: String? = nil, state: Proposal.State = .waiting) throws {
        let words = "已经把任务整理好，建议交给 Codex，它现在空着，额度也够。你确认后会填进它的新会话，由你看过再发送。"
        var turn = BrainTurn(mine: false, text: String(String(repeating: words, count: 4).prefix(lines * 20)))
        turn.proposals = try (0..<cards).map { _ in
            try card("Codex", judged ? "Claude Code" : nil, why: judged ? "把握 82%，其次 Claude Code 14%。Codex 空着，周额度已用 30%。" : "Codex 空着",
                     state: state, weighed: judged, task: task)
        }
        desk.talk = [turn]
        desk.showing = turn.id
    }

    /// Nothing says that a card can be scrolled. At the height the list asks for, all of them are there whole, buttons and all.
    func testCardsAreWholeWhereThereIsRoom() throws {
        desk.engineState = .ready
        desk.access = true
        let known = desk.clients
        func look(_ what: String) throws {
            let found = scrollers(wanted), apps = CGFloat(desk.clients.count)
            XCTAssertEqual(found.count, 1, what)
            XCTAssertEqual(try XCTUnwrap(found.last).height, apps * (SidebarDrag.height + SidebarDrag.spacing) - SidebarDrag.spacing, accuracy: 0.5, what)
        }
        for apps in [2, 3, 4, 6, 9] {
            desk.clients = Array(known.prefix(apps))
            while desk.clients.count < apps { desk.clients.append(try scene.app("App \(desk.clients.count)", nil)) }
            for cards in 1...3 { for lines in [0, 1, 3, 7] { for judged in [false, true] {
                try answer(cards: cards, lines: lines, judged: judged)
                try look("\(apps) apps, \(cards) cards, \(lines) lines, judged \(judged)")
            } } }
            // The smallest cards there are.
            for state in [Proposal.State.waiting, .choosing, .handed] {
                try answer(cards: 1, lines: 0, judged: false, task: "改脚本", state: state)
                try look("\(apps) apps, one short card that is \(state)")
            }
        }
    }

    /// Three cards with a lot to say on a low display. They scroll, a few apps stay in reach, and nothing slips out at the top.
    func testManyCardsLeaveTheAppsTheirRoom() throws {
        let long = Decision.Trouble.limit(String(repeating: "You exceeded your current quota, please check your plan. ", count: 6)).text + "，你来定。"
        var turn = BrainTurn(mine: false, text: "整理成了三件事：补校验、加重试、写文档。你确认后会分别填进各自的新会话。")
        turn.proposals = try (0..<3).map { _ in try card("", open: true, why: long) }
        desk.talk = [turn]
        desk.showing = turn.id
        desk.engineState = .ready
        desk.access = true
        XCTAssertGreaterThan(try XCTUnwrap(scrollers(wanted).last).height, 4 * SidebarDrag.height)
        XCTAssertLessThan(wanted, 940, "a reason that goes on and on is cut in the list")
        let top = try XCTUnwrap(scrollers(784).first).top
        for low in [784.0, 640, 553] {
            let found = scrollers(low)
            XCTAssertEqual(found.count, 2, "\(low)")
            XCTAssertEqual(try XCTUnwrap(found.first).top, top, accuracy: 0.5, "\(low)")
            XCTAssertGreaterThan(try XCTUnwrap(found.first).height, 100, "one card can be read and answered, \(low)")
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(found.last).height, 3 * SidebarDrag.height, "\(low)")
            XCTAssertLessThanOrEqual(try XCTUnwrap(found.last).top + (try XCTUnwrap(found.last)).height, low, "\(low)")
        }
        // Everything at once, for which there is no room at all. The cards want an answer, so it is the apps that slip out at the bottom.
        desk.talk[0].text = String(repeating: "你确认后会分别填进各自的新会话。", count: 12)
        desk.talk[0].aside = "决策模型这次没用上：" + Decision.Trouble.limit(String(repeating: "You exceeded your current quota. ", count: 9)).text + "。"
        desk.inbox = true
        desk.pending = [Source.codex, .claude, .antigravity].map { Pending($0, session: "s", .result, since: Date()) }
        let found = scrollers(530)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(try XCTUnwrap(found.first).top, try XCTUnwrap(scrollers(784).first).top, accuracy: 0.5, "nothing is gone at the top")
        XCTAssertEqual(try XCTUnwrap(found.first).height, 72, accuracy: 0.5)
        XCTAssertLessThan(try XCTUnwrap(found.first).top + 72, 500, "the way to fold it all is below the cards")
    }

    /// What is being typed grows to four lines. The cards above make room for that, and the line at the bottom stays.
    func testALongTaskBeingTypedLeavesTheBottomLine() throws {
        desk.engineState = .ready
        desk.access = false
        while desk.clients.count < 5 { desk.clients.append(try scene.app("App \(desk.clients.count)", nil)) }
        try answer(cards: 3, lines: 1, judged: true)
        desk.task = ""
        func below(_ height: CGFloat) throws -> CGFloat {
            let apps = try XCTUnwrap(scrollers(height).last)
            return height - apps.top - apps.height
        }
        for low in [830.0, 784, 713] {
            desk.task = ""
            let line = try below(low)
            XCTAssertGreaterThan(line, 30, "\(low)")
            for lines in 1...4 {
                desk.task = String(repeating: "把登录页的表单校验补上，再跑一遍测试。", count: lines)
                XCTAssertEqual(try below(low), line, accuracy: 0.5, "\(low), \(lines) lines")
            }
        }
    }

    /// The steps for macOS 27.3 with every name there is, also where many apps are listed.
    func testTheGuideFitsNextToSystemSettings() async throws {
        var closed = 0
        for count in [0, 6, 40] {
            let apps = (0..<count).map { "应用 \($0)" }
            let guide = GuideSteps(icon: NSWorkspace.shared.icon(for: .applicationBundle), name: "Harness Desk Local", apps: apps) { closed += 1 }
            let size = NSHostingView(rootView: guide).fittingSize
            XCTAssertEqual(size.width, 360)
            XCTAssertLessThan(size.height, 300, "\(count)")
            let stage = Stage(guide, size: size)
            await stage.pause()
            for word in ["把 Harness Desk Local 加进", "「选取App…」→ Harness Desk Local →", "先点它左下角的「+」", "都选「始终」", "再点「完成」", "「覆盖系统保护」"] {
                XCTAssertTrue(stage.words.contains(word), word)
            }
            XCTAssertEqual(stage.words.contains("这些应用"), count > 0)
            if count == 6 { XCTAssertTrue(stage.words.contains(apps.joined(separator: "、"))) }
            await stage.click("关闭添加提示")
            stage.close()
        }
        XCTAssertEqual(closed, 3)
        XCTAssertEqual(AccessibilityGuide.name(URL(fileURLWithPath: "/Applications/Some App.app")), "Some App")
    }

    func testPictures() async throws {
        guard let path = ProcessInfo.processInfo.environment["HARNESS_PREVIEWS"] else { throw XCTSkip("no folder was named") }
        let folder = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func save<Content: View>(_ name: String, _ view: Content) async throws {
            let image = await renderPreview(view)
            try XCTUnwrap(image).write(to: folder.appendingPathComponent(name + ".png"))
        }
        let list = BallPlacement.listWidth - 34
        for scheme in [ColorScheme.dark, .light] {
            let mark = scheme == .dark ? "dark" : "light"
            func dress<Content: View>(_ view: Content) -> some View {
                view.padding(12).background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, scheme)
            }
            let all = try cards()
            try await save("cards-list-\(mark)", dress(VStack(alignment: .leading, spacing: 12) {
                ForEach(all, id: \.card.id) { ProposalCard(desk: self.desk, proposal: $0.card, compact: true).frame(width: list) }
            }))
            try await save("cards-window-\(mark)", dress(VStack(alignment: .leading, spacing: 12) {
                ForEach(all, id: \.card.id) { ProposalCard(desk: self.desk, proposal: $0.card).frame(width: 400) }
            }))
            try await save("cards-ball-\(mark)", dress(VStack(alignment: .leading, spacing: 12) {
                ForEach(all.filter { $0.card.state == .waiting }, id: \.card.id) { OfferView(desk: self.desk, proposal: $0.card) }
            }))
        }
        let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "dev.smart.HarnessDesk")
        let icon = installed.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSWorkspace.shared.icon(for: .applicationBundle)
        try await save("guide", GuideSteps(icon: icon, name: "Harness Desk", apps: ["ChatGPT", "Claude", "Antigravity", "DeepSeek Harness"]) {})
        desk.engineState = .ready
        var answer = BrainTurn(mine: false, text: "")
        answer.proposals = [try card("Codex", "Claude Code", why: "把握 82%，其次 Claude Code 14%。Codex 空着，周额度已用 30%。")]
        desk.talk = [BrainTurn(mine: true, text: "把登录页的表单校验补上"), answer]
        desk.showing = answer.id
        try await save("list", ListView(desk: desk))
        try await save("window", BrainView(desk: desk).frame(width: 540, height: 640))
        desk.setDuty("脚本、重构、补测试", for: try scene.client("Codex"))
        desk.clients[2].source = nil
        try await save("settings-keyed", BrainSettings(desk: desk).frame(width: 496).padding(12))
        desk.keyed = false
        desk.duties = [:]
        try await save("settings-no-key", BrainSettings(desk: desk).frame(width: 496).padding(12))
    }
}
