import AppKit
import SwiftUI
import XCTest
@testable import HarnessCore
@testable import HarnessDesk

/// The views of the decision model operated by hand, so to speak: with clicks and typing, in a window that nobody sees.
@MainActor
final class WindowTests: XCTestCase {
    private typealias Say = JudgeStandIn
    private var scene: Scene!
    private var stage: Stage!
    private var desk: Desk { scene.desk }
    private let master = "由决策模型挑应用（Google Gemini Decision 2）"
    /// Where a task is typed: in the list, and in the window.
    private let listLine = "告诉大脑要做什么…", windowLine = "对大脑说…"

    override func tearDown() async throws {
        stage?.close()
        scene?.close()
        stage = nil
        scene = nil
    }
    private func settings(_ key: String?, judges: Bool) throws {
        scene = try Scene(key: key, judges: judges)
        stage = Stage(BrainSettings(desk: scene.desk).padding(10), size: CGSize(width: 520, height: 1000))
    }

    func testTheKeyIsTypedTriedAndDeletedInTheSettings() async throws {
        try settings(nil, judges: false)
        XCTAssertEqual(stage.part(master)?.on, false)
        XCTAssertNil(stage.part("Gemini API 密钥"), "nothing is asked for before it is switched on")
        await stage.click(master)
        XCTAssertTrue(desk.judges)
        XCTAssertEqual(stage.part(master)?.on, true)
        XCTAssertEqual(stage.part("存进钥匙串")?.enabled, false)

        await stage.type(Scene.secret, into: "Gemini API 密钥")
        XCTAssertEqual(stage.part("存进钥匙串")?.enabled, true)
        XCTAssertFalse(stage.parts.contains { ($0.name + $0.value).contains(Scene.secret) }, "it is not shown, nor read out")
        await stage.click("存进钥匙串")
        let kept = await stage.shows("Gemini 密钥在这台 Mac 的钥匙串里")
        XCTAssertTrue(kept)
        XCTAssertEqual(scene.shelf.key, Scene.secret)
        XCTAssertNil(stage.part("Gemini API 密钥"))
        XCTAssertTrue(scene.judge.asked.isEmpty, "nothing is sent before the user says so")

        scene.judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.7, "Claude Code": 0.3])) }
        await stage.click("试一下")
        let tried = await eventually { self.stage.words.contains("能用，这次用了 100 个 token") }
        XCTAssertTrue(tried)
        XCTAssertEqual(scene.judge.asked.map(\.key), [Scene.secret])

        await stage.click("删除密钥")
        let gone = await stage.shows("Gemini API 密钥")
        XCTAssertTrue(gone)
        XCTAssertNil(scene.shelf.key)
        XCTAssertEqual(stage.part("存进钥匙串")?.enabled, false, "and the field is empty")
    }

    func testReturnPutsTheKeyAwayToo() async throws {
        try settings(nil, judges: true)
        await stage.type(Scene.secret, into: "Gemini API 密钥")
        await stage.enter()
        let kept = await stage.shows("Gemini 密钥在这台 Mac 的钥匙串里")
        XCTAssertTrue(kept)
        XCTAssertEqual(scene.shelf.key, Scene.secret)
    }

    func testEverythingHasANameAndCanBeSwitchedWithoutAMouse() async throws {
        try settings(Scene.secret, judges: true)
        for part in stage.controls { XCTAssertFalse(part.name.isEmpty, "\(part.role?.rawValue ?? "?") at \(part.place)") }
        await stage.choose(master)
        XCTAssertFalse(desk.judges)
        XCTAssertNotNil(stage.part("删除密钥"), "the key can still be deleted")
        XCTAssertNil(stage.part("试一下"))
    }

    /// The words below it get longer or shorter with it, and would move it if they were not all there from the beginning.
    func testTheSwitchStaysUnderThePointer() async throws {
        for butler in [false, true] {
            scene = try Scene(judges: false)
            desk.butler = butler
            stage = Stage(BrainSettings(desk: desk).padding(10), size: CGSize(width: 520, height: 1400))
            let place = try XCTUnwrap(stage.part(master)).place
            await stage.click(master)
            XCTAssertTrue(desk.judges)
            XCTAssertEqual(stage.part(master)?.place, place)
            stage.close()
            scene.close()
        }
    }

    func testTheSettingsSayThatThereAreNoApps() async throws {
        try settings(nil, judges: false)
        desk.clients = []
        await stage.pause()
        XCTAssertTrue(stage.words.contains("列表里还没有应用"))
    }

    /// Neither what was typed nor the keychain will do at first.
    func testAKeyThatIsNotTakenAtOnce() async throws {
        try settings(nil, judges: true)
        let field = "Gemini API 密钥", store = "存进钥匙串", busy = "正在处理…"
        await stage.type("made-up", into: field)
        await stage.click(store)
        XCTAssertTrue(stage.words.contains("这不像一个密钥"))
        await stage.type(Scene.secret, into: field)
        XCTAssertFalse(stage.words.contains("这不像一个密钥"), "that was said of the other one")

        scene.shelf.refuse("没有得到允许")
        await stage.click(store)
        let refused = await eventually { self.stage.words.contains("没有存进钥匙串：没有得到允许") }
        XCTAssertTrue(refused)
        scene.shelf.refuse(nil)
        // What was typed is still there. This time macOS takes a while.
        scene.shelf.shut()
        await stage.click(store)
        XCTAssertNotNil(stage.part(busy))
        await stage.click(master)
        await stage.click(master)
        XCTAssertNotNil(stage.part(busy), "it still is, whatever was switched meanwhile")
        scene.shelf.open()
        let kept = await stage.shows("Gemini 密钥在这台 Mac 的钥匙串里")
        XCTAssertTrue(kept)
        XCTAssertEqual(scene.shelf.key, Scene.secret)
        XCTAssertNil(desk.trial)
    }

    // MARK: The window

    private func window(_ size: CGSize = CGSize(width: 540, height: 640)) throws {
        if scene == nil { scene = try Scene() }
        stage = Stage(WindowView(desk: desk, tab: WindowTab()), size: size)
    }

    /// The way to the switch and the key. The words open it as well as the triangle beside them.
    func testTheSettingsOpenByTheirNameAndByTheTriangle() async throws {
        try window()
        func open() -> Bool { stage.part(master) != nil }
        XCTAssertFalse(open())
        await stage.click("设置与说明")
        XCTAssertTrue(open())
        await stage.click("设置与说明")
        XCTAssertFalse(open())
        let words = try XCTUnwrap(stage.part("设置与说明")).place
        await stage.click(at: CGPoint(x: words.minX + 26, y: words.midY))
        XCTAssertTrue(open(), "the triangle")
        await stage.choose("设置与说明")
        XCTAssertFalse(open(), "VoiceOver")
    }

    func testFoldedSettingsForgetAWrongKey() async throws {
        scene = try Scene(key: nil, judges: true)
        try window(CGSize(width: 540, height: 900))
        await stage.click("设置与说明")
        await stage.type("made-up", into: "Gemini API 密钥")
        await stage.click("存进钥匙串")
        XCTAssertTrue(stage.words.contains("这不像一个密钥"))
        for _ in 1...2 { await stage.click("设置与说明") }
        XCTAssertEqual(stage.part("Gemini API 密钥")?.value, "")
        XCTAssertFalse(stage.words.contains("这不像一个密钥"))
    }

    /// The lowest it gets, with the settings open: they take what is left, and nothing else goes.
    func testALowWindowKeepsTheTabsTheSwitchAndTheLine() async throws {
        try window(CGSize(width: 480, height: 396))
        await stage.click("设置与说明")
        XCTAssertNotNil(stage.part(master))
        for name in ["待处理", "大脑", "设置与说明", windowLine] { XCTAssertTrue(stage.inSight(name), name) }
    }

    func testALookAtAnotherTabLosesNothing() async throws {
        try window()
        await stage.click("设置与说明")
        await stage.type("把登录页的", into: windowLine)
        await stage.click("待处理")
        XCTAssertNil(stage.part(windowLine))
        await stage.click("大脑")
        XCTAssertEqual(stage.part(windowLine)?.value, "把登录页的")
        XCTAssertNotNil(stage.part(master), "the settings are open as before")
        XCTAssertNil(stage.window.firstResponder as? NSTextView, "going to the line would select it all, and the next letter take its place")
    }

    func testWhatComesOfATaskIsInSightThoughTheSettingsWereOpen() async throws {
        try window()
        await stage.click("设置与说明")
        scene.judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        await stage.type("改脚本", into: windowLine)
        await stage.enter()
        await scene.settle()
        await stage.pause()
        for name in ["交给 Codex", "交过去"] { XCTAssertTrue(stage.inSight(name), name) }
    }

    // MARK: Cards

    private func list() throws {
        scene = try Scene()
        stage = Stage(ListView(desk: scene.desk), size: CGSize(width: BallPlacement.listWidth, height: 700), panel: true)
        desk.expanded = true
    }
    private func say(_ words: String, _ odds: [String: Double] = ["Codex": 0.8, "Claude Code": 0.2]) async {
        scene.judge.reply = { .success(Say.answers($0.input.contains("几件") ? .several : .task, odds)) }
        await stage.type(words, into: listLine)
        await stage.enter()
        await scene.settle()
        // The first half second belongs to whatever was there before.
        await stage.settle()
    }

    func testATaskTypedInTheListGoesOverWithAClick() async throws {
        try list()
        await say("改脚本", ["Codex": 0.8, "Claude Code": 0.2])
        XCTAssertEqual(scene.judge.asked.map(\.input), ["【用户这次说的话】\n改脚本"])
        XCTAssertTrue(stage.words.contains("把握 80%，其次 Claude Code 20%。Codex 还没打开。"))
        XCTAssertEqual(stage.part(listLine)?.value, "", "the line is free for the next one")
        await stage.click("交过去")
        XCTAssertEqual(scene.opened.map(\.app), ["One"])
        XCTAssertEqual(desk.pasteboard.string(forType: .string), "改脚本")
        XCTAssertEqual(scene.card?.state, .handed)
    }

    func testTheAppThatCameSecondHasItsOwnButton() async throws {
        try list()
        await say("改脚本", ["Codex": 0.8, "Claude Code": 0.2])
        await stage.click("给 Claude Code")
        XCTAssertEqual(scene.opened.map(\.app), ["Two"])
        XCTAssertEqual(scene.card?.name, "Claude Code")
    }

    func testAQuestionIsAnsweredWithTheAppsOwnButton() async throws {
        try list()
        await say("写说明", ["Codex": 0.45, "Claude Code": 0.42, "Antigravity": 0.13])
        XCTAssertNotNil(stage.part("交给谁？"))
        XCTAssertNil(stage.part("交过去"))
        await stage.click("给 Codex")
        XCTAssertEqual(scene.opened.map(\.app), ["One"])
    }

    func testATaskIsTurnedDownWithAClick() async throws {
        try list()
        await say("改脚本", ["Codex": 0.8, "Claude Code": 0.2])
        await stage.click("不用了")
        XCTAssertEqual(scene.card?.state, .dropped)
        XCTAssertNil(scene.card?.why)
        XCTAssertNil(stage.part("交过去"))
        XCTAssertTrue(scene.opened.isEmpty)
    }

    /// What arrives pushes everything below the list's task line down, and in the window what stands above it up.
    /// A click just then was for something else. 停止 does not move.
    func testAClickRightAfterAnArrivalGoesNowhere() async throws {
        for line in [listLine, windowLine] {
            try list()
            if line == windowLine { stage.close(); try window() }
            var turn: TalkerStandIn.Turn?
            scene.talker.work = { turn = $0 }
            scene.judge.reply = { .success(Say.answers($0.input.contains("几件") ? .several : .task, ["Codex": 0.8, "Claude Code": 0.2])) }
            await stage.type("几件事", into: line)
            await stage.enter()
            _ = await eventually { turn != nil }
            await stage.pause(Desk.secondHalf)
            for (count, task) in ["做页面", "做接口"].enumerated() {
                let came = Date()
                _ = turn?.call("desk_dispatch", ["task": task])
                let there = await eventually { self.desk.waiting.count == count + 1 }
                XCTAssertTrue(there)
                await stage.pause()
                await stage.click("交过去")
                if line == listLine { await stage.click("One、未打开") }
                try XCTSkipIf(Date().timeIntervalSince(came) >= Desk.secondHalf, "too slow to click in time")
                XCTAssertTrue(scene.opened.isEmpty, task)
            }
            await stage.click("停止")
            await scene.settle()
            XCTAssertEqual(desk.talk.last?.text, "已停止。")
            stage.close()
            scene.close()
        }
    }

    /// By the second half of a double click something else is in that place.
    func testADoubleClickDoesWhatAClickDoes() async throws {
        try list()
        scene.talker.work = { turn in
            for task in ["做页面", "做接口"] { _ = turn.call("desk_dispatch", ["task": task]) }
            turn.done(.success(BrainAnswer(text: "两件。")))
        }
        await say("几件事")
        await stage.click("不用了", times: 2)
        XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.dropped, .waiting])
        await stage.settle()
        await stage.click("收起", times: 2)
        XCTAssertNil(desk.shown)
        XCTAssertTrue(scene.opened.isEmpty)
        await stage.click("管理", times: 2)
        XCTAssertTrue(desk.editing)
        // In a text it goes on meaning what it always does.
        await stage.type("one", into: listLine)
        let word = try XCTUnwrap(stage.part(listLine)).place
        await stage.click(at: CGPoint(x: word.minX + 8, y: word.midY), times: 2)
        XCTAssertEqual((stage.window.firstResponder as? NSTextView)?.selectedRange().length, 3)
    }

    /// It is no second click, but it may be held to sort the rows. The ball can be dragged in the same way.
    func testTheSecondHalfOfADoubleClickCanBeHeld() async throws {
        try list()
        let row = try XCTUnwrap(stage.part("One、未打开")).place
        let lifted = await stage.holdAfterAClick(at: CGPoint(x: row.midX, y: row.midY)) { self.desk.drag != nil }
        XCTAssertTrue(lifted)
        XCTAssertEqual(scene.opened.map(\.app), ["One"])
        await stage.settle()
        await stage.click("Two、未打开", times: 2)
        XCTAssertEqual(scene.opened.map(\.app), ["One", "Two"])

        stage.close()
        var clicks = 0
        stage = Stage(BallView(desk: desk, handle: BallHandle(click: { clicks += 1 }, lift: {}, drop: {}, menu: { nil })), size: BallPlacement.ball, panel: true)
        await stage.settle()
        await stage.click(at: CGPoint(x: BallPlacement.ball.width / 2, y: BallPlacement.ball.height / 2), times: 2)
        XCTAssertEqual(clicks, 1)
    }

    /// Return came too soon, or there was no answer. What was typed next is not touched.
    func testWordsThatNothingCameOfAreBackInTheLine() async throws {
        try list()
        for (typed, back) in [("", "把登录页的表单校验补上，"), ("写说明", "写说明")] {
            scene.judge.reply = { _ in nil }
            await stage.type("把登录页的表单校验补上，", into: listLine)
            await stage.enter()
            if !typed.isEmpty { await stage.type(typed, into: listLine) }
            await stage.pause(Desk.secondHalf)
            await stage.click("停止")
            await scene.settle()
            await stage.pause(Desk.secondHalf)
            XCTAssertEqual(stage.part(listLine)?.value, back)
        }
    }

    /// Codex may take minutes, and the next click elsewhere closes the list. Words that were said in the window,
    /// or a line that is for an app by now, are something else.
    func testTheWordsAreBackThoughTheListWasClosedMeanwhile() async throws {
        for (typed, aimed, open, back) in [(true, false, false, "谁空着"), (false, false, true, ""), (true, true, true, "")] {
            try list()
            desk.setJudges(false)
            var turn: TalkerStandIn.Turn?
            scene.talker.work = { turn = $0 }
            if typed {
                await stage.type("谁空着", into: listLine)
                await stage.enter()
            } else { desk.ask("谁空着") }
            _ = await eventually { turn != nil }
            desk.expanded = open
            if aimed { desk.aim(at: try scene.client("Claude Code")) }
            turn?.done(.failure(.timedOut))
            await scene.settle()
            XCTAssertEqual(desk.task, back)
            stage.close()
            scene.close()
        }
    }

    /// The link takes no more than a certain length. Whatever is longer is copied. The blank space around a task does not go over, so it does not count.
    func testTheButtonAndTheMenuSayWhatBecomesOfALongTask() async throws {
        try list()
        desk.draftLink = { $0.label == "Antigravity" ? nil : DraftLink("made-up://new", field: "prompt") }
        desk.aim(at: try scene.client("Codex"))
        for (length, blank, fills) in [(40, "", true), (4000, "", true), (4001, "", false), (4000, "\n  \n", true), (0, "", true)] {
            desk.task = blank + String(repeating: "长", count: length) + blank
            await stage.pause()
            XCTAssertNotNil(stage.part(fills ? "填入新会话" : "复制并切换"), "\(length)")
            let way = fills ? "填入新会话" : "复制后粘贴"
            XCTAssertEqual(stage.choices("交给 Codex"), ["大脑 · 由它挑应用", "Codex · " + way, "Claude Code · " + way, "Antigravity · 复制后粘贴"], "\(length)")
        }
    }

    func testTheListTellsOfTasksThatStillWait() async throws {
        try list()
        await say("改脚本")
        await say("写说明")
        XCTAssertNotNil(stage.part("完整对话（另有 1 条在等你）"))
        await stage.click("收起")
        XCTAssertNotNil(stage.part("完整对话（有 2 条在等你）"))
    }

    /// A plain task goes without it.
    func testAMissingCommandLineIsNoAlarmWhileTheDecisionModelPicks() async throws {
        try list()
        func alarm() async -> Bool { await stage.pause(); return stage.words.contains("codex") || stage.words.contains("核对") }
        for (state, judged, alone) in [(EngineState.missing, false, true), (.unchecked, false, true), (.refused("它多了一个工具。"), true, true), (.ready, false, false)] {
            desk.engineState = state
            desk.setJudges(true)
            let first = await alarm()
            desk.setJudges(false)
            let second = await alarm()
            XCTAssertEqual([first, second], [judged, alone], "\(state)")
        }
    }

    func testACardOnItsWaySaysWhereTo() async throws {
        try list()
        desk.launch = { _, _, _, _ in }
        await say("改脚本")
        await stage.click("给 Claude Code")
        XCTAssertNotNil(stage.part("正在交给 Claude Code…"))
        XCTAssertNil(stage.part("交给 Codex"))
    }

    /// The first half second belongs to whatever was there before.
    func testTheCardBesideTheBallTakesAClickOnceItHasSettled() async throws {
        scene = try Scene()
        scene.judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        await scene.say("改脚本")
        stage = Stage(OfferView(desk: desk, proposal: try XCTUnwrap(scene.card)), size: CGSize(width: 300, height: 180))
        await stage.click("交过去")
        XCTAssertTrue(scene.opened.isEmpty, "it has only just come up")
        await stage.settle()
        await stage.click("交过去")
        XCTAssertEqual(scene.opened.map(\.app), ["One"])
    }

    // MARK: The conversation

    func testTheConversationOpensAtItsEndAndStaysWhereTheUserIs() async throws {
        scene = try Scene()
        scene.judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        for n in 1...8 { await scene.say("第 \(n) 件事") }
        try window()
        await stage.pause(0.2)
        XCTAssertTrue(stage.inSight("第 8 件事"))
        await stage.scroll(to: 0)
        XCTAssertTrue(stage.inSight("第 1 件事"))
        await stage.settle()
        await stage.click("不用了")
        await stage.pause(0.2)
        XCTAssertTrue(stage.inSight("没有交给 Codex"), "the user sees what came of that click")
        await stage.type("第 9 件事", into: windowLine)
        await stage.enter()
        await scene.settle()
        await stage.pause(0.2)
        XCTAssertTrue(stage.inSight("第 9 件事"))
        // Two cards while the request still runs. The second gets its buttons only after the answer, when an app is picked.
        scene.judge.reply = { $0.input.contains("第 11") ? nil : .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        var turn: TalkerStandIn.Turn?
        scene.talker.work = { turn = $0 }
        desk.ask("几件事")
        _ = await eventually { turn != nil }
        _ = turn?.call("desk_dispatch", ["task": "第 10 件事", "app": "codex"])
        await stage.pause(0.2)
        XCTAssertNotNil(desk.thinking)
        XCTAssertTrue(stage.inSight("第 10 件事"))
        _ = turn?.call("desk_dispatch", ["task": "第 11 件事"])
        await stage.pause(0.2)
        XCTAssertTrue(stage.inSight("第 11 件事"))
        turn?.done(.success(BrainAnswer(text: "两件。")))
        _ = await eventually { self.desk.thinking == nil }
        await stage.pause(0.2)
        scene.judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        scene.judge.release()
        await scene.settle()
        await stage.pause(0.2)
        XCTAssertTrue(stage.inSight("给 Codex"))
    }

    func testTheWindowOpensWithTheCaretInItsLine() async throws {
        try window()
        let there = await eventually { self.stage.window.firstResponder is NSTextView }
        XCTAssertTrue(there)
    }

    /// The next card of the same answer is still to be read.
    func testAClickOnAnUpperCardOfTheLastAnswerMovesNothing() async throws {
        scene = try Scene(judges: false)
        scene.talker.work = { turn in
            for app in ["codex", "claudecode", "antigravity"] {
                _ = turn.call("desk_dispatch", ["task": (1...6).map { "给 \(app) 的第 \($0) 行" }.joined(separator: "\n"), "app": app])
            }
            turn.done(.success(BrainAnswer(text: "三件。")))
        }
        await scene.say("三件事")
        try window(CGSize(width: 480, height: 396))
        await stage.pause(0.2)
        await stage.scroll(to: 40)
        await stage.settle()
        await stage.click("不用了")
        await stage.pause(0.2)
        XCTAssertTrue(stage.inSight("没有交给 Codex"))
    }

    /// Nor does one on a card whose app is still being picked. The user need not wait for that.
    func testWhatTheUserDoesDuringThePickMovesNothing() async throws {
        scene = try Scene()
        scene.judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        scene.talker.work = { turn in
            for n in 1...3 { _ = turn.call("desk_dispatch", ["task": (1...6).map { "第 \(n) 件的第 \($0) 行" }.joined(separator: "\n")]) }
            turn.done(.success(BrainAnswer(text: "三件。")))
        }
        desk.ask("几件事")
        _ = await eventually { self.desk.thinking == nil && self.desk.talk.last?.proposals.count == 3 }
        let cards = try XCTUnwrap(desk.talk.last?.proposals)
        XCTAssertEqual(cards.map(\.state), [.choosing, .choosing, .choosing])
        try window(CGSize(width: 480, height: 396))
        await stage.pause(0.2)
        await stage.scroll(to: 40)
        await stage.settle()
        await stage.click("不用了")
        await stage.pause(0.2)
        XCTAssertTrue(stage.inSight("没有交出去"))
        XCTAssertTrue(desk.accept(cards[1].id, as: try scene.client("Codex")))
        _ = await eventually { self.desk.talk.last?.proposals[1].state == .handed }
        await stage.pause(0.2)
        XCTAssertTrue(stage.inSight("没有交出去"))
        // What the pick makes of the last one is new.
        scene.judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.1, "Claude Code": 0.9])) }
        scene.judge.release()
        await scene.settle()
        await stage.pause(0.2)
        XCTAssertTrue(stage.inSight("交过去"))
        XCTAssertFalse(stage.inSight("没有交出去"))
    }

    /// With a scroll anchor in place of the plain way to the end, the buttons are drawn elsewhere than they take clicks
    /// as soon as the conversation has less room, and a click hands over another card's task.
    func testACardIsClickedWhereItIsSeen() async throws {
        scene = try Scene()
        scene.judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        for n in 1...5 { await scene.say("第 \(n) 件事") }
        try window()
        await stage.settle()
        func check(_ what: String) {
            let clicked = stage.parts.filter { $0.name == "更多" }.map(\.place.midY), drawn = stage.drawnMenus
            XCTAssertEqual([drawn.count, clicked.count], [5, 5], what)
            for (seen, taken) in zip(drawn, clicked) { XCTAssertEqual(seen, taken, accuracy: 1, what) }
        }
        check("as it opened")
        await stage.type("一\n二\n三\n四\n五", into: windowLine)
        await stage.pause(0.2)
        check("with a longer line")
        await stage.click("设置与说明")
        await stage.pause(0.2)
        check("with the settings open")
    }

    /// The user's own words may be cut there. What Codex wrote is read before it goes over.
    func testATaskOfCodexIsShownWhole() async throws {
        scene = try Scene(judges: false)
        let task = (1...30).map { "第 \($0) 行" }.joined(separator: "\n")
        scene.talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": task, "app": "codex"])
            turn.done(.success(BrainAnswer(text: "写好了。")))
        }
        await scene.say("写一件长的")
        try window()
        await stage.pause()
        XCTAssertGreaterThan(try XCTUnwrap(stage.parts.first { $0.value == task }).place.height, 30 * 13)
    }

    func testAWholeRoundInTheWindow() async throws {
        try window()
        scene.judge.reply = { _ in nil }
        await stage.type("改脚本", into: windowLine)
        await stage.click("发给大脑")
        XCTAssertNotNil(stage.part("停止"), "it is being asked")
        XCTAssertEqual(stage.part(windowLine)?.value, "")
        await stage.pause(Desk.secondHalf)
        await stage.click("停止")
        await scene.settle()
        XCTAssertTrue(scene.judge.requests.allSatisfy(\.stopped))
        XCTAssertTrue(scene.opened.isEmpty)

        scene.judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        await stage.type("写说明", into: windowLine)
        await stage.enter()
        await scene.settle()
        await stage.settle()
        await stage.click("交过去")
        XCTAssertEqual(scene.opened.map(\.app), ["One"])
        XCTAssertNotNil(stage.part("已复制，待粘贴到 Codex"))
        desk.draftLink = { _ in DraftLink("made-up://new", field: "prompt") }
        await stage.type("补测试", into: windowLine)
        XCTAssertEqual(stage.part(windowLine)?.element.accessibilityLabel(), windowLine, "with something in it, it is still called that")
        await stage.enter()
        await scene.settle()
        await stage.settle()
        await stage.click("交过去")
        XCTAssertNotNil(stage.part("已交给 Codex，由你发送"))
        for part in stage.controls { XCTAssertFalse(part.name.isEmpty, "\(part.role?.rawValue ?? "?") at \(part.place)") }
        await stage.click("清空")
        XCTAssertTrue(desk.talk.isEmpty)
    }
}
