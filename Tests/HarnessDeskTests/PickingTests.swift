import AppKit
import XCTest
@testable import HarnessCore
@testable import HarnessDesk

/// From what the user says to a task in an app, with the decision model in
/// charge of the pick. Nothing here reaches a service, a keychain or an app.
@MainActor
final class PickingTests: XCTestCase {
    private var scene: Scene!
    private var desk: Desk { scene.desk }
    private var judge: JudgeStandIn { scene.judge }
    private var talker: TalkerStandIn { scene.talker }

    override func setUp() async throws { scene = try Scene() }
    override func tearDown() async throws { scene.close(); scene = nil }

    private typealias Say = JudgeStandIn

    /// Apps that take their time to open. Each entry answers for one of them.
    private var landed = [(NSRunningApplication?, Error?) -> Void]()
    private func slowApps() {
        landed = []
        desk.launch = { [weak self] _, _, _, done in self?.landed.append(done) }
    }
    /// What a command line says of its tools when it has the right ones.
    private static let passes = #"{"top_level_tools":["functions.exec"],"nested_tools":["mcp__desk__desk_dispatch","mcp__desk__desk_usage"],"patch_applied":false}"#
    /// Long enough for whatever is under way without anything to wait for.
    private func pause() async { try? await Task.sleep(nanoseconds: 50_000_000) }
    /// "几件…" is several tasks for Codex to write. Everything else is one, and this is how the apps share the odds for it.
    private func several(_ odds: [String: Double] = ["Codex": 0.9, "Claude Code": 0.1]) {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : .success(Say.answers(.task, odds)) }
    }
    /// Codex writes these tasks and says so.
    private func writes(_ tasks: [String], app: String? = nil) {
        talker.work = { turn in
            for task in tasks { _ = turn.call("desk_dispatch", app.map { ["task": task, "app": $0] } ?? ["task": task]) }
            turn.done(.success(BrainAnswer(text: "写好了。")))
        }
    }

    // MARK: A plain task

    func testAPlainTaskGoesStraightToAnAppInTheUsersOwnWords() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.15, "Antigravity": 0.05])) }
        await scene.say("把登录页的表单校验补上\n再跑一遍测试")
        XCTAssertTrue(talker.turns.isEmpty)
        XCTAssertEqual(desk.talk.map(\.mine), [true, false])
        let card = try XCTUnwrap(scene.card)
        XCTAssertEqual(card.task, "把登录页的表单校验补上\n再跑一遍测试")
        XCTAssertEqual([card.app, card.name], [try scene.id("Codex"), "Codex"])
        XCTAssertEqual(card.rival, try scene.id("Claude Code"))
        XCTAssertEqual(card.state, .waiting)
        XCTAssertTrue(card.own && card.weighed && !card.open && !card.sealed)
        XCTAssertEqual(card.why, "把握 80%，其次 Claude Code 15%。Codex 还没打开。")
        XCTAssertEqual(desk.offer?.id, card.id)
        XCTAssertEqual(desk.showing, desk.talk.last?.id)
        XCTAssertTrue(scene.opened.isEmpty)
        XCTAssertEqual(judge.asked.map(\.key), [Scene.secret])
        XCTAssertEqual(Set(judge.asked[0].questions.keys), ["kind", "depends", "app"])
        XCTAssertEqual(desk.judgeSpend, JudgeSpend(requests: 1, tokens: 100))

        XCTAssertTrue(desk.accept(card.id))
        let went = await eventually { self.scene.card?.state == .handed }
        XCTAssertTrue(went)
        XCTAssertEqual(scene.opened.map(\.app), ["One"])
        XCTAssertEqual(desk.pasteboard.string(forType: .string), card.task)
        XCTAssertEqual(scene.card?.chosen, true)
        XCTAssertNotNil(scene.card?.why, "it was the app the reason is for")
        XCTAssertNil(desk.offer)
    }

    func testTheSecondChoiceAndAnyOtherAppAreOneClickAway() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        await scene.say("改脚本")
        XCTAssertTrue(desk.accept(try XCTUnwrap(scene.card?.id), as: try scene.client("Claude Code")))
        let went = await eventually { self.scene.card?.state == .handed }
        XCTAssertTrue(went)
        XCTAssertEqual(scene.card?.name, "Claude Code")
        XCTAssertNil(scene.card?.why, "the reason was for another app")
        XCTAssertEqual(scene.opened.map(\.app), ["Two"])
    }

    func testTwoAppsThatFitAlikeAreAQuestion() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.45, "Claude Code": 0.44, "Antigravity": 0.11])) }
        desk.setDirect(true)
        await scene.say("改脚本")
        let card = try XCTUnwrap(scene.card)
        XCTAssertTrue(card.open)
        XCTAssertEqual(card.why, "Codex 45%，Claude Code 44%，差不多，你来定。")
        XCTAssertTrue(scene.opened.isEmpty)
        // A question is turned down without a trace, and answered with a click.
        XCTAssertTrue(desk.accept(card.id, as: try scene.client("Claude Code")))
        let went = await eventually { self.scene.card?.state == .handed }
        XCTAssertTrue(went)
        XCTAssertEqual(scene.card?.open, false)
        XCTAssertEqual(scene.card?.name, "Claude Code")
        XCTAssertNil(scene.card?.why, "nothing is left for the user to decide")
    }

    /// The words go over as they are, however long. Only what a model is given has a bound.
    func testNothingIsLostFromLongWords() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        let words = "改脚本" + String(repeating: "长", count: 9000) + "最后一句"
        await scene.say(words)
        XCTAssertEqual(scene.card?.task, words)
        XCTAssertEqual(desk.talk.first?.text, words)
        XCTAssertTrue(judge.asked[0].input.count < 4200 && judge.asked[0].input.hasSuffix("最后一句"))
        desk.accept(try XCTUnwrap(scene.card?.id))
        _ = await eventually { self.scene.card?.state == .handed }
        XCTAssertEqual(desk.pasteboard.string(forType: .string), words)
        judge.reply = { _ in .success(Say.answers(.question, ["Codex": 0.8, "Claude Code": 0.2])) }
        await scene.say(words)
        XCTAssertTrue(talker.turns[0].said.count < 4200 && talker.turns[0].said.hasSuffix("最后一句"))
    }

    func testWhatTheUserSaysOfAnAppSettlesIt() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.7, "Claude Code": 0.2, "Antigravity": 0.1], wants: ["Claude Code": 0.9])) }
        await scene.say("让 Claude 改脚本")
        XCTAssertEqual([scene.card?.name, scene.card?.why], ["Claude Code", "你点名的。"])
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.7, "Claude Code": 0.2, "Antigravity": 0.1], bars: ["Codex": 0.9])) }
        await scene.say("改脚本，别给 Codex")
        XCTAssertEqual([scene.card?.name, scene.card?.why], ["Claude Code", "你说了不要交给 Codex。把握 67%，其次 Antigravity 33%。Claude Code 还没打开。"])
        XCTAssertTrue(talker.turns.isEmpty)
    }

    /// The picked app was taken off the list while its card waited. Every other one can still be chosen.
    func testACardOutlivesThePickedApp() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        await scene.say("改脚本")
        let card = try XCTUnwrap(scene.card)
        XCTAssertEqual(ProposalButtons(desk: desk, proposal: card, menu: true).others.map(\.label), ["Antigravity"], "the other two have a button")
        XCTAssertFalse(desk.asks(card))
        let codex = try scene.client("Codex")
        desk.clients.removeAll { $0.id == codex.id }
        XCTAssertEqual(ProposalButtons(desk: desk, proposal: card, menu: true).others.map(\.label), ["Claude Code", "Antigravity"])
        XCTAssertTrue(desk.asks(card))
        XCTAssertEqual(desk.reason(card), "Codex 已经不在列表里了，请另选一个应用。")
        XCTAssertFalse(desk.accept(card.id, as: codex), "a menu may have been open since before")
        XCTAssertTrue(scene.opened.isEmpty)
        XCTAssertTrue(desk.accept(card.id, as: try scene.client("Claude Code")))
        let went = await eventually { self.scene.card?.state == .handed }
        XCTAssertTrue(went)
        XCTAssertFalse(desk.asks(try XCTUnwrap(scene.card)))
    }

    func testTheListShowsTheCardThatIsAskedFor() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        await scene.say("甲")
        let first = try XCTUnwrap(scene.card), turn = desk.showing
        await scene.say("乙")
        XCTAssertNotEqual(desk.showing, turn)
        desk.openCard(first.id)
        XCTAssertTrue(desk.expanded)
        XCTAssertEqual(desk.showing, turn)
        // Turned down, there is nothing left of that answer to show.
        desk.drop(first.id)
        XCTAssertNil(desk.showing)
        // Words of the talking model stay, whatever becomes of the card.
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.8, "Claude Code": 0.2])) }
        talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": "丙", "app": "codex"])
            turn.done(.success(BrainAnswer(text: "一件。")))
        }
        await scene.say("几件事")
        desk.drop(try XCTUnwrap(scene.card?.id))
        XCTAssertEqual(desk.shown?.text, "一件。")
    }

    func testWhatTheUserChoseGoesAlongTheNextTime() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        desk.setDuty("脚本", for: try scene.client("Codex"))
        desk.setHabits("拿不准就交给 Codex")
        await scene.say("改页面")
        func question(_ n: Int) -> String { (judge.asked[n].questions["app"] as? [String: Any])?["instructions"] as? String ?? "" }
        XCTAssertFalse(question(0).contains("前几次"))
        desk.accept(try XCTUnwrap(scene.card?.id), as: try scene.client("Claude Code"))
        _ = await eventually { self.scene.card?.state == .handed }
        await scene.say("改样式")
        XCTAssertEqual(judge.asked[1].input, "【用户这次说的话】\n改样式")
        XCTAssertEqual(question(1), """
        “用户这次说的话”里的事，交给哪个应用做最合适？先看事情符合谁的分工。

        用户还有这些要求，要照做：
        拿不准就交给 Codex

        用户前几次是这样选的，可以参考：
        - 改页面 → Claude Code
        """)
        XCTAssertNotNil(judge.asked[1].questions["follows"])
        let options = (judge.asked[1].questions["app"] as? [String: Any])?["criteria"] as? [String: String]
        XCTAssertEqual(options?["Codex"], "OpenAI 的编程 Agent。用户给它的分工：脚本")
        // Clearing the conversation clears that as well.
        desk.forgetTalk()
        await scene.say("改颜色")
        XCTAssertTrue(question(2).hasSuffix("要照做：\n拿不准就交给 Codex"))
        XCTAssertNil(judge.asked[2].questions["follows"])
    }

    // MARK: Anything else goes on to the model that can talk

    func testAQuestionIsAnsweredByTheModelThatCanTalk() async {
        judge.reply = { _ in .success(Say.answers(.question, ["Codex": 0.5, "Claude Code": 0.5])) }
        talker.work = { $0.done(.success(BrainAnswer(text: "Codex 空着。"))) }
        await scene.say("现在谁空着？")
        XCTAssertEqual(talker.turns.map(\.said), ["现在谁空着？"])
        XCTAssertEqual(talker.turns.first?.judged, true)
        XCTAssertEqual(desk.talk.last?.text, "Codex 空着。")
        XCTAssertNil(desk.talk.last?.aside)
        XCTAssertEqual(desk.talk.last?.proposals, [])
    }

    func testWordsThatLeanOnEarlierOnesGoThereToo() async {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1], follows: 0.9)) }
        await scene.say("改脚本")
        XCTAssertTrue(talker.turns.isEmpty, "nothing came before it, so it was not asked")
        await scene.say("也给另一个一份")
        XCTAssertEqual(talker.turns.map(\.said), ["也给另一个一份"])
        XCTAssertEqual(talker.turns.first?.prompt.contains("〔提议交给 Codex：改脚本〕（等用户确认）"), true)
    }

    /// Only the talking model is told what the apps are doing, so what hangs on that is all for it.
    func testWhatHangsOnTheAppsStatesIsDecidedByTheOneThatIsToldThem() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1], depends: 0.8)) }
        talker.work = { turn in
            XCTAssertTrue(turn.call("desk_dispatch", ["task": "改脚本"]).failed, "it picks this time")
            _ = turn.call("desk_dispatch", ["task": "改脚本", "app": "antigravity", "why": "只有它空着"])
            turn.done(.success(BrainAnswer(text: "给了 Antigravity。")))
        }
        await scene.say("改脚本，谁空着就给谁")
        XCTAssertEqual(talker.turns.map(\.judged), [false])
        XCTAssertTrue(talker.turns[0].prompt.contains("没有打开"))
        XCTAssertNil(desk.talk.last?.aside, "nothing went wrong")
        XCTAssertEqual([scene.card?.name, scene.card?.why], ["Antigravity", "只有它空着"])
        XCTAssertEqual(judge.asked.count, 1)
    }

    /// Whom the user does not want is not even asked about.
    func testWhomTheUserDoesNotWantIsPassedOn() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5]))
            : .success(Say.answers(.task, ["Claude Code": 0.7, "Antigravity": 0.3])) }
        var told = [(text: String, failed: Bool)]()
        talker.work = { turn in
            told = [turn.call("desk_dispatch", ["task": "甲", "not": ["codex"]]),
                    turn.call("desk_dispatch", ["task": "乙", "not": ["codex", "antigravity"]]),
                    turn.call("desk_dispatch", ["task": "丙", "not": ["codex", "claudecode", "antigravity"]]),
                    turn.call("desk_dispatch", ["task": "丙", "not": ["nobody"]])]
            turn.done(.success(BrainAnswer(text: "两件。")))
        }
        await scene.say("几件事，都别给 Codex")
        let made = try XCTUnwrap(desk.talk.last?.proposals)
        XCTAssertEqual(made.map(\.task), ["甲", "乙"])
        XCTAssertEqual(made.map(\.name), ["Claude Code", "Claude Code"])
        XCTAssertEqual(made[0].why, "你说了不要交给 Codex。把握 70%，其次 Antigravity 30%。Claude Code 还没打开。")
        XCTAssertEqual(made[1].why, "你说了不要交给 Codex、Antigravity。Claude Code 这次已经分到一件。")
        XCTAssertEqual(told.map(\.failed), [false, false, true, true])
        XCTAssertTrue(told[2].text.contains("没有别的应用") && told[3].text.contains("可以填的是"))
        XCTAssertEqual(judge.asked.count, 2, "with one app left there is nothing to ask")
        let options = (judge.asked[1].questions["app"] as? [String: Any])?["criteria"] as? [String: String]
        XCTAssertEqual(options.map { Set($0.keys) }, ["Claude Code", "Antigravity"])
    }

    func testSeveralTasksAreWrittenByOneModelAndGivenOutByTheOther() async throws {
        judge.reply = { asked in
            if asked.input.contains("页面和接口") { return .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
            return .success(asked.input.contains("做页面") ? Say.answers(.task, ["Codex": 0.1, "Claude Code": 0.9]) : Say.answers(.task, ["Codex": 0.45, "Claude Code": 0.5]))
        }
        var told = [String]()
        talker.work = { turn in
            for task in ["做页面", "做接口", "做接口"] { told.append(turn.call("desk_dispatch", ["task": task]).text) }
            told.append(turn.call("desk_dispatch", ["task": "写文档", "app": "antigravity", "why": "你点名的"]).text)
            told.append(turn.call("desk_dispatch", ["task": "第四件"]).text)
            turn.done(.success(BrainAnswer(text: "整理成了三件。")))
        }
        await scene.say("页面和接口分开做，文档给 Antigravity")
        let made = try XCTUnwrap(desk.talk.last?.proposals)
        XCTAssertEqual(made.map(\.task), ["做页面", "做接口", "写文档"])
        XCTAssertEqual(made.map(\.state), [.waiting, .waiting, .waiting])
        // The second leans towards Claude Code, which has just got the first, so the other one takes it.
        XCTAssertEqual(made.map(\.name), ["Claude Code", "Codex", "Antigravity"])
        XCTAssertEqual(made[1].why, "和 Claude Code 差不多（47% 对 53%），Claude Code 这次已经分到一件，所以选了 Codex。Codex 还没打开。")
        XCTAssertEqual(made.map(\.open), [false, false, false])
        XCTAssertEqual(made[2].why, "你点名的")
        XCTAssertEqual(made.map(\.weighed), [true, true, false])
        XCTAssertTrue(told[0].contains("不要猜交给了谁") && told[1].contains("不要猜交给了谁"))
        XCTAssertTrue(told[2].contains("不用重复") && told[4].contains("最多"))
        XCTAssertFalse(told[0].contains("Claude"))
        XCTAssertTrue(told[0].contains("再请用户确认"))
        // One question about the sentence and one for each task nobody was named for.
        XCTAssertEqual(judge.asked.map { $0.input.components(separatedBy: "\n").last ?? "" }, ["页面和接口分开做，文档给 Antigravity", "做页面", "做接口"])
        XCTAssertEqual(judge.asked[1].questions.keys.sorted(), ["app"])
        XCTAssertEqual(desk.talk.last?.text, "整理成了三件。")
        XCTAssertNotNil(desk.offer)
    }

    // MARK: When the decision model is of no help

    func testWithoutASwitchAKeyOrAModelNothingIsAskedOfIt() async throws {
        for (key, on) in [(Scene.secret, false), (nil, true), (nil, false)] as [(String?, Bool)] {
            let plain = try Scene(key: key, judges: on)
            defer { plain.close() }
            await plain.say("改脚本")
            XCTAssertTrue(plain.judge.asked.isEmpty)
            XCTAssertEqual(plain.shelf.reads, 0, "the keychain is left alone")
            XCTAssertEqual(plain.talker.turns.map(\.judged), [false])
            XCTAssertNil(plain.desk.talk.last?.aside)
        }
    }

    func testWhenItCannotBeReachedTheTalkingModelPicksAndTheUserIsTold() async throws {
        judge.reply = { _ in .failure(.offline) }
        talker.work = { turn in
            XCTAssertTrue(turn.call("desk_dispatch", ["task": "改脚本"]).failed, "it has to name the app itself")
            XCTAssertFalse(turn.call("desk_dispatch", ["task": "改脚本", "app": "claudecode", "why": "它空着"]).failed)
            turn.done(.success(BrainAnswer(text: "交给了 Claude Code。")))
        }
        await scene.say("改脚本")
        XCTAssertEqual(talker.turns.map(\.judged), [false])
        XCTAssertEqual(desk.talk.last?.aside, "决策模型这次没用上：这台 Mac 没有联网。")
        XCTAssertEqual(scene.card?.name, "Claude Code")
        XCTAssertEqual(scene.card?.weighed, false)
        XCTAssertEqual(judge.asked.count, 1)
        // The next sentence is a new try.
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        await scene.say("改样式")
        XCTAssertEqual(scene.card?.name, "Codex")
    }

    func testWithNeitherModelTheWordsCanStillBeHandedOver() async throws {
        judge.reply = { _ in .failure(.late) }
        talker.place = nil
        await scene.say("改脚本")
        let turn = try XCTUnwrap(desk.talk.last), card = try XCTUnwrap(scene.card)
        XCTAssertTrue(turn.text.contains("没有找到 codex 命令"))
        XCTAssertEqual(turn.aside, "决策模型这次没用上：等了几秒没有回答。")
        XCTAssertFalse(turn.failed)
        XCTAssertTrue(card.open && card.own && card.app.isEmpty)
        XCTAssertEqual([card.task, card.why], ["改脚本", "没有挑出应用，你来定。"])
        XCTAssertFalse(desk.accept(card.id), "there is no app to give it to yet")
        XCTAssertTrue(desk.accept(card.id, as: try scene.client("Codex")))
        let went = await eventually { self.scene.card?.state == .handed }
        XCTAssertTrue(went)
        XCTAssertEqual(scene.card?.name, "Codex")
    }

    func testWhenTheTalkingModelFailsTheVerdictIsStillWorthACard() async throws {
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.9, "Claude Code": 0.1])) }
        talker.work = { $0.done(.failure(.failed("stream disconnected"))) }
        await scene.say("两件事")
        XCTAssertEqual(desk.talk.last?.text, "没有得到回答。Codex 说：stream disconnected")
        XCTAssertEqual(scene.card?.name, "Codex")
        XCTAssertEqual(scene.card?.task, "两件事")
        XCTAssertEqual(desk.talk.last?.failed, false)
        // The card is part of the conversation from now on, and what went wrong is not.
        talker.work = { $0.done(.success(BrainAnswer(text: "好。"))) }
        await scene.say("三件事")
        XCTAssertEqual(talker.turns.last?.prompt.contains("〔提议交给 Codex：两件事〕（等用户确认）"), true)
        XCTAssertEqual(talker.turns.last?.prompt.contains("stream disconnected"), false)
        talker.work = { $0.done(.failure(.failed("stream disconnected"))) }
        // A question holds nothing to hand over.
        judge.reply = { _ in .success(Say.answers(.question, ["Codex": 0.9, "Claude Code": 0.1])) }
        await scene.say("谁空着")
        XCTAssertEqual(desk.talk.last?.failed, true)
        XCTAssertNil(scene.card)
    }

    func testAFailedPickAsksTheUserAboutEveryTaskLeft() async throws {
        judge.reply = { $0.input.contains("两件事") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : .failure(.limit(nil)) }
        talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": "甲"])
            _ = turn.call("desk_dispatch", ["task": "乙"])
            turn.done(.success(BrainAnswer(text: "两件。")))
        }
        await scene.say("两件事")
        let made = try XCTUnwrap(desk.talk.last?.proposals)
        XCTAssertEqual(made.map(\.state), [.waiting, .waiting])
        XCTAssertEqual(made.map(\.open), [true, true])
        XCTAssertEqual(made.map(\.why), Array(repeating: "用量到了上限，要等它恢复，你来定。", count: 2))
        XCTAssertEqual(judge.asked.count, 2, "the second is not even tried")
    }

    /// A line for what was said, one for the pick, and one for what became of it.
    func testTheHistoryHasOneLineForAPickAndNoneForAQuestion() async throws {
        XCTAssertTrue(desk.setRecording(true))
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.9, "Claude Code": 0.1])) }
        talker.work = { $0.done(.failure(.failed("no"))) }
        await scene.say("两件事")
        desk.drop(try XCTUnwrap(scene.card?.id))
        // Three questions: Codex fails, Codex writes a task, and there is no need for Codex.
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        await scene.say("两件事")
        XCTAssertEqual(scene.card?.open, true)
        desk.drop(try XCTUnwrap(scene.card?.id))
        talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": "甲"])
            turn.done(.success(BrainAnswer(text: "一件。")))
        }
        await scene.say("两件事")
        XCTAssertEqual([scene.card?.task, scene.card.map { "\($0.open)" }], ["甲", "true"])
        desk.drop(try XCTUnwrap(scene.card?.id))
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.5, "Claude Code": 0.5])) }
        await scene.say("改脚本")
        XCTAssertEqual(scene.card?.open, true)
        desk.drop(try XCTUnwrap(scene.card?.id))
        XCTAssertNil(scene.card?.why)
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        await scene.say("改样式")
        desk.accept(try XCTUnwrap(scene.card?.id))
        _ = await eventually { self.scene.card?.state == .handed }
        let kinds = try scene.history().filter { [.asked, .picked, .dropped, .dispatched].contains($0) }
        XCTAssertEqual(kinds, [.asked, .picked, .dropped, .asked, .asked, .asked, .asked, .picked, .dispatched])
    }

    // MARK: What must not go along

    func testNothingWrittenAfterTheWaitingListWasReadIsSentOn() async throws {
        desk.inbox = true
        desk.brainReads = true
        judge.reply = { asked in
            .success(Say.answers(asked.input.contains("清单") ? .question : .task, ["Codex": 0.9, "Claude Code": 0.1]))
        }
        talker.work = { turn in
            XCTAssertTrue(turn.judged)
            XCTAssertFalse(turn.call("desk_pending", nil).failed)
            let refused = turn.call("desk_dispatch", ["task": "清单里的秘密"])
            XCTAssertTrue(refused.failed && refused.text.contains("app"))
            XCTAssertFalse(turn.call("desk_dispatch", ["task": "清单里的秘密", "app": "codex"]).failed)
            turn.done(.success(BrainAnswer(text: "清单里有一件。")))
        }
        await scene.say("清单里有什么？照着做")
        XCTAssertEqual(scene.card?.sealed, true)
        XCTAssertTrue(scene.opened.isEmpty)
        desk.accept(try XCTUnwrap(scene.card?.id))
        _ = await eventually { self.scene.card?.state == .handed }
        // What the user types afterwards is theirs and goes, without the task from the list.
        await scene.say("改样式")
        XCTAssertEqual(judge.asked.count, 2)
        XCTAssertTrue(judge.asked.allSatisfy { !$0.body.contains("秘密") })
        // For the rest of the conversation the talking model picks for what it writes.
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        talker.work = { turn in
            XCTAssertFalse(turn.judged)
            XCTAssertTrue(turn.call("desk_dispatch", ["task": "秘密的后半"]).failed)
            turn.done(.success(BrainAnswer(text: "好。")))
        }
        await scene.say("再分两件")
        XCTAssertTrue(judge.asked.allSatisfy { !$0.body.contains("秘密") })
        desk.forgetTalk()
        XCTAssertFalse(desk.heard)
    }

    /// The words of the list are other programs'. None of them opens an app by itself, now or later in the conversation.
    func testNothingGoesOverUnaskedOnceTheListWasRead() async throws {
        desk.inbox = true
        desk.brainReads = true
        desk.setDirect(true)
        judge.reply = { _ in .success(Say.answers(.question, ["Codex": 0.5, "Claude Code": 0.5])) }
        talker.work = { turn in
            if turn.said.contains("清单") { _ = turn.call("desk_pending", nil) }
            XCTAssertTrue(turn.call("desk_dispatch", ["task": turn.said, "app": "codex"]).text.contains("交给用户确认"))
            turn.done(.success(BrainAnswer(text: "好。")))
        }
        await scene.say("看看清单")
        await scene.say("再来一件")
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(desk.talk.flatMap(\.proposals).map(\.state), [.waiting, .waiting])
        XCTAssertTrue(scene.opened.isEmpty)
        // What the user says in so many words is theirs, and a new conversation starts afresh.
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        await scene.say("改样式")
        _ = await eventually { self.scene.card?.state == .handed }
        XCTAssertEqual(scene.card?.state, .handed)
        desk.forgetTalk()
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        talker.work = { turn in
            XCTAssertTrue(turn.call("desk_dispatch", ["task": "甲", "app": "codex"]).text.contains("已复制给用户"))
            turn.done(.success(BrainAnswer(text: "好。")))
        }
        await scene.say("两件")
        _ = await eventually { self.scene.opened.count == 2 }
        XCTAssertEqual(scene.opened.count, 2)
    }

    // MARK: Without a click

    func testOnlyAClearPickGoesOverWithoutAClick() async throws {
        desk.setDirect(true)
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.65, "Claude Code": 0.35])) }
        await scene.say("改脚本")
        XCTAssertEqual(scene.card?.state, .waiting)
        XCTAssertTrue(scene.opened.isEmpty)
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.75, "Claude Code": 0.25])) }
        await scene.say("改样式")
        let went = await eventually { self.scene.card?.state == .handed }
        XCTAssertTrue(went)
        XCTAssertEqual(scene.opened.map(\.app), ["One"])
        // Nobody chose, so it is no example of what the user wants.
        XCTAssertEqual(scene.card?.chosen, false)
        await scene.say("改颜色")
        XCTAssertEqual((judge.asked[2].questions["app"] as? [String: Any]).map { "\($0["instructions"] ?? "")".contains("前几次") }, false)
    }

    func testALikelyNameWaitsForAClick() async throws {
        desk.setDirect(true)
        for (chance, state) in [(0.62, Proposal.State.waiting), (0.69, .waiting), (0.7, .handed)] {
            judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1], wants: ["Claude Code": chance])) }
            await scene.say("让 Claude 改脚本")
            _ = await eventually(0.3) { self.scene.card?.state == .handed }
            XCTAssertEqual(scene.card?.state, state, "\(chance)")
            XCTAssertEqual(scene.card?.name, "Claude Code")
        }
        XCTAssertEqual(scene.opened.map(\.app), ["Two"])
    }

    func testOfSeveralTasksOnlyTheFirstGoesOverWithoutAClick() async throws {
        desk.setDirect(true)
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5]))
            : .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": "甲"])
            // Named by the user, but another one is still being picked for.
            _ = turn.call("desk_dispatch", ["task": "乙", "app": "claudecode"])
            _ = turn.call("desk_dispatch", ["task": "丙"])
            turn.done(.success(BrainAnswer(text: "三件。")))
        }
        await scene.say("几件事")
        _ = await eventually { self.desk.talk.last?.proposals.first?.state == .handed }
        XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.handed, .waiting, .waiting])
        XCTAssertEqual(scene.opened.map(\.app), ["One"])
    }

    /// What became of the first task makes no difference to the second.
    func testASecondTaskNeverGoesOverWithoutAClick() async throws {
        desk.setDirect(true)
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5]))
            : .success(Say.answers(.task, ["Codex": 0.6, "Claude Code": 0.4])) }
        for fate in ["waits", "is turned down", "is taken"] {
            var open: TalkerStandIn.Turn?
            talker.work = { turn in
                _ = turn.call("desk_dispatch", ["task": "甲"])
                open = turn
            }
            desk.ask("几件事")
            _ = await eventually { open != nil && self.scene.card?.state == .waiting }
            let first = try XCTUnwrap(scene.card?.id), before = scene.opened.count
            if fate == "is turned down" { desk.drop(first) }
            if fate == "is taken" {
                desk.accept(first)
                _ = await eventually { self.scene.card?.state == .handed }
            }
            let told = open?.call("desk_dispatch", ["task": "乙", "app": "claudecode"])
            open?.done(.success(BrainAnswer(text: "两件。")))
            await scene.settle()
            try? await Task.sleep(nanoseconds: 50_000_000)
            XCTAssertEqual(scene.card?.state, .waiting, fate)
            XCTAssertEqual(told?.text.contains("已交给用户确认"), true, fate)
            XCTAssertEqual(scene.opened.count, before + (fate == "is taken" ? 1 : 0), fate)
        }
    }

    /// The pick for the first task was made and went over, so the next one waits even when it is named.
    func testANamedTaskWaitsOnceAPickHasGoneOver() async throws {
        desk.setDirect(true)
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5]))
            : .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        var open: TalkerStandIn.Turn?
        talker.work = { turn in
            XCTAssertTrue(turn.call("desk_dispatch", ["task": "甲"]).text.contains("把握大就直接交过去"))
            XCTAssertTrue(turn.call("desk_dispatch", ["task": "丙"]).text.contains("再请用户确认"), "only the first may go by itself")
            open = turn
        }
        desk.ask("几件事")
        _ = await eventually { open != nil && self.desk.undecided.isEmpty && self.desk.talk.last?.proposals.first?.state == .handed }
        _ = open?.call("desk_dispatch", ["task": "乙", "app": "claudecode"])
        open?.done(.success(BrainAnswer(text: "三件。")))
        await scene.settle()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.handed, .waiting, .waiting])
        XCTAssertEqual(scene.opened.map(\.app), ["One"])
    }

    /// The app that is in front by now, or the clipboard, belongs to what the user just handed over.
    func testAPickThatComesAfterAnotherHandOverWaits() async throws {
        desk.setDirect(true)
        judge.reply = { _ in nil }
        desk.ask("改脚本")
        _ = await eventually { self.judge.asked.count == 1 }
        XCTAssertTrue(desk.hand("别的事", to: try scene.client("Antigravity")))
        _ = await eventually { self.desk.handed != nil }
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.95, "Claude Code": 0.05])) }
        judge.release()
        await scene.settle()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(scene.card?.state, .waiting)
        XCTAssertEqual(scene.opened.map(\.app), ["Three"])
        XCTAssertEqual(desk.pasteboard.string(forType: .string), "别的事")
        // The next words are a new start.
        await scene.say("改样式")
        let went = await eventually { self.scene.card?.state == .handed }
        XCTAssertTrue(went)
    }

    /// The task that was copied again waits to be pasted, so the clipboard is taken.
    func testAPickThatComesAfterACopyWaits() async throws {
        desk.setDirect(true)
        several()
        await scene.say("甲")
        _ = await eventually { self.desk.handed != nil }
        judge.reply = { _ in nil }
        desk.ask("乙")
        _ = await eventually { self.judge.asked.count == 2 }
        desk.copyHanded()
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        judge.release()
        await scene.settle()
        await pause()
        XCTAssertEqual(scene.card?.state, .waiting)
        XCTAssertEqual(desk.pasteboard.string(forType: .string), "甲")
        XCTAssertEqual(scene.opened.count, 1)
    }

    /// The task before it has not got there yet. Nobody clicked, so nobody is told to wait.
    func testAPickThatComesWhileAnotherTaskIsOnItsWayWaits() async throws {
        desk.setDirect(true)
        several()
        slowApps()
        await scene.say("甲")
        XCTAssertEqual(landed.count, 1)
        await scene.say("乙")
        XCTAssertEqual(landed.count, 1)
        XCTAssertEqual(desk.offer?.task, "乙")
        XCTAssertNil(desk.notice)
        XCTAssertNil(desk.bubble)
        landed[0](NSRunningApplication.current, nil)
        await pause()
        XCTAssertEqual(desk.talk.flatMap(\.proposals).map(\.state), [.handed, .waiting])
        XCTAssertEqual(landed.count, 1)
    }

    /// However long the app takes: its note will say to paste, and by then the clipboard must not hold something else.
    func testNothingGoesOverUnaskedBeforeTheLastTaskIsThere() async throws {
        var now = Date()
        desk.time = { now }
        desk.setDirect(true)
        several()
        slowApps()
        await scene.say("甲")
        XCTAssertEqual(landed.count, 1)
        now = now.addingTimeInterval(30)
        await scene.say("乙")
        XCTAssertEqual(landed.count, 1)
        XCTAssertEqual(desk.offer?.task, "乙")
        XCTAssertEqual(desk.pasteboard.string(forType: .string), "甲")
        landed[0](NSRunningApplication.current, nil)
        await pause()
        XCTAssertEqual(desk.bubble?.text, "任务已复制，在 Codex 里粘贴后发送")
        XCTAssertEqual(desk.pasteboard.string(forType: .string), "甲")
        await scene.say("丙")
        XCTAssertEqual(landed.count, 2, "the next words are a new start")
        // By hand it goes at once, for whoever gave up on the app.
        now = now.addingTimeInterval(30)
        XCTAssertTrue(desk.accept(try XCTUnwrap(desk.waiting.first { $0.task == "乙" }?.id)))
    }

    // MARK: Beside the ball

    /// The first answer's pick is made while the card of the next one stands there. Returns that card.
    /// The first answer may be `seen` while that happens, in the open list.
    private func aCardWithAnotherBehindIt(seen: Bool = false) async throws -> UUID {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        writes(["甲"])
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
        XCTAssertNil(desk.bubble, "the card is still to come, and it says more than Codex does")
        judge.reply = { $0.input.contains("改样式") ? .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) : nil }
        desk.ask("改样式")
        _ = await eventually { self.desk.offer != nil }
        if seen { desk.openCard(try XCTUnwrap(desk.talk.flatMap(\.proposals).first { $0.task == "甲" }?.id)) }
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.1, "Claude Code": 0.9])) }
        judge.release()
        await scene.settle()
        desk.expanded = false
        let there = try XCTUnwrap(desk.offer)
        XCTAssertEqual(there.task, "改样式")
        XCTAssertEqual(desk.more(than: there.id), 1)
        return there.id
    }

    /// However the card before it goes, the one behind it has its turn.
    func testAPickThatFoundAnotherAnswersCardThereComesUpAfterIt() async throws {
        for way in ["is turned down", "is taken", "is left alone"] {
            scene.close()
            scene = try Scene()
            var now = Date()
            desk.time = { now }
            let first = try await aCardWithAnotherBehindIt()
            switch way {
            case "is turned down": desk.drop(first)
            case "is taken": desk.accept(first)
            default:
                now = now.addingTimeInterval(Desk.offers + 1)
                desk.tendBrain()
            }
            let next = await eventually { self.desk.offer?.task == "甲" }
            XCTAssertTrue(next, way)
            XCTAssertEqual(desk.offer?.name, "Claude Code", way)
            // It gets its own two minutes, and does not come back after them.
            now = now.addingTimeInterval(Desk.offers - 1)
            desk.tendBrain()
            XCTAssertNotNil(desk.offer, way)
            now = now.addingTimeInterval(2)
            desk.tendBrain()
            XCTAssertNil(desk.offer, way)
        }
    }

    /// The user has dealt with it, or has had it before them, by the time it is its turn.
    func testACardThatHasNothingLeftToAskDoesNotComeUp() async throws {
        for way in ["was turned down", "was taken", "was in the open list"] {
            scene.close()
            scene = try Scene()
            let first = try await aCardWithAnotherBehindIt(seen: way == "was in the open list")
            let behind = try XCTUnwrap(desk.waiting.first { $0.task == "甲" }?.id)
            switch way {
            case "was turned down": desk.drop(behind)
            case "was taken":
                desk.accept(behind)
                _ = await eventually { self.desk.handed != nil }
            default: break
            }
            XCTAssertEqual(desk.offer?.id, first, way)
            desk.drop(first)
            XCTAssertNil(desk.offer, way)
            desk.tendBrain()
            XCTAssertNil(desk.offer, way)
        }
    }

    /// The next words take the place beside the ball. Once they are answered, it is the turn of what nobody has seen yet.
    func testNewWordsDoNotMakeAWaitingCardGetLost() async throws {
        _ = try await aCardWithAnotherBehindIt()
        judge.reply = { _ in .success(Say.answers(.question)) }
        var open: TalkerStandIn.Turn?
        talker.work = { open = $0 }
        desk.ask("谁空着")
        for _ in 0..<2 {
            desk.tendBrain()
            XCTAssertNil(desk.offer, "not while the user waits for an answer")
            _ = await eventually { open != nil }
        }
        open?.done(.success(BrainAnswer(text: "都空着。")))
        await scene.settle()
        desk.tendBrain()
        XCTAssertEqual(desk.offer?.task, "甲")
    }

    /// The card there was no task at all and goes. The one behind it has its turn, whatever comes of the words.
    func testACardComesUpAfterOneThatWasNoTask() async throws {
        let first = try await aCardWithAnotherBehindIt()
        talker.work = { $0.done(.success(BrainAnswer(text: "样式在主题文件里改。"))) }
        desk.answerInstead(first)
        await scene.settle()
        XCTAssertEqual(desk.talk.last?.text, "样式在主题文件里改。")
        XCTAssertEqual(desk.offer?.task, "甲")
    }

    /// Whoever leaves a card alone has seen it. That goes for the ones of the same answer, and for one that was in line before.
    func testNoCardComesUpTwice() async throws {
        var now = Date()
        desk.time = { now }
        func leaveAlone() { now = now.addingTimeInterval(Desk.offers + 1); desk.tendBrain() }
        for left in ["乙", "甲"] {
            judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5]))
                : $0.input.contains("乙") ? nil : .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
            writes(["甲", "乙"])
            desk.ask("几件事")
            _ = await eventually { self.desk.offer?.task == "甲" }
            judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
            judge.release()
            await scene.settle()
            XCTAssertEqual(desk.more(than: try XCTUnwrap(desk.offer?.id)), 1)
            if left == "乙" { desk.drop(try XCTUnwrap(desk.offer?.id)) }
            XCTAssertEqual(desk.offer?.task, left, "the second follows the first")
            leaveAlone()
            XCTAssertNil(desk.offer, left)
            scene.close()
            scene = try Scene()
            desk.time = { now }
        }
        let first = try await aCardWithAnotherBehindIt()
        // The user takes it before its turn, and it does not get there.
        desk.launch = { _, _, _, done in done(nil, CocoaError(.fileNoSuchFile)) }
        desk.accept(try XCTUnwrap(desk.waiting.first { $0.task == "甲" }?.id))
        await pause()
        desk.drop(first)
        XCTAssertEqual(desk.offer?.task, "甲")
        leaveAlone()
        XCTAssertNil(desk.offer)
    }

    /// Both picks were made while another answer's card stood there. The second follows the first, has its two minutes, and that was it.
    func testTheSecondOfTwoInLineComesUpOnce() async throws {
        var now = Date()
        desk.time = { now }
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        writes(["甲", "乙"])
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
        judge.reply = { $0.input.contains("改样式") ? .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) : nil }
        desk.ask("改样式")
        _ = await eventually { self.desk.offer != nil }
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        judge.release()
        await scene.settle()
        for task in ["改样式", "甲"] {
            XCTAssertEqual(desk.offer?.task, task)
            desk.drop(try XCTUnwrap(desk.offer?.id))
        }
        XCTAssertEqual(desk.offer?.task, "乙")
        now = now.addingTimeInterval(Desk.offers + 1)
        desk.tendBrain()
        XCTAssertNil(desk.offer)
    }

    /// The card of the next answer takes its place a moment after it came up. It is back once that one is dealt with.
    func testACardThatHadToMakeRoomComesBack() async throws {
        for way in ["is picked for", "is written by Codex", "could not be picked for"] {
            scene.close()
            scene = try Scene()
            judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
            writes(["甲"])
            desk.ask("几件事")
            _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
            desk.ask("改样式")
            _ = await eventually { self.judge.asked.count == 3 }
            judge.reply = { $0.input.contains("甲") ? .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) : nil }
            judge.release()
            _ = await eventually { self.desk.offer?.task == "甲" }
            XCTAssertEqual(desk.offer?.task, "甲", way)
            switch way {
            case "is picked for": judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
            case "is written by Codex":
                judge.reply = { $0.input.contains("改样式") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
                writes(["改样式"], app: "codex")
            default:
                judge.reply = { _ in .failure(.down) }
                talker.work = { $0.done(.failure(.timedOut)) }
            }
            judge.release()
            await scene.settle()
            XCTAssertEqual(desk.offer?.task, "改样式", way)
            XCTAssertEqual(desk.more(than: try XCTUnwrap(desk.offer?.id)), 1, way)
            desk.drop(try XCTUnwrap(desk.offer?.id))
            XCTAssertEqual(desk.offer?.task, "甲", way)
            desk.drop(try XCTUnwrap(desk.offer?.id))
            XCTAssertNil(desk.offer, way)
        }
    }

    /// It was there first, so it is back before one that has not been there yet.
    func testTheCardThatMadeRoomGoesBeforeTheOthersInLine() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        for task in ["甲", "乙"] {
            let asked = judge.asked.count
            writes([task])
            desk.ask("几件事")
            _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == asked + 2 }
        }
        desk.ask("改样式")
        _ = await eventually { self.judge.asked.count == 5 }
        for (task, there) in [("甲", "甲"), ("乙", "甲"), ("改样式", "改样式")] {
            judge.reply = { $0.input.contains(task) ? .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) : nil }
            judge.release()
            _ = await eventually { self.desk.waiting.contains { $0.task == task } }
            XCTAssertEqual(desk.offer?.task, there, task)
        }
        for next in ["甲", "乙", nil] {
            desk.drop(try XCTUnwrap(desk.offer?.id))
            XCTAssertEqual(desk.offer?.task, next)
        }
    }

    /// The first of two was on its way when another answer's card took the place. The second still has its turn.
    func testTheSecondOfAnAnswerIsNotLostWithTheFirst() async throws {
        slowApps()
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        writes(["甲", "乙"])
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 3 }
        desk.ask("改样式")
        _ = await eventually { self.judge.asked.count == 4 }
        judge.reply = { $0.input.contains("改样式") ? nil : .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        judge.release()
        _ = await eventually { self.desk.waiting.count == 2 }
        XCTAssertEqual(desk.offer?.task, "甲")
        XCTAssertTrue(desk.accept(try XCTUnwrap(desk.offer?.id)))
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        judge.release()
        await scene.settle()
        XCTAssertEqual(desk.offer?.task, "改样式")
        landed[0](NSRunningApplication.current, nil)
        await pause()
        desk.drop(try XCTUnwrap(desk.offer?.id))
        XCTAssertEqual(desk.offer?.task, "乙")
    }

    /// Only a card nobody has seen comes up later. One the user passed over does not, wherever that was.
    func testACardThatWasPassedOverDoesNotComeBack() async throws {
        for place in ["beside the ball", "in the open list", "folded in the open list"] {
            several()
            await scene.say("旧的")
            XCTAssertEqual(desk.offer?.task, "旧的")
            desk.expanded = place != "beside the ball"
            if place.hasPrefix("folded") { desk.showing = nil }
            await scene.say("新的")
            desk.expanded = false
            desk.drop(try XCTUnwrap(scene.card?.id))
            desk.tendBrain()
            XCTAssertNil(desk.offer, place)
            XCTAssertEqual(desk.waiting.map(\.task), ["旧的"], "it still waits in the conversation")
            scene.close()
            scene = try Scene()
        }
    }

    /// The place is taken by the notice of an app about to be quit, or the list is open. The two minutes start after that.
    func testACardIsNotGivenUpBeforeItCouldBeSeen() async throws {
        var now = Date()
        desk.time = { now }
        several()
        desk.closing = Closing(id: "x", name: "X", quiet: 4 * 3600, at: now.addingTimeInterval(desk.closingLead))
        await scene.say("改脚本")
        now = now.addingTimeInterval(Desk.offers + 1)
        desk.tendBrain()
        XCTAssertNotNil(desk.offer)
        desk.closing = nil
        desk.expanded = true
        now = now.addingTimeInterval(Desk.offers + 1)
        desk.tendBrain()
        XCTAssertNotNil(desk.offer)
        desk.expanded = false
        now = now.addingTimeInterval(Desk.offers - 1)
        desk.tendBrain()
        XCTAssertNotNil(desk.offer)
        now = now.addingTimeInterval(2)
        desk.tendBrain()
        XCTAssertNil(desk.offer)
    }

    /// The app is slow to open, and Codex is done before it is there.
    func testATaskOnItsWayIsNotOfferedAgain() async throws {
        for unasked in [true, false] {
            desk.setDirect(unasked)
            slowApps()
            judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
            var open: TalkerStandIn.Turn?
            talker.work = { turn in
                _ = turn.call("desk_dispatch", ["task": "甲", "app": "codex"])
                _ = turn.call("desk_dispatch", ["task": "乙", "app": "claudecode"])
                open = turn
            }
            desk.ask("几件事")
            _ = await eventually { open != nil }
            let first = try XCTUnwrap(desk.talk.last?.proposals.first?.id)
            if !unasked { XCTAssertTrue(desk.accept(first)) }
            XCTAssertEqual(landed.count, 1)
            open?.done(.success(BrainAnswer(text: "两件。")))
            await scene.settle()
            XCTAssertEqual(desk.offer?.task, "乙", "the one that is not on its way")
            // It does not get there after all, and nobody was looking at it.
            landed[0](nil, CocoaError(.fileNoSuchFile))
            await pause()
            desk.drop(try XCTUnwrap(desk.offer?.id))
            XCTAssertEqual(desk.offer?.task, "甲")
            desk.drop(first)
            XCTAssertNil(desk.offer)
        }
    }

    /// Launch Services takes one hand-over at a time. A click that comes too soon is not lost without a word.
    func testAClickThatComesTooSoonIsSaid() async throws {
        several()
        writes(["甲", "乙", "丙"])
        for expanded in [true, false] {
            slowApps()
            desk.expanded = expanded
            await scene.say("几件事")
            let ids = try XCTUnwrap(desk.talk.last?.proposals.map(\.id))
            (desk.notice, desk.bubble) = (nil, nil)
            XCTAssertTrue(desk.accept(ids[0]))
            // The second click of a double click is about the same card.
            XCTAssertFalse(desk.accept(ids[0]))
            XCTAssertNil(desk.notice)
            XCTAssertNil(desk.bubble)
            XCTAssertFalse(desk.accept(ids[1]))
            let said = "上一个任务还在交过去，稍等再点。"
            XCTAssertEqual([desk.notice, desk.bubble?.text], expanded ? [said, nil] : [nil, said], "only the open list shows a notice")
            // It is not true any more once the first one is there.
            landed[0](NSRunningApplication.current, nil)
            await pause()
            XCTAssertNil(desk.notice)
            XCTAssertTrue(desk.accept(ids[1]))
            landed[1](NSRunningApplication.current, nil)
            await pause()
            desk.forgetTalk()
        }
    }

    /// The card stands there with all its buttons until the app is up. Whoever would rather have another one is told that it is too late.
    func testNamingAnotherAppForATaskOnItsWayIsAnswered() async throws {
        several()
        for (unasked, expanded) in [(false, true), (false, false), (true, true)] {
            slowApps()
            desk.setDirect(unasked)
            desk.expanded = expanded
            (desk.notice, desk.bubble) = (nil, nil)
            await scene.say("改脚本")
            let id = try XCTUnwrap(scene.card?.id), said = "这个任务正在交给 Codex，来不及改了。"
            if !unasked { XCTAssertTrue(desk.accept(id)) }
            XCTAssertEqual(landed.count, 1)
            XCTAssertFalse(desk.accept(id, as: try scene.client("Claude Code")))
            XCTAssertEqual([desk.notice, desk.bubble?.text], expanded ? [said, nil] : [nil, said])
            XCTAssertEqual(landed.count, 1)
            landed[0](NSRunningApplication.current, nil)
            await pause()
            XCTAssertNil(desk.notice, "it is not true any more")
            XCTAssertEqual([scene.card?.name, desk.bubble?.text], ["Codex", "任务已复制，在 Codex 里粘贴后发送"])
        }
    }

    /// The first app takes so long that the user goes on. When it is there at last, the second task is still on its way.
    func testAnAppThatIsLateDoesNotMakeWayForAThirdTask() async throws {
        var now = Date()
        desk.time = { now }
        several()
        slowApps()
        for task in ["甲", "乙", "丙"] { await scene.say(task) }
        let ids = desk.waiting.map(\.id)
        XCTAssertTrue(desk.accept(ids[0]))
        now = now.addingTimeInterval(6)
        XCTAssertTrue(desk.accept(ids[1]))
        landed[0](NSRunningApplication.current, nil)
        await pause()
        XCTAssertFalse(desk.accept(ids[2]))
        XCTAssertEqual(landed.count, 2)
        landed[1](NSRunningApplication.current, nil)
        await pause()
        XCTAssertTrue(desk.accept(ids[2]))
    }

    /// Both apps are to do the very same. The second card is a task of its own, and only has to wait.
    func testTheSameWordsForTwoAppsAreTwoTasks() async throws {
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        talker.work = { turn in
            for app in ["codex", "claudecode"] { _ = turn.call("desk_dispatch", ["task": "写一份测试方案", "app": app]) }
            turn.done(.success(BrainAnswer(text: "各写一份。")))
        }
        for open in [false, true] {
            slowApps()
            desk.expanded = open
            await scene.say("几件事")
            let ids = try XCTUnwrap(desk.talk.last?.proposals.map(\.id))
            XCTAssertTrue(desk.accept(ids[0]))
            XCTAssertFalse(desk.accept(ids[1]))
            XCTAssertEqual(open ? desk.notice : desk.bubble?.text, "上一个任务还在交过去，稍等再点。")
            landed[0](NSRunningApplication.current, nil)
            await pause()
            XCTAssertTrue(desk.accept(ids[1]))
            landed[1](NSRunningApplication.current, nil)
            await pause()
            XCTAssertEqual(desk.talk.last?.proposals.map(\.name), ["Codex", "Claude Code"])
            desk.bubble = nil
        }
        // To turn the second down is to say nothing about the first.
        await scene.say("几件事")
        let ids = try XCTUnwrap(desk.talk.last?.proposals.map(\.id))
        XCTAssertTrue(desk.accept(ids[0]))
        desk.drop(ids[1])
        XCTAssertNil(desk.bubble)
        XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.waiting, .dropped])
    }

    /// The app is about to come up with the task, so it is too late for that as well.
    func testTurningDownATaskOnItsWayIsAnswered() async throws {
        let late = "这个任务正在交给 Codex，来不及改了。", note = "任务已复制，在 Codex 里粘贴后发送"
        var now = Date()
        desk.time = { now }
        several()
        talker.work = { _ in }
        for open in [true, false] { for way in ["不用了", "不是任务"] {
            slowApps()
            desk.expanded = open
            await scene.say("改脚本")
            let id = try XCTUnwrap(scene.card?.id)
            XCTAssertTrue(desk.accept(id))
            now = now.addingTimeInterval(6)
            if way == "不用了" { desk.drop(id) } else { desk.answerInstead(id) }
            XCTAssertEqual(open ? desk.notice : desk.bubble?.text, late, way)
            landed[0](NSRunningApplication.current, nil)
            await pause()
            XCTAssertNil(desk.notice)
            XCTAssertEqual(desk.bubble?.text, note)
            if way == "不用了" { XCTAssertEqual(scene.card?.state, .handed) }
            desk.stopThinking()
            await scene.settle()
            desk.bubble = nil
        } }
        // By now another one is on its way, and the words would name the app of that.
        slowApps()
        for task in ["甲", "乙"] { await scene.say(task) }
        let ids = desk.waiting.suffix(2).map(\.id)
        XCTAssertTrue(desk.accept(ids[0]))
        now = now.addingTimeInterval(6)
        XCTAssertTrue(desk.accept(ids[1], as: try scene.client("Claude Code")))
        desk.drop(ids[0])
        XCTAssertNil(desk.bubble)
        // After half a minute nobody counts on the app any more, and the card can be turned down like any other.
        for (wait, said) in [(29.0, late), (31, nil)] {
            slowApps()
            await scene.say("改脚本")
            let id = try XCTUnwrap(scene.card?.id)
            now = now.addingTimeInterval(60)
            XCTAssertTrue(desk.accept(id))
            now = now.addingTimeInterval(wait)
            desk.drop(id)
            XCTAssertEqual(desk.bubble?.text, said)
            XCTAssertEqual(scene.card?.state, .dropped)
            desk.bubble = nil
        }
    }

    /// The same for what is typed for an app. The list closes when the first task is there, with the next one still in it.
    func testATypedTaskThatComesTooSoonIsAnswered() async throws {
        slowApps()
        desk.expanded = true
        desk.aim(at: try scene.client("Codex"))
        desk.task = "甲"
        desk.submit()
        // Return pressed twice.
        desk.submit()
        XCTAssertNil(desk.notice)
        desk.aim(at: try scene.client("Claude Code"))
        desk.submit()
        XCTAssertEqual(desk.notice, "这个任务正在交给 Codex，来不及改了。")
        desk.task = "乙"
        desk.submit()
        XCTAssertEqual(desk.notice, "上一个任务还在交过去，稍等再点。")
        XCTAssertEqual(landed.count, 1)
        landed[0](NSRunningApplication.current, nil)
        await pause()
        XCTAssertNil(desk.notice)
        XCTAssertEqual(desk.task, "乙")
        desk.submit()
        XCTAssertEqual(landed.count, 2)
    }

    /// The first of two tasks was taken up while Codex was still at it. What it says in the end waits until the note about that has gone.
    /// The app may still be on its way by then. It closes the list or covers the conversation, so that is no place to have read it.
    func testTheClosingWordsAreSaidOnceTheNoteOfAHandOverIsGone() async throws {
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        let note = "任务已复制，在 Codex 里粘贴后发送"
        // Of a task that has been dealt with there is no more to say, unless Codex asks something or did not get to the end.
        let ends: [(Result<BrainAnswer, BrainFailure>, String?)] = [(.success(BrainAnswer(text: "第二件说的是哪个脚本？")), "大脑：第二件说的是哪个脚本？"),
                                                                    (.success(BrainAnswer(text: "交给了 Codex，它现在空着，等你确认。")), nil),
                                                                    (.failure(.timedOut), "大脑：等了很久没有回答，已停止。"),
                                                                    (.failure(.failed("You've hit your usage limit.")), "大脑：没有得到回答。Codex 说：You've hit your usage limit."),
                                                                    (.failure(.stopped), nil)]
        for unasked in [false, true] { for (end, said) in ends { for front in ["the app", "nothing yet", "the list", "the conversation"] {
            let what = "\(unasked) \(end) \(front)"
            desk.forgetTalk()
            desk.bubble = nil
            desk.setDirect(unasked)
            slowApps()
            var open: TalkerStandIn.Turn?
            talker.work = { turn in
                _ = turn.call("desk_dispatch", ["task": "甲", "app": "codex"])
                open = turn
            }
            desk.expanded = front == "the list"
            if front == "the conversation" { desk.studying = { true } }
            desk.ask("几件事")
            _ = await eventually { open != nil }
            if !unasked { XCTAssertTrue(desk.accept(try XCTUnwrap(scene.card?.id)), what) }
            if front == "the app" {
                landed[0](NSRunningApplication.current, nil)
                await pause()
                XCTAssertEqual(desk.bubble?.text, note, what)
            }
            open?.done(end)
            await scene.settle()
            desk.tendBrain()
            if front != "the app" {
                XCTAssertNil(desk.bubble, what)
                desk.studying = { false }
                landed[0](NSRunningApplication.current, nil)
                await pause()
            }
            XCTAssertFalse(desk.expanded, what)
            desk.tendBrain()
            XCTAssertEqual(desk.bubble?.text, note, what)
            desk.bubble = nil
            desk.tendBrain()
            XCTAssertEqual(desk.bubble?.text, said, what)
            desk.bubble = nil
            desk.tendBrain()
            XCTAssertNil(desk.bubble, "it is said once, \(what)")
        } } }
    }

    /// A task with a card goes over from there, now or later. Said once more, it would go over twice.
    func testATaskWithACardIsNotToBeSaidAgain() async throws {
        let again = "可以再说一次。"
        for (fate, state, rest) in [("waits", .waiting, ""), ("was turned down", .dropped, again), ("was not written", .waiting, ""), ("is none", nil, again),
                                    ("went over", .handed, ""), ("is on its way", .waiting, ""), ("is on its way, unwanted", .dropped, "")]
            as [(String, Proposal.State?, String)] {
            judge.reply = { _ in .success(Say.answers(fate == "is none" ? .question : .several, ["Codex": 0.5, "Claude Code": 0.5])) }
            desk.setDirect(fate == "went over" || fate.hasPrefix("is on its way"))
            if fate.hasPrefix("is on its way") { slowApps() }
            talker.work = { turn in
                if !["was not written", "is none"].contains(fate) { _ = turn.call("desk_dispatch", ["task": fate, "app": "codex"]) }
                if state == .dropped, let card = self.scene.card { self.desk.drop(card.id) }
                turn.done(.failure(.timedOut))
            }
            await scene.say("几件事")
            XCTAssertEqual(scene.card?.state, state, fate)
            XCTAssertEqual(desk.talk.last?.text, "等了很久没有回答，已停止。" + rest, fate)
            guard !landed.isEmpty else { continue }
            landed.forEach { $0(NSRunningApplication.current, nil) }
            // Turned down that late, it goes over all the same.
            let handed = await eventually { self.scene.card?.state == .handed }
            XCTAssertTrue(handed, fate)
        }
    }

    /// An app is still being picked for the task. Its card comes up in a moment, and is what the user has to see.
    func testTheEndIsNotSaidWhileACardIsStillToCome() async throws {
        let ends: [Result<BrainAnswer, BrainFailure>] = [.success(BrainAnswer(text: "另一件说的是哪个文件？")), .failure(.timedOut)]
        for end in ends {
            judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
            talker.work = { turn in
                _ = turn.call("desk_dispatch", ["task": "甲"])
                turn.done(end)
            }
            desk.ask("几件事")
            _ = await eventually { self.desk.talk.last?.proposals.count == 1 && self.desk.thinking == nil }
            desk.tendBrain()
            XCTAssertEqual(scene.card?.state, .choosing)
            XCTAssertNil(desk.bubble, "\(end)")
            judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
            judge.release()
            await scene.settle()
            XCTAssertEqual(desk.offer?.task, "甲")
            XCTAssertNil(desk.bubble, "\(end)")
            desk.drop(try XCTUnwrap(scene.card?.id))
        }
    }

    /// The conversation is in front and shows the card. It is not put before the user once more when they turn to something else.
    func testACardInTheConversationIsNotOfferedAgain() async throws {
        several()
        desk.studying = { true }
        await scene.say("改脚本")
        XCTAssertEqual(scene.card?.state, .waiting)
        XCTAssertNil(desk.offer)
        desk.studying = { false }
        desk.tendBrain()
        XCTAssertNil(desk.offer)
    }

    /// The same goes for a card. The second task is written while the app of the first is still on its way.
    func testACardThatIsMadeWhileAnAppComesUpIsThereAfterwards() async throws {
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        for front in ["the list", "the conversation"] {
            slowApps()
            var open: TalkerStandIn.Turn?
            talker.work = { turn in
                _ = turn.call("desk_dispatch", ["task": "甲", "app": "codex"])
                open = turn
            }
            desk.expanded = front == "the list"
            if front == "the conversation" { desk.studying = { true } }
            desk.ask("几件事")
            _ = await eventually { open != nil }
            XCTAssertTrue(desk.accept(try XCTUnwrap(scene.card?.id)))
            _ = open?.call("desk_dispatch", ["task": "乙", "app": "claudecode"])
            open?.done(.success(BrainAnswer(text: "两件。")))
            await scene.settle()
            desk.studying = { false }
            landed[0](NSRunningApplication.current, nil)
            await pause()
            XCTAssertFalse(desk.expanded)
            XCTAssertEqual(desk.offer?.task, "乙", front)
            desk.forgetTalk()
        }
    }

    /// The user does not wait for the answer and clicks a row in the open list. The app takes a while to start, and the list closes when it is there.
    /// Of two that were clicked, the last one closes it.
    func testWhatComesWhileARowIsOpeningIsThereAfterwards() async throws {
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        for rows in [["Codex"], ["Codex", "Claude Code"]] { for task in [nil, "甲"] {
            let what = "\(rows) \(task ?? "a question")"
            slowApps()
            var open: TalkerStandIn.Turn?
            talker.work = { open = $0 }
            desk.expanded = true
            desk.ask("几件事")
            _ = await eventually { open != nil }
            for row in rows { desk.show(try scene.client(row)) }
            for done in landed.dropLast() { done(NSRunningApplication.current, nil) }
            await pause()
            if let task { _ = open?.call("desk_dispatch", ["task": task, "app": "codex"]) }
            open?.done(.success(BrainAnswer(text: "另一件说的是哪个文件？")))
            await scene.settle()
            desk.tendBrain()
            XCTAssertNil(desk.bubble, what)
            XCTAssertTrue(desk.expanded, what)
            landed.last?(NSRunningApplication.current, nil)
            await pause()
            XCTAssertFalse(desk.expanded, what)
            desk.tendBrain()
            XCTAssertEqual(desk.offer?.task, task, what)
            XCTAssertEqual(desk.bubble?.text, task == nil ? "大脑：另一件说的是哪个文件？" : nil, what)
            desk.forgetTalk()
            desk.bubble = nil
        } }
    }

    /// macOS may ask something before it opens an app, or never answer at all.
    func testAnAppThatNeverAnswersDoesNotSilenceTheBrain() async throws {
        var now = Date()
        desk.time = { now }
        slowApps()
        XCTAssertTrue(desk.hand("直接交的", to: try scene.client("Codex")))
        judge.reply = { _ in .success(Say.answers(.question)) }
        talker.work = { $0.done(.success(BrainAnswer(text: "都空着。"))) }
        await scene.say("谁空着")
        for wait in [0.0, 10, 19] {
            now = now.addingTimeInterval(wait)
            desk.tendBrain()
            XCTAssertNil(desk.bubble, "some take their time")
        }
        now = now.addingTimeInterval(2)
        desk.tendBrain()
        XCTAssertEqual(desk.bubble?.text, "大脑：都空着。")
    }

    /// They are not said any more once the user goes on, or has had them in the open list.
    func testClosingWordsThatWaitedAreNotSaidTooLate() async throws {
        for way in ["the next words", "the open list", "a new conversation"] {
            judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
            var open: TalkerStandIn.Turn?
            talker.work = { turn in
                _ = turn.call("desk_dispatch", ["task": "甲", "app": "codex"])
                open = turn
            }
            desk.ask("几件事")
            _ = await eventually { open != nil }
            desk.accept(try XCTUnwrap(scene.card?.id))
            _ = await eventually { self.desk.bubble != nil }
            open?.done(.success(BrainAnswer(text: "第二件说的是哪个脚本？")))
            await scene.settle()
            switch way {
            case "the next words": await scene.say("改样式")
            case "the open list": desk.expanded = true
            default: desk.forgetTalk()
            }
            desk.bubble = nil
            desk.tendBrain()
            desk.expanded = false
            desk.tendBrain()
            XCTAssertNil(desk.bubble, way)
            desk.forgetTalk()
        }
    }

    /// A reminder is up beside the ball, and the answer comes in the list or the conversation. It is not said once more after that.
    func testAnAnswerInViewIsNotSaidAfterANoteEither() async throws {
        judge.reply = { _ in .success(Say.answers(.question)) }
        for front in ["the list", "the conversation"] {
            desk.expanded = front == "the list"
            if front == "the conversation" { desk.studying = { true } }
            talker.work = { [desk] turn in
                desk.bubble = Note("Codex 在等你")
                turn.done(.success(BrainAnswer(text: "都空着。")))
            }
            await scene.say("谁空着")
            desk.expanded = false
            desk.studying = { false }
            desk.tendBrain()
            XCTAssertEqual(desk.bubble?.text, "Codex 在等你", front)
            desk.bubble = nil
            desk.tendBrain()
            XCTAssertNil(desk.bubble, front)
        }
    }

    /// The note says what is left to do in the app that is in front by now. Codex's closing words can be read in the list.
    func testTheClosingWordsLeaveTheNoteOfAHandOverAlone() async throws {
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        var open: TalkerStandIn.Turn?
        talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": "甲", "app": "codex"])
            open = turn
        }
        desk.expanded = true
        desk.ask("几件事")
        _ = await eventually { open != nil }
        desk.accept(try XCTUnwrap(scene.card?.id))
        _ = await eventually { self.scene.card?.state == .handed }
        XCTAssertFalse(desk.expanded)
        XCTAssertEqual(desk.bubble?.text, "任务已复制，在 Codex 里粘贴后发送")
        open?.done(.success(BrainAnswer(text: "整理成了一件。")))
        await scene.settle()
        XCTAssertEqual(desk.bubble?.text, "任务已复制，在 Codex 里粘贴后发送")
        XCTAssertEqual(desk.talk.last?.text, "整理成了一件。")
    }

    /// The list is open and Codex is still at it. The first task is turned down, and then it writes the next one.
    func testTheListGoesOnShowingAnAnswerThatIsNotDone() async throws {
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        var open: TalkerStandIn.Turn?
        talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": "甲", "app": "codex"])
            open = turn
        }
        desk.expanded = true
        desk.ask("几件事")
        _ = await eventually { open != nil }
        desk.drop(try XCTUnwrap(scene.card?.id))
        _ = open?.call("desk_dispatch", ["task": "乙", "app": "codex"])
        XCTAssertEqual(desk.shown?.proposals.map(\.state), [.dropped, .waiting])
        open?.done(.success(BrainAnswer(text: "")))
        await scene.settle()
        // Once it is done, an answer of which nothing is left to see goes.
        desk.drop(try XCTUnwrap(scene.card?.id))
        XCTAssertNil(desk.shown)
    }

    // MARK: Stopping

    func testStoppingWhileItIsAskedAsksNobodyElse() async {
        judge.reply = { _ in nil }
        desk.ask("改脚本")
        _ = await eventually { self.judge.asked.count == 1 }
        XCTAssertNotNil(desk.thinking)
        desk.stopThinking()
        XCTAssertNil(desk.thinking)
        XCTAssertEqual(desk.talk.last?.text, "已停止。")
        XCTAssertTrue(judge.requests[0].stopped)
        // An answer that comes all the same is not heard.
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 1])) }
        judge.release()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(desk.talk.count, 2)
        XCTAssertTrue(talker.turns.isEmpty)
        XCTAssertEqual(scene.card, nil)
    }

    func testStoppingTheTalkingModelTakesBackWhatIsStillBeingPickedFor() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": "甲"])
            _ = turn.call("desk_dispatch", ["task": "乙"])
        }
        desk.ask("几件事")
        _ = await eventually { self.desk.undecided.count == 2 && self.judge.asked.count == 2 }
        XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.choosing, .choosing])
        desk.stopThinking()
        await scene.settle()
        XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.dropped, .dropped])
        XCTAssertNil(desk.bubble, "whoever stopped it knows")
        XCTAssertTrue(judge.requests[1].stopped)
        XCTAssertNil(desk.deciding)
        XCTAssertEqual(judge.asked.count, 2)
    }

    /// The command line may take seconds to be gone. From the click on its tasks are off the table all the same.
    func testNothingComesOfATaskOnceStopWasPressed() async throws {
        desk.setDirect(true)
        judge.reply = { asked in
            asked.input.contains("丙") ? nil : .success(Say.answers(asked.input.contains("几件") ? .several : .task, ["Codex": 0.5, "Claude Code": 0.5]))
        }
        talker.lingers = true
        talker.work = { turn in for task in ["甲", "丙", "丁"] { _ = turn.call("desk_dispatch", ["task": task]) } }
        desk.ask("几件事")
        _ = await eventually { self.judge.asked.count == 3 }
        XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.waiting, .choosing, .choosing])
        XCTAssertNotNil(desk.talk.last?.proposals.first?.why)
        desk.stopThinking()
        XCTAssertNotNil(desk.brainRun, "it is not gone yet")
        XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.dropped, .dropped, .dropped])
        XCTAssertEqual(desk.talk.last?.proposals.compactMap(\.why), [], "a card that is gone asks nothing")
        XCTAssertTrue(judge.requests[2].stopped)
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        judge.release()
        talker.turns[0].done(.success(BrainAnswer(text: "三件。")))
        await scene.settle()
        XCTAssertEqual(desk.talk.last?.text, "已停止。")
        XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.dropped, .dropped, .dropped])
        XCTAssertEqual(judge.asked.count, 3)
        XCTAssertTrue(scene.opened.isEmpty)
    }

    /// The first task of an answer goes over by itself. Stop comes before its pick does.
    func testAPickThatComesAfterStopHandsNothingOver() async throws {
        desk.setDirect(true)
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        talker.lingers = true
        talker.work = { _ = $0.call("desk_dispatch", ["task": "甲"]) }
        desk.ask("几件事")
        _ = await eventually { self.judge.asked.count == 2 }
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        // The answer is on its way when stop is pressed.
        judge.release()
        desk.stopThinking()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(scene.opened.isEmpty)
        XCTAssertEqual(scene.card?.state, .dropped)
    }

    /// Stop is for what was said last. What came before it is still being picked for.
    func testStoppingLeavesEarlierPicksAlone() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        talker.work = { turn in
            for task in ["甲", "乙"] { _ = turn.call("desk_dispatch", ["task": task]) }
            turn.done(.success(BrainAnswer(text: "两件。")))
        }
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
        let earlier = try XCTUnwrap(desk.talk.last?.id)
        func states() -> [Proposal.State]? { desk.talk.first { $0.id == earlier }?.proposals.map(\.state) }
        // Stopped while the decision model has the words, and while the talking model does.
        desk.ask("改样式")
        _ = await eventually { self.judge.asked.count == 3 }
        desk.stopThinking()
        XCTAssertEqual(desk.talk.last?.text, "已停止。")
        XCTAssertEqual(states(), [.choosing, .choosing])
        XCTAssertEqual(judge.requests.map(\.stopped), [false, false, true])
        talker.work = { _ in }
        desk.ask("几件别的事")
        _ = await eventually { self.desk.brainRun != nil }
        desk.stopThinking()
        _ = await eventually { self.desk.brainRun == nil }
        XCTAssertEqual(states(), [.choosing, .choosing])
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        judge.release()
        await scene.settle()
        XCTAssertEqual(states(), [.waiting, .waiting])
        XCTAssertEqual(desk.talk.first { $0.id == earlier }?.proposals.map(\.name), ["Codex", "Codex"])
    }

    /// The answer was complete when the user pressed stop, and arrives a moment later.
    func testAnAnswerThatCrossesTheStopComesTooLate() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        desk.setDirect(true)
        var late: TalkerStandIn.Turn?
        talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": "甲"])
            late = turn
        }
        desk.ask("几件事")
        _ = await eventually { late != nil && self.judge.asked.count == 2 }
        late?.done(.success(BrainAnswer(text: "交好了。", input: 5)))
        desk.stopThinking()
        XCTAssertTrue(late?.call("desk_dispatch", ["task": "乙", "app": "codex"]).failed == true, "nothing more is carried out")
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 1])) }
        judge.release()
        await scene.settle()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(desk.talk.last?.text, "已停止。")
        XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.dropped])
        XCTAssertTrue(scene.opened.isEmpty)
        XCTAssertNil(desk.offer)
        XCTAssertEqual(desk.spent.input, 5, "what it used is counted all the same")
    }

    /// Codex reached past its tools and is being cut off when the user presses stop. It is not to be trusted all the same.
    func testStopDoesNotHideThatCodexWasCutOff() async throws {
        several()
        talker.lingers = true
        for wrote in [false, true] {
            var open: TalkerStandIn.Turn?
            talker.work = { turn in
                if wrote { _ = turn.call("desk_dispatch", ["task": "甲", "app": "codex"]) }
                open = turn
            }
            desk.bubble = nil
            desk.ask("几件事")
            _ = await eventually { open != nil }
            desk.stopThinking()
            open?.done(.failure(.foreign("command_execution")))
            await scene.settle()
            guard case .refused = desk.engineState else { return XCTFail("it has to be checked again") }
            XCTAssertNil(desk.preferences.string(forKey: Desk.checkedKey))
            XCTAssertEqual(desk.bubble?.text.hasPrefix("大脑：Codex 想用 Harness Desk 没有提供的能力（command_execution）"), true)
            // Stop was pressed, so nothing is left to be handed over.
            XCTAssertNil(desk.offer)
            XCTAssertTrue(desk.waiting.isEmpty)
            desk.preferences.set("stand-in", forKey: Desk.checkedKey)
            desk.survey()
        }
        // The same while its tools are being checked.
        desk.preferences.removeObject(forKey: Desk.checkedKey)
        desk.survey()
        XCTAssertEqual(desk.engineState, .unchecked)
        var probe: TalkerStandIn.Turn?
        talker.work = { probe = $0 }
        desk.checkEngine()
        _ = await eventually { probe != nil }
        desk.stopThinking()
        probe?.done(.failure(.foreign("command_execution")))
        await scene.settle()
        guard case .refused = desk.engineState else { return XCTFail("the check did not pass") }
    }

    /// The only stop button of a check is the one beside it, and it stops the check. What was said can still be handed over.
    func testStoppingACheckKeepsWhatWasSaid() async throws {
        desk.preferences.removeObject(forKey: Desk.checkedKey)
        desk.survey()
        talker.work = { _ in }
        several()
        desk.ask("几件事")
        _ = await eventually { self.desk.engineState == .checking }
        desk.stopThinking()
        await scene.settle()
        XCTAssertEqual(desk.talk.last?.text, "核对被停下了，这句话没有发给 Codex。")
        XCTAssertEqual([scene.card?.task, desk.offer?.task], ["几件事", "几件事"])
        XCTAssertEqual(desk.engineState, .unchecked)
        // A question holds nothing to hand over, and whoever pressed stop knows.
        judge.reply = { _ in .success(Say.answers(.question, ["Codex": 0.5, "Claude Code": 0.5])) }
        desk.ask("谁空着")
        _ = await eventually { self.desk.engineState == .checking }
        desk.stopThinking()
        await scene.settle()
        XCTAssertEqual(desk.talk.last?.text, "核对被停下了，这句话没有发给 Codex。")
        XCTAssertNil(desk.offer)
        XCTAssertNil(desk.bubble)
    }

    /// The send button stands where the stop button was a moment ago.
    func testTheSecondHalfOfADoubleClickOnStopSendsNothing() async throws {
        judge.reply = { _ in nil }
        desk.ask("改脚本")
        _ = await eventually { self.judge.asked.count == 1 }
        desk.stopThinking()
        var sent = 0
        desk.unlessStopping { sent += 1 }
        XCTAssertEqual(sent, 0)
        desk.idleSince = Date().addingTimeInterval(-Desk.secondHalf)
        desk.unlessStopping { sent += 1 }
        XCTAssertEqual(sent, 1)
        // The same when the answer comes just as the user goes for stop.
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        await scene.say("改样式")
        desk.unlessStopping { sent += 1 }
        XCTAssertEqual(sent, 1)
    }

    /// And the stop button takes the place of the send button.
    func testTheSecondHalfOfADoubleClickOnSendStopsNothing() async throws {
        var now = Date()
        desk.time = { now }
        for model in ["Google's", "Codex"] {
            judge.reply = { _ in nil }
            talker.work = { _ in }
            desk.setJudges(model == "Google's")
            desk.ask("改脚本")
            _ = await eventually { model == "Codex" ? self.talker.turns.count == 1 : self.judge.asked.count == 1 }
            desk.unlessSending(desk.stopThinking)
            XCTAssertNotNil(desk.thinking, model)
            now = now.addingTimeInterval(Desk.secondHalf)
            desk.unlessSending(desk.stopThinking)
            await scene.settle()
            XCTAssertNil(desk.thinking, model)
            XCTAssertEqual(desk.talk.last?.text, "已停止。", model)
        }
    }

    func testTheUserNeedNotWaitForAPick() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        talker.work = { turn in
            for task in ["甲", "乙", "丙"] { _ = turn.call("desk_dispatch", ["task": task]) }
            turn.done(.success(BrainAnswer(text: "三件。")))
        }
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.desk.undecided.count == 3 && self.desk.deciding != nil && self.judge.asked.count == 2 }
        XCTAssertNil(desk.offer, "there is nothing to offer yet")
        XCTAssertEqual(desk.more(than: UUID()), 3)
        let ids = try XCTUnwrap(desk.talk.last?.proposals.map(\.id))
        XCTAssertFalse(desk.accept(ids[0]), "nobody has picked")
        XCTAssertTrue(desk.accept(ids[0], as: try scene.client("Antigravity")))
        XCTAssertEqual(desk.undecided, [ids[1], ids[2]], "its question is dropped with the click")
        let next = await eventually { self.judge.asked.count == 3 }
        XCTAssertTrue(next, "and the next one put")
        _ = await eventually { self.desk.talk.last?.proposals.first?.state == .handed }
        XCTAssertTrue(judge.requests[1].stopped)
        desk.drop(ids[1])
        XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.handed, .dropped, .choosing])
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        _ = await eventually { self.judge.asked.count == 4 }
        judge.release()
        await scene.settle()
        XCTAssertEqual(desk.talk.last?.proposals.last?.name, "Codex")
        XCTAssertEqual(desk.offer?.id, ids[2])
    }

    /// The app the user named does not open, so the task is still theirs to give away.
    func testAnAppThatDoesNotOpenLeavesTheTaskAQuestion() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": "甲"])
            turn.done(.success(BrainAnswer(text: "一件。")))
        }
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
        let gone = try scene.client("Claude Code"), id = try XCTUnwrap(scene.card?.id)
        try FileManager.default.removeItem(at: gone.url)
        XCTAssertTrue(desk.accept(id, as: gone))
        XCTAssertNil(scene.card?.why, "nothing has gone wrong so far")
        _ = await eventually { self.desk.notice != nil }
        XCTAssertEqual(scene.card?.state, .waiting)
        XCTAssertEqual(scene.card?.open, true)
        XCTAssertEqual(scene.card?.why, "刚才没有交成，请再选一个应用。")
        XCTAssertTrue(desk.undecided.isEmpty && scene.opened.isEmpty)
        XCTAssertTrue(desk.accept(id, as: try scene.client("Codex")))
        let went = await eventually { self.scene.card?.state == .handed }
        XCTAssertTrue(went)
        XCTAssertNil(scene.card?.why)
    }

    /// With the ball hidden nothing else tells of it.
    func testACardSaysThatItsHandOverFailedUntilOneSucceeds() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        await scene.say("改脚本")
        let id = try XCTUnwrap(scene.card?.id), open = desk.launch
        desk.expanded = true
        desk.launch = { _, _, _, done in done(nil, CocoaError(.fileNoSuchFile)) }
        desk.accept(id)
        let failed = await eventually { self.scene.card?.why == "刚才没有交成，可以再试一次，或者改交给别的应用。" && self.desk.notice != nil }
        XCTAssertTrue(failed)
        XCTAssertEqual(scene.card?.state, .waiting)
        desk.launch = open
        desk.accept(id)
        let went = await eventually { self.scene.card?.state == .handed }
        XCTAssertTrue(went)
        XCTAssertNil(scene.card?.why)
        // What was said of one task is not said beside the next.
        desk.notice = "One 打开失败"
        await scene.say("写说明")
        XCTAssertNil(desk.notice)
    }

    /// The words of an earlier card are said once more, in a turn of their own.
    func testWordsThatWereNoTaskAreBackWhenNothingComesOfThem() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        talker.work = { $0.done(.failure(.timedOut)) }
        for (typed, back) in [(true, "谁空着"), (false, "")] {
            if typed {
                desk.task = "谁空着"
                desk.submit()
            } else { desk.ask("谁空着") }
            await scene.settle()
            let id = try XCTUnwrap(scene.card?.id)
            await scene.say("写说明")
            desk.answerInstead(id)
            await scene.settle()
            XCTAssertEqual(desk.task, back)
            desk.task = ""
        }
    }

    /// The first try fails only while the second is under way.
    func testAFailureIsNotSaidOfATaskThatWentOverAfterAll() async throws {
        var now = Date()
        desk.time = { now }
        slowApps()
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.8, "Claude Code": 0.2])) }
        await scene.say("改脚本")
        let id = try XCTUnwrap(scene.card?.id)
        XCTAssertTrue(desk.accept(id))
        now = now.addingTimeInterval(6)
        XCTAssertTrue(desk.accept(id))
        landed[0](nil, CocoaError(.fileNoSuchFile))
        await pause()
        XCTAssertEqual(scene.card?.why, "刚才没有交成，可以再试一次，或者改交给别的应用。")
        landed[1](NSRunningApplication.current, nil)
        await pause()
        XCTAssertEqual(scene.card?.state, .handed)
        XCTAssertNil(scene.card?.why)
    }

    /// Codex says in its reply what became of the task. The link takes no more than a certain length.
    func testCodexIsToldWhetherALongTaskWasFilledIn() async throws {
        desk.setJudges(false)
        desk.setDirect(true)
        desk.draftLink = { _ in DraftLink("made-up://new", field: "prompt") }
        for (length, told) in [(40, "已填进"), (4500, "已复制给用户")] {
            var answer = ""
            talker.work = { turn in
                answer = turn.call("desk_dispatch", ["task": String(repeating: "长", count: length), "app": "codex"]).text
                turn.done(.success(BrainAnswer(text: "一件。")))
            }
            await scene.say("一件事")
            let went = await eventually { self.scene.card?.state == .handed }
            XCTAssertTrue(went)
            XCTAssertTrue(answer.contains(told), answer)
            XCTAssertEqual(scene.card?.pasted, told == "已复制给用户")
        }
    }

    /// Nobody clicked, so nobody is looking at the card. When the app does not open, it comes up by itself.
    func testATaskThatWentUnaskedAndDidNotArriveComesUp() async throws {
        desk.setDirect(true)
        var landed: ((NSRunningApplication?, Error?) -> Void)?
        desk.launch = { _, _, _, done in landed = done }
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        await scene.say("改脚本")
        XCTAssertNotNil(landed)
        XCTAssertNil(desk.offer)
        landed?(nil, CocoaError(.fileNoSuchFile))
        _ = await eventually { self.desk.offer != nil }
        XCTAssertEqual(desk.offer?.id, scene.card?.id)
        XCTAssertEqual([scene.card?.state], [.waiting])
        // The same when Codex is still at the answer: the end of that brings the card up.
        landed = nil
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        talker.work = { _ = $0.call("desk_dispatch", ["task": "甲", "app": "codex"]) }
        desk.ask("几件事")
        _ = await eventually { landed != nil }
        landed?(nil, CocoaError(.fileNoSuchFile))
        _ = await eventually { self.desk.notice != nil }
        XCTAssertNil(desk.offer)
        talker.turns[0].done(.success(BrainAnswer(text: "一件。")))
        await scene.settle()
        XCTAssertEqual([desk.offer?.task, desk.offer?.id.uuidString], ["甲", scene.card?.id.uuidString])
        // With the list open the card is before the user already.
        desk.expanded = true
        landed = nil
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        await scene.say("改样式")
        landed?(nil, CocoaError(.fileNoSuchFile))
        _ = await eventually { self.desk.notice != nil }
        XCTAssertNil(desk.offer)
    }

    /// With the list closed, nobody would notice that what they said went nowhere.
    func testWhatWentWrongIsSaidBesideTheBall() async {
        judge.reply = { _ in .success(Say.answers(.question, ["Codex": 0.5, "Claude Code": 0.5])) }
        talker.place = nil
        await scene.say("谁空着？")
        XCTAssertEqual(desk.bubble?.text.hasPrefix("大脑：没有找到 codex 命令"), true)
        desk.bubble = nil
        desk.expanded = true
        await scene.say("谁空着？")
        XCTAssertNil(desk.bubble)
        // Whoever pressed stop knows.
        desk.expanded = false
        judge.reply = { _ in nil }
        desk.ask("改脚本")
        _ = await eventually { self.judge.asked.count == 3 }
        desk.stopThinking()
        XCTAssertEqual(desk.talk.last?.text, "已停止。")
        XCTAssertNil(desk.bubble)
    }

    /// Turned down while the app was opening, the card asks nothing when that then fails.
    func testATaskTurnedDownOnItsWayStaysTurnedDown() async throws {
        var landed: ((NSRunningApplication?, Error?) -> Void)?
        desk.launch = { _, _, _, done in landed = done }
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": "甲"])
            turn.done(.success(BrainAnswer(text: "一件。")))
        }
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
        let id = try XCTUnwrap(scene.card?.id)
        XCTAssertTrue(desk.accept(id, as: try scene.client("Claude Code")))
        _ = await eventually { landed != nil }
        desk.drop(id)
        landed?(nil, CocoaError(.fileNoSuchFile))
        _ = await eventually { self.desk.notice != nil }
        XCTAssertEqual(scene.card?.state, .dropped)
        XCTAssertNil(scene.card?.why)
        XCTAssertNil(desk.offer)
    }

    /// A card stays beside the ball until it is dealt with. The next pick of the same answer waits behind it.
    func testALaterPickDoesNotPushAwayTheCardThatIsThere() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        talker.work = { turn in
            for task in ["甲", "乙"] { _ = turn.call("desk_dispatch", ["task": task]) }
            turn.done(.success(BrainAnswer(text: "两件。")))
        }
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
        judge.reply = { $0.input.contains("甲") ? .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) : nil }
        judge.release()
        _ = await eventually { self.desk.offer != nil }
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.1, "Claude Code": 0.9])) }
        judge.release()
        await scene.settle()
        let first = try XCTUnwrap(desk.offer)
        XCTAssertEqual([first.task, first.name], ["甲", "Codex"])
        XCTAssertEqual(desk.more(than: first.id), 1)
        desk.drop(first.id)
        XCTAssertEqual([desk.offer?.task, desk.offer?.name], ["乙", "Claude Code"])
    }

    /// What the brain is stopped for is said even when a task had gone over before. The note about that has its time first.
    func testThatTheBrainWasCutOffIsAlwaysSaid() async throws {
        let cut = "大脑：Codex 想用 Harness Desk 没有提供的能力（web）", note = "任务已复制，在 Codex 里粘贴后发送"
        desk.setDirect(true)
        judge.reply = { _ in .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) }
        for app in ["codex", "claudecode"] {
            desk.bubble = nil
            talker.work = { turn in
                _ = turn.call("desk_dispatch", ["task": "甲", "app": app])
                _ = turn.call("desk_dispatch", ["task": "乙", "app": app])
                DispatchQueue.main.async { turn.done(.failure(.foreign("web"))) }
            }
            await scene.say("几件事")
            XCTAssertEqual(desk.bubble?.text.contains("粘贴后发送"), true)
            desk.bubble = nil
            desk.tendBrain()
            XCTAssertEqual(desk.bubble?.text.hasPrefix(cut), true)
            XCTAssertEqual(desk.talk.last?.proposals.map(\.state), [.handed, .dropped])
            guard case .refused = desk.engineState else { return XCTFail("it has to be checked again") }
            desk.preferences.set("stand-in", forKey: Desk.checkedKey)
            desk.survey()
        }
        // Before the first task, what the user said comes up as a card, if a decision model is there to pick for it. That alone would not tell.
        for judges in [true, false] { for checks in [false, true] { for before in ["", "a note", "a task on its way"] {
            let what = "\(judges) \(checks) \(before)"
            scene.close()
            scene = try Scene(judges: judges)
            several(["Codex": 0.5, "Claude Code": 0.5])
            slowApps()
            if before == "a note" { desk.bubble = Note(note) }
            if before == "a task on its way" { XCTAssertTrue(desk.hand("直接交的", to: try scene.client("Codex"))) }
            if checks {
                desk.preferences.removeObject(forKey: Desk.checkedKey)
                desk.survey()
            }
            talker.work = { $0.done(.failure(.foreign("web"))) }
            await scene.say("几件事")
            XCTAssertEqual(desk.offer?.task, judges ? "几件事" : nil, what)
            guard case .refused = desk.engineState else { return XCTFail("it has to be checked again") }
            if !landed.isEmpty {
                desk.tendBrain()
                XCTAssertNil(desk.bubble, what)
                landed[0](NSRunningApplication.current, nil)
                await pause()
            }
            if !before.isEmpty {
                desk.tendBrain()
                XCTAssertEqual(desk.bubble?.text, note, what)
                desk.bubble = nil
                desk.tendBrain()
            }
            XCTAssertEqual(desk.bubble?.text.hasPrefix(checks ? "大脑：没有通过工具核对，这句话没有发给 Codex。" : cut), true, what + (desk.bubble?.text ?? "-"))
        } } }
    }

    /// Which app it is to be hangs on what only Codex is told, and Codex fails. The pick that was made without knowing is no help.
    func testAPickThatHangsOnStatesIsLeftToTheUserWhenCodexFails() async throws {
        talker.work = { $0.done(.failure(.failed("no"))) }
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.85, "Claude Code": 0.15], depends: 0.9)) }
        await scene.say("改一下登录页，谁空着就给谁")
        XCTAssertEqual([scene.card?.name, scene.card?.why], ["", "没有挑出应用，你来定。"])
        XCTAssertEqual(scene.card?.open, true)
        // What the user said of an app still counts.
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.85, "Claude Code": 0.15], wants: ["Claude Code": 0.9], depends: 0.9)) }
        await scene.say("让 Claude 把待处理清单里的第一条做完")
        XCTAssertEqual([scene.card?.name, scene.card?.why], ["Claude Code", "你点名的。"])
    }

    /// With a single app there is nothing to pick, but the app does not know the waiting list.
    func testWithOneAppWordsThatHangOnTheListStillGoToCodex() async throws {
        desk.setDirect(true)
        desk.clients = [try scene.client("Codex")]
        judge.reply = { _ in .success(Say.answers(.task, depends: 0.9)) }
        await scene.say("把待处理清单里的第一条接着做完")
        XCTAssertEqual(talker.turns.map(\.judged), [false], "and it names the app itself")
        XCTAssertTrue(scene.opened.isEmpty)
        judge.reply = { _ in .success(Say.answers(.task)) }
        await scene.say("改脚本")
        let went = await eventually { self.scene.card?.state == .handed }
        XCTAssertTrue(went)
        XCTAssertEqual(talker.turns.count, 1)
    }

    /// The list is open and shows the newest answer. What was picked for an earlier one comes up once the list closes.
    func testAPickTheOpenListDoesNotShowComesUpLater() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        talker.work = { turn in
            for task in ["甲", "乙"] { _ = turn.call("desk_dispatch", ["task": task]) }
            turn.done(.success(BrainAnswer(text: "两件。")))
        }
        desk.expanded = true
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
        judge.reply = { $0.input.contains("甲") ? .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) : nil }
        judge.release()
        _ = await eventually { self.desk.undecided.count == 1 }
        XCTAssertEqual(desk.shown?.proposals.map(\.state), [.waiting, .choosing])
        XCTAssertNil(desk.offer, "the list shows it")
        desk.ask("改样式")
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.1, "Claude Code": 0.9])) }
        judge.release()
        await scene.settle()
        XCTAssertEqual(desk.shown?.proposals.map(\.task), ["改样式"])
        XCTAssertEqual(desk.offer?.task, "乙")
        XCTAssertEqual(desk.offer?.name, "Claude Code")
    }

    /// Two clicks in a row: the second task finds the first one still on its way, and its pick goes on.
    func testATaskThatCouldNotStartOnItsWayGoesOnAsking() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        talker.work = { turn in
            for task in ["甲", "乙"] { _ = turn.call("desk_dispatch", ["task": task]) }
            turn.done(.success(BrainAnswer(text: "两件。")))
        }
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
        let ids = try XCTUnwrap(desk.talk.last?.proposals.map(\.id)), other = try scene.client("Claude Code")
        XCTAssertTrue(desk.accept(ids[0], as: other))
        XCTAssertFalse(desk.accept(ids[1], as: other))
        XCTAssertEqual(scene.card?.state, .choosing)
        XCTAssertEqual(desk.bubble?.text, "上一个任务还在交过去，稍等再点。")
        _ = await eventually { self.desk.talk.last?.proposals.first?.state == .handed }
        // Now it is not started for another reason, and without a pick to fall back on.
        desk.live = false
        XCTAssertFalse(desk.accept(ids[1], as: other))
        XCTAssertEqual(scene.card?.why, "刚才没有交成，请再选一个应用。")
        XCTAssertEqual(desk.offer, scene.card, "beside the ball it says the same")
        XCTAssertEqual([scene.card?.open, scene.card?.state == .waiting], [true, true])
        desk.live = true
        XCTAssertTrue(desk.accept(ids[1], as: other))
        let went = await eventually { self.scene.card?.state == .handed }
        XCTAssertTrue(went)
        XCTAssertEqual(scene.opened.map(\.app), ["Two", "Two"])
    }

    /// Something else was said before all the picks were made. The earlier ones still come up.
    func testAPickThatComesAfterTheNextWordsIsStillShown() async throws {
        judge.reply = { asked in
            asked.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5]))
                : asked.input.contains("谁空着") ? .success(Say.answers(.question, ["Codex": 0.5, "Claude Code": 0.5])) : nil
        }
        var open: TalkerStandIn.Turn?
        talker.work = { turn in
            if turn.said == "谁空着" { open = turn; return }
            _ = turn.call("desk_dispatch", ["task": "甲"])
            turn.done(.success(BrainAnswer(text: "一件。")))
        }
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
        desk.ask("谁空着")
        _ = await eventually { open != nil }
        XCTAssertNil(desk.offer)
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        judge.release()
        let shown = await eventually { self.desk.offer?.task == "甲" }
        XCTAssertTrue(shown)
        open?.done(.success(BrainAnswer(text: "都空着。")))
        await scene.settle()
        XCTAssertEqual(desk.offer?.name, "Codex")
    }

    /// The tools are checked while the decision model still has the words. They are not lost.
    func testWordsWaitForACheckThatWasAskedForMeanwhile() async throws {
        desk.preferences.removeObject(forKey: Desk.checkedKey)
        desk.survey()
        judge.reply = { _ in nil }
        talker.work = { turn in
            turn.said.isEmpty ? turn.done(.failure(.failed("no"))) : turn.done(.success(BrainAnswer(text: "好。")))
        }
        desk.ask("谁空着")
        _ = await eventually { self.judge.asked.count == 1 }
        var probe: TalkerStandIn.Turn?
        talker.work = { probe = $0 }
        desk.checkEngine()
        _ = await eventually { probe != nil }
        judge.reply = { _ in .success(Say.answers(.question, ["Codex": 0.5, "Claude Code": 0.5])) }
        judge.release()
        _ = await eventually { self.desk.thinking == nil }
        XCTAssertEqual(desk.brainRun?.said?.text, "谁空着")
        probe?.done(.failure(.failed("no")))
        await scene.settle()
        XCTAssertEqual(desk.talk.map(\.mine), [true, false])
        XCTAssertTrue(desk.talk.last?.text.contains("没有通过工具核对") == true)
    }

    /// With the switch off nothing goes out, not even a question that was just about to.
    func testNothingIsSentOnceTheSwitchIsOff() async {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 1])) }
        desk.ask("改脚本")
        desk.setJudges(false)
        await scene.settle()
        XCTAssertTrue(judge.asked.isEmpty)
        XCTAssertEqual(talker.turns.map(\.judged), [false])
        XCTAssertEqual(talker.turns.map(\.said), ["改脚本"])
        XCTAssertNil(desk.talk.last?.aside, "it is what the user wanted")
        XCTAssertNil(desk.key)
        // The same with the key at hand already.
        desk.setJudges(true)
        await scene.say("改样式")
        XCTAssertEqual(judge.asked.count, 1)
        desk.ask("改颜色")
        desk.setJudges(false)
        await scene.settle()
        XCTAssertEqual(judge.asked.count, 1)
        // And with the question out already: its answer is not waited for, and not heard.
        desk.setJudges(true)
        judge.reply = { _ in nil }
        desk.ask("改字体")
        _ = await eventually { self.judge.asked.count == 2 }
        desk.setJudges(false)
        XCTAssertTrue(judge.requests[1].stopped)
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 1])) }
        judge.release()
        await scene.settle()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(talker.turns.map(\.said), ["改脚本", "改颜色", "改字体"])
        XCTAssertNil(scene.card)
        XCTAssertNil(desk.key)
    }

    func testSwitchingThingsOffEndsWhatIsUnderWay() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        talker.work = { turn in
            _ = turn.call("desk_dispatch", ["task": "甲"])
            turn.done(.success(BrainAnswer(text: "一件。")))
        }
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
        desk.setJudges(false)
        XCTAssertEqual(scene.card?.state, .waiting)
        XCTAssertEqual(scene.card?.open, true)
        XCTAssertEqual(scene.card?.why, "决策模型刚被关掉，你来定。")
        XCTAssertNil(desk.key)
        XCTAssertTrue(judge.requests[1].stopped)

        desk.setJudges(true)
        judge.reply = { _ in nil }
        desk.ask("改脚本")
        _ = await eventually { self.judge.asked.count == 3 }
        desk.setBrain(false)
        XCTAssertNil(desk.thinking)
        XCTAssertNil(desk.weighing)
        XCTAssertTrue(desk.talk.isEmpty && judge.requests[2].stopped)
        XCTAssertEqual(desk.judgeSpend, JudgeSpend())
        XCTAssertNil(desk.key, "nothing needs it now")
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 1])) }
        judge.release()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(desk.talk.isEmpty)
    }

    // MARK: Taken for a task and none

    func testAQuestionThatWasTakenForATaskCanStillBeAnswered() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        talker.work = { $0.done(.success(BrainAnswer(text: "Codex 空着。"))) }
        await scene.say("谁有空")
        desk.answerInstead(try XCTUnwrap(scene.card?.id))
        await scene.settle()
        XCTAssertEqual(talker.turns.map(\.said), ["谁有空"])
        XCTAssertEqual(desk.talk.map(\.text), ["谁有空", "Codex 空着。"])
        XCTAssertNil(desk.offer)
        XCTAssertEqual(judge.asked.count, 1)
        // Later on, the words are said again at the end of the conversation.
        await scene.say("谁有空呢")
        let card = try XCTUnwrap(scene.card)
        judge.reply = { _ in .success(Say.answers(.other, ["Codex": 0.5, "Claude Code": 0.5])) }
        await scene.say("谢谢")
        desk.answerInstead(card.id)
        await scene.settle()
        XCTAssertEqual(desk.talk.suffix(2).map(\.text), ["谁有空呢", "Codex 空着。"])
        XCTAssertEqual(talker.turns.last?.said, "谁有空呢")
    }

    /// Codex is told that the user calls it no task, and gets nowhere if it makes one of it all the same.
    func testNoTaskIsMadeOfWordsTheUserCallsNone() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.65, "Claude Code": 0.35])) }
        desk.setDirect(true)
        await scene.say("登录页为什么会闪一下")
        var told: (text: String, failed: Bool)?
        talker.work = { turn in
            told = turn.call("desk_dispatch", ["task": "查出登录页闪一下的原因", "app": "codex"])
            turn.done(.success(BrainAnswer(text: "多半是样式晚了一步加载。")))
        }
        // The check of the tools comes first, and what the user said of the words is not lost over it.
        desk.preferences.removeObject(forKey: Desk.checkedKey)
        desk.survey()
        let answer = talker.work
        talker.work = { turn in
            guard turn.prompt == CodexBrain.probe else { return answer(turn) }
            _ = turn.call("desk_usage", nil)
            turn.done(.success(BrainAnswer(text: Self.passes)))
        }
        desk.answerInstead(try XCTUnwrap(scene.card?.id))
        await scene.settle()
        await pause()
        XCTAssertEqual(talker.turns.count, 2)
        XCTAssertEqual(talker.turns.last?.prompt.contains("用户说它不是"), true)
        XCTAssertEqual(told?.failed, true)
        XCTAssertEqual(told?.text, "用户说了这不是任务，请直接回答。")
        XCTAssertEqual(desk.talk.map(\.text), ["登录页为什么会闪一下", "多半是样式晚了一步加载。"])
        XCTAssertTrue(desk.waiting.isEmpty && scene.opened.isEmpty)
        // It holds for these words only.
        await scene.say("改脚本")
        XCTAssertEqual(scene.card?.task, "改脚本")
    }

    // MARK: The key

    func testTheKeyIsFetchedOnceAndOnlyWhenItIsNeeded() async {
        XCTAssertEqual(scene.shelf.reads, 0)
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        await scene.say("甲")
        await scene.say("乙")
        XCTAssertEqual(scene.shelf.reads, 1)
        XCTAssertEqual(judge.asked.map(\.key), [Scene.secret, Scene.secret])
    }

    func testARefusedOrMissingKeyIsSaidAndCodexTakesOver() async {
        scene.shelf.refuse("没有得到允许")
        await scene.say("甲")
        XCTAssertTrue(judge.asked.isEmpty)
        XCTAssertEqual(desk.talk.last?.aside, "决策模型这次没用上：没有从钥匙串里读到密钥：没有得到允许。")
        XCTAssertEqual(talker.turns.count, 1)
        XCTAssertTrue(desk.keyed)
        scene.shelf.refuse(nil)
        _ = scene.shelf.forget()
        await scene.say("乙")
        XCTAssertFalse(desk.keyed, "it is gone, so it is asked for again in the settings")
        XCTAssertFalse(desk.decides)
        await scene.say("丙")
        XCTAssertNil(desk.talk.last?.aside)
        XCTAssertEqual(scene.shelf.reads, 2)
    }

    func testAKeyIsPutAwayTriedAndTakenOut() async throws {
        let fresh = try Scene(key: nil)
        defer { fresh.close() }
        XCTAssertFalse(fresh.desk.decides)
        var kept: Bool?
        fresh.desk.keepKey("too short") { kept = $0 }
        XCTAssertEqual(kept, false)
        XCTAssertNil(fresh.shelf.key)
        fresh.desk.keepKey(" \(Scene.secret)\n") { kept = $0 }
        _ = await eventually { kept == true }
        XCTAssertEqual(fresh.shelf.key, Scene.secret)
        XCTAssertTrue(fresh.desk.decides)
        XCTAssertNil(fresh.desk.trial)

        fresh.judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.7, "Claude Code": 0.3])) }
        fresh.desk.tryKey()
        XCTAssertEqual(fresh.desk.trial, .running)
        _ = await eventually { fresh.desk.trial != .running }
        XCTAssertEqual(fresh.desk.trial, .passed("能用，这次用了 100 个 token。用“把登录页的报错提示改得清楚一点”试了一次：会选 Codex。把握 70%，其次 Claude Code 30%。Codex 还没打开。"))
        XCTAssertEqual(fresh.judge.asked.map(\.input), ["【用户这次说的话】\n把登录页的报错提示改得清楚一点"])
        XCTAssertEqual(fresh.shelf.reads, 0, "it was only just typed")
        XCTAssertTrue(fresh.desk.talk.isEmpty)
        fresh.judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.5, "Claude Code": 0.5])) }
        fresh.desk.tryKey()
        _ = await eventually { fresh.desk.trial != .running }
        XCTAssertEqual(fresh.desk.trial, .passed("能用，这次用了 100 个 token。用“把登录页的报错提示改得清楚一点”试了一次：Codex 和 Claude Code 都合适，会让你来定。"))
        fresh.judge.reply = { _ in .failure(.key("no")) }
        fresh.desk.tryKey()
        _ = await eventually { fresh.desk.trial != .running }
        XCTAssertEqual(fresh.desk.trial, .failed("Google 不认这个密钥，刚建的可能要等一分钟才生效（Google 说：no）。"))
        let listed = fresh.desk.clients
        fresh.desk.clients = []
        fresh.desk.tryKey()
        XCTAssertEqual(fresh.desk.trial, .failed("列表里还没有应用，没有什么可问的。"))
        await fresh.say("改脚本")
        XCTAssertEqual(fresh.judge.asked.count, 3, "and nothing a user says goes out for nothing")
        fresh.desk.clients = listed

        fresh.desk.forgetKey()
        _ = await eventually { !fresh.desk.keyed }
        XCTAssertNil(fresh.shelf.key)
        XCTAssertNil(fresh.desk.key)
        XCTAssertFalse(fresh.desk.decides)
        // The preferences never held it.
        for name in [Desk.keyedKey, Desk.judgesKey, Desk.dutiesKey, Desk.habitsKey, "managedApps", Desk.checkedKey] {
            XCTAssertFalse("\(fresh.preferences.object(forKey: name) ?? "")".contains(Scene.secret))
        }
    }

    func testAKeyThatIsReplacedWhileItIsBeingReadIsNotUsed() async {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        desk.ask("改脚本")
        desk.forgetKey()
        await scene.settle()
        _ = await eventually { !self.desk.keyed }
        XCTAssertNil(desk.key)
        XCTAssertTrue(judge.asked.isEmpty)
        XCTAssertEqual(talker.turns.count, 1)
        XCTAssertNil(desk.talk.last?.aside)
    }

    /// macOS is still asking whether the key may be read when the user deletes it. What comes out after that is kept nowhere.
    func testAKeyThatComesOutAfterItWasDeletedIsNotKept() async {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        scene.shelf.shut(reading: true)
        desk.ask("改脚本")
        _ = await eventually { self.scene.shelf.reads == 1 }
        desk.forgetKey()
        _ = await eventually { !self.desk.keyed }
        scene.shelf.open(reading: true)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertNil(desk.key)
        XCTAssertTrue(judge.asked.isEmpty)
        XCTAssertEqual(talker.turns.map(\.said), ["改脚本"])
    }

    /// What came of the last try goes with the switch. Otherwise the window would show it without any key to speak of.
    func testSwitchingTheBrainOffForgetsTheLastTry() async throws {
        let fresh = try Scene(key: nil)
        defer { fresh.close() }
        fresh.desk.keepKey("too short")
        guard case .failed = fresh.desk.trial else { return XCTFail("it was no key") }
        fresh.desk.setBrain(false)
        XCTAssertNil(fresh.desk.trial)
        XCTAssertFalse(fresh.desk.keyed)
    }

    /// macOS asks the user each time the key is read, so while it is asking, every question waits for the same answer.
    func testTheKeyIsReadOnceForAllWhoWaitForIt() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        scene.shelf.shut(reading: true)
        desk.ask("甲")
        _ = await eventually { self.scene.shelf.reads == 1 }
        desk.stopThinking()
        desk.ask("乙")
        desk.tryKey()
        await pause()
        XCTAssertEqual(scene.shelf.reads, 1)
        scene.shelf.open(reading: true)
        await scene.settle()
        _ = await eventually { self.desk.trial != .running }
        XCTAssertEqual(scene.shelf.reads, 1)
        XCTAssertEqual(judge.asked.count, 2, "nothing is asked for the words that were stopped")
        XCTAssertEqual(scene.card?.task, "乙")
        guard case .passed = desk.trial else { return XCTFail("the try got the key as well") }
    }

    /// The switch goes off and on again while macOS is still asking. Those who came before and after are all answered.
    func testALookThatIsOutOfDateDoesNotServeTheNextQuestion() async throws {
        judge.reply = { _ in .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        scene.shelf.shut(reading: true)
        desk.ask("甲")
        _ = await eventually { self.scene.shelf.reads == 1 }
        desk.setJudges(false)
        await scene.settle()
        XCTAssertEqual(talker.turns.map(\.said), ["甲"])
        desk.setJudges(true)
        desk.ask("乙")
        _ = await eventually { self.scene.shelf.reads == 2 }
        scene.shelf.open(reading: true)
        await scene.settle()
        XCTAssertEqual(scene.card?.task, "乙")
        XCTAssertEqual(judge.asked.count, 1)
        XCTAssertEqual(desk.key, Scene.secret)
        await scene.say("丙")
        XCTAssertEqual(scene.shelf.reads, 2)
    }

    /// Things are switched off while macOS puts the key away. It is there, and nothing needs it in memory.
    func testAKeyThatNothingNeedsIsOnlyPutAway() async throws {
        let fresh = try Scene(key: nil), desk = fresh.desk
        defer { fresh.close() }
        for off in [{ desk.setJudges(false) }, { desk.setBrain(false) }] {
            desk.setBrain(true)
            desk.setJudges(true)
            fresh.shelf.shut()
            desk.keepKey(Scene.secret)
            off()
            fresh.shelf.open()
            _ = await eventually { !desk.rekeying }
            XCTAssertTrue(desk.keyed)
            XCTAssertNil(desk.key)
            desk.forgetKey()
            _ = await eventually { !desk.keyed }
            XCTAssertNil(fresh.shelf.key)
        }
    }

    /// macOS may take its time, or ask. From the click on the key is not used, and nothing brings it back into memory.
    func testAKeyThatIsBeingTakenOutIsNotUsedAnyMore() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5])) : nil }
        talker.work = { turn in
            _ = turn.call("desk_dispatch", turn.judged ? ["task": "甲"] : ["task": "乙", "app": "codex"])
            turn.done(.success(BrainAnswer(text: "一件。")))
        }
        desk.ask("几件事")
        _ = await eventually { self.desk.brainRun == nil && self.judge.asked.count == 2 }
        scene.shelf.shut()
        desk.forgetKey()
        XCTAssertFalse(desk.decides)
        XCTAssertNil(desk.key)
        XCTAssertEqual([scene.card?.open, judge.requests[1].stopped], [true, true])
        XCTAssertEqual(scene.card?.why, "刚点了删除密钥，你来定。")
        await scene.say("改样式")
        XCTAssertEqual(judge.asked.count, 2)
        XCTAssertEqual(scene.shelf.reads, 1)
        XCTAssertEqual(scene.card?.name, "Codex")
        XCTAssertTrue(desk.keyed, "it is still there")
        scene.shelf.open()
        _ = await eventually { !self.desk.keyed }
        XCTAssertNil(scene.shelf.key)
        XCTAssertNil(desk.key)
        XCTAssertFalse(desk.rekeying)
    }

    /// A task that waits for its pick is asked about once the new key is there.
    func testPicksGoOnWithAKeyThatTakesThePlaceOfAnother() async throws {
        judge.reply = { $0.input.contains("几件") ? .success(Say.answers(.several, ["Codex": 0.5, "Claude Code": 0.5]))
            : .success(Say.answers(.task, ["Codex": 0.9, "Claude Code": 0.1])) }
        talker.work = { turn in
            self.scene.shelf.shut()
            self.desk.keepKey(Scene.secret + "-new")
            XCTAssertTrue(turn.call("desk_dispatch", ["task": "甲"]).failed, "for now it has to pick")
            self.scene.shelf.open()
            _ = turn.call("desk_dispatch", ["task": "甲", "app": "codex"])
            turn.done(.success(BrainAnswer(text: "一件。")))
        }
        await scene.say("几件事")
        _ = await eventually { !self.desk.rekeying }
        XCTAssertEqual(scene.card?.name, "Codex")
        await scene.say("改样式")
        XCTAssertEqual(judge.asked.map(\.key), [Scene.secret, Scene.secret + "-new"])
    }

    func testWhatTheUserWroteAboutAnAppIsKept() throws {
        let codex = try scene.client("Codex")
        desk.setDuty(String(repeating: "长", count: 500), for: codex)
        XCTAssertEqual(desk.duty(of: codex).count, Decision.dutyLimit)
        desk.setDuty("脚本", for: codex)
        XCTAssertEqual(scene.preferences.object(forKey: Desk.dutiesKey) as? [String: String], [codex.id: "脚本"])
        XCTAssertEqual(Desk(preferences: scene.preferences, home: scene.folder).duties, [codex.id: "脚本"])
        desk.setDuty("", for: codex)
        XCTAssertTrue(desk.duties.isEmpty)
        // It goes with the app, for it could be neither seen nor changed any more.
        desk.setDuty("脚本", for: codex)
        desk.remove(codex)
        XCTAssertTrue(desk.duties.isEmpty)
        XCTAssertEqual(scene.preferences.object(forKey: Desk.dutiesKey) as? [String: String], [:])
    }

    // MARK: Pasting

    func testTextFieldsKnowTheUsualKeys() {
        let menu = Application.editMenu()
        func entry(_ key: String) -> Selector? { menu.items.first { $0.keyEquivalent == key }?.action }
        XCTAssertEqual(entry("v"), #selector(NSText.paste(_:)))
        XCTAssertEqual(entry("c"), #selector(NSText.copy(_:)))
        XCTAssertEqual(entry("x"), #selector(NSText.cut(_:)))
        XCTAssertEqual(entry("a"), #selector(NSText.selectAll(_:)))
        XCTAssertTrue(menu.items.allSatisfy { $0.target == nil })
    }
}
