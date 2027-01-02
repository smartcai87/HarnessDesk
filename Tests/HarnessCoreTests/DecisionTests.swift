import Foundation
import XCTest
@testable import HarnessCore

final class DecisionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_780_000_000)
    private let codex = Decision.Candidate(id: "c", name: "Codex", source: .codex)
    private let claude = Decision.Candidate(id: "l", name: "Claude Code", source: .claude)

    private func object(_ data: Data) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func questions(_ ballot: Decision.Ballot?) throws -> [String: [String: Any]] {
        try XCTUnwrap(try object(XCTUnwrap(ballot).body)["questions"] as? [String: [String: Any]])
    }

    private func answers(_ question: [String: Any]?) -> [String: String] { question?["criteria"] as? [String: String] ?? [:] }

    // MARK: What is sent

    func testARequestIsWrittenTheWayTheServiceReadsIt() throws {
        var first = codex, second = claude
        first.duty = "脚本、重构"
        second.load = .busy
        let ballot = Decision.ballot("把发版脚本改成可以重跑", spoken: true, follows: true, candidates: [first, second],
                                     habits: " 拿不准就交给 Codex \n", past: [.init(task: "给登录页\n补测试", app: "Claude Code")])
        let body = try object(XCTUnwrap(ballot).body)
        XCTAssertEqual(Set(body.keys), ["model", "input", "questions"])
        XCTAssertEqual(body["model"] as? String, "gemini-decision-2")
        // What every question sees is the sentence and no more. What only one needs stands in that one.
        XCTAssertEqual(body["input"] as? String, "【用户这次说的话】\n把发版脚本改成可以重跑")
        let asked = try questions(ballot)
        XCTAssertEqual(Set(asked.keys), ["kind", "follows", "depends", "app"])
        XCTAssertEqual(asked.mapValues { $0["type"] as? String }, ["kind": "choice", "follows": "noul", "depends": "noul", "app": "choice"])
        XCTAssertEqual(asked["app"]?["instructions"] as? String, """
        “用户这次说的话”里的事，交给哪个应用做最合适？先看事情符合谁的分工。

        用户还有这些要求，要照做：
        拿不准就交给 Codex

        用户前几次是这样选的，可以参考：
        - 给登录页 补测试 → Claude Code
        """)
        for name in ["kind", "follows", "depends"] {
            let text = try XCTUnwrap(asked[name]?["instructions"] as? String)
            XCTAssertFalse(text.contains("拿不准") || text.contains("补测试") || text.contains("重构"), name)
        }
        XCTAssertEqual(Set(answers(asked["kind"]).keys), Set(Decision.Kind.allCases.map(\.rawValue)))
        for name in ["follows", "depends"] { XCTAssertEqual(Set(answers(asked[name]).keys), ["true_description", "false_description"]) }
        XCTAssertEqual(answers(asked["app"]), ["Codex": "OpenAI 的编程 Agent。用户给它的分工：脚本、重构",
                                               "Claude Code": "Anthropic 的编程 Agent。用户没有写它的分工。"])
        for question in asked.values { XCTAssertFalse((question["instructions"] as? String ?? "").isEmpty) }
        for name in asked.keys { XCTAssertNotNil(name.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression)) }
    }

    /// Figures and identifiers are for this Mac only, and the request does not even hint at them.
    func testNothingAboutWhatTheAppsAreDoingIsSent() throws {
        var report = Report()
        report.available = true
        report.active = 3
        let quota = Quota(windows: [.init(minutes: 10080, used: 97, resets: now.addingTimeInterval(86400))], asOf: now)
        let app = Decision.Candidate(id: "com.example.secret-id", name: "Codex", source: .codex, open: true, report: report, quota: quota, given: .handed, now: now)
        XCTAssertEqual(app.facts, "Codex 刚接了一件，周额度已用 97%。")
        XCTAssertEqual(app.load, .spent)
        for spoken in [true, false] {
            let sent = try XCTUnwrap(Decision.ballot("让 Codex 改一下", spoken: spoken, candidates: [app, claude])).body
            for word in ["com.example", "97", "刚接了一件", "周额度"] { XCTAssertFalse(String(decoding: sent, as: UTF8.self).contains(word), word) }
            XCTAssertEqual(sent, Decision.ballot("让 Codex 改一下", spoken: spoken, candidates: [codex, claude])?.body, "the same as for an app at rest")
        }
    }

    func testOnlyWhatIsOpenIsAsked() throws {
        func asked(_ text: String, spoken: Bool = true, _ apps: [Decision.Candidate]) throws -> [String: [String: Any]] {
            try questions(Decision.ballot(text, spoken: spoken, candidates: apps))
        }
        // A task that was made out of what the user said is known to be one, and what was said of an app is settled.
        XCTAssertEqual(Set(try asked("让 Codex 改脚本", spoken: false, [codex, claude]).keys), ["app"])
        XCTAssertNil(Decision.ballot("改脚本", spoken: false, candidates: [codex]))
        // With one app there is nothing to choose, but it may still be a question, hang on the waiting list, or not be for that one.
        XCTAssertEqual(Set(try asked("改脚本", [codex]).keys), ["kind", "depends"])
        XCTAssertEqual(Set(try asked("别给 Codex，改脚本", [codex]).keys), ["kind", "depends", "named_1"])
        // With none nothing could come of an answer.
        XCTAssertNil(Decision.ballot("改脚本", spoken: true, candidates: []))
        // Each app that is spoken of has a question of its own.
        let named = try asked("给 codex 的适配器补测试", [claude, codex])
        XCTAssertEqual(Set(named.keys), ["kind", "depends", "named_1", "app"])
        XCTAssertEqual(Set(answers(named["named_1"]).keys), Set(Decision.Wish.allCases.map(\.rawValue)))
        XCTAssertEqual((named["named_1"]?["instructions"] as? String)?.contains("可能指的是 Codex（也叫 ChatGPT，OpenAI 出的）"), true)
        XCTAssertEqual(Set(try asked("Codex 和 Claude 各做一半", [codex, claude]).keys), ["kind", "depends", "named_1", "named_2", "app"])
        // An app the user has ruled out is no choice, and one that is out of its limits is: that is compared here.
        var barred = codex
        barred.barred = true
        let other = Decision.Candidate(id: "a", name: "Antigravity", source: .antigravity)
        XCTAssertEqual(Set(answers(try asked("改脚本", spoken: false, [barred, claude, other])["app"]).keys), ["Claude Code", "Antigravity"])
        XCTAssertNil(Decision.ballot("改脚本", spoken: false, candidates: [barred, claude]))
        var spent = codex
        spent.load = .spent
        XCTAssertEqual(Set(answers(try asked("改脚本", [spent, claude])["app"]).keys), ["Codex", "Claude Code"])
        // Preferences and earlier choices only serve the question about the app.
        let alone = String(decoding: try XCTUnwrap(Decision.ballot("改脚本", spoken: true, candidates: [codex], habits: "偏好", past: [.init(task: "旧的", app: "Codex")])).body, as: UTF8.self)
        XCTAssertFalse(alone.contains("偏好") || alone.contains("旧的"))
    }

    /// No question sees another one, so each says whose apps and whose list are meant.
    func testEachQuestionSaysWhoIsSpokenTo() throws {
        for apps in [[codex, claude], [codex]] {
            let asked = try questions(Decision.ballot("把待处理清单里的第一条做完", spoken: true, candidates: apps))
            for name in ["kind", "depends"] {
                let text = try XCTUnwrap(asked[name]?["instructions"] as? String)
                XCTAssertTrue(text.hasPrefix("“用户这次说的话”是用户对一个派活助手说的。"), name)
                XCTAssertTrue(text.contains(apps.count == 2 ? "几个应用，多数是编程 Agent：Codex、Claude Code。" : "一个应用：Codex。"), name)
            }
            XCTAssertEqual((asked["depends"]?["instructions"] as? String)?.contains("它还有一份待处理清单"), true)
            XCTAssertEqual(answers(asked["depends"])["false_description"]?.contains("用户自己项目里的"), true)
        }
    }

    func testAnAppIsOnlySpokenOfByAWordOfItsOwn() {
        let seek = Decision.Candidate(id: "d", name: "DeepSeek Harness", source: .deepSeek)
        let all = [codex, claude, seek, Decision.Candidate(id: "a", name: "Antigravity", source: .antigravity)]
        func found(_ text: String) -> [String] { Decision.mentioned(in: text, all).map(\.id) }
        XCTAssertEqual(found("让codex来写"), ["c"])
        XCTAssertEqual(found("CLAUDE.md 里加一条"), ["l"])
        XCTAssertEqual(found("交给 deepseek，别给克劳德"), ["l", "d"])
        XCTAssertEqual(found("用反重力看看"), ["a"])
        // By any name it goes by, however that is written, and by its maker's.
        for text in ["让 ChatGPT 来", "给 chat-gpt 吧", "OpenAI 那个"] { XCTAssertEqual(found(text), ["c"], text) }
        for text in ["ClaudeCode 来做", "claude-code 来做", "claude_code来做", "Anthropic 家的"] { XCTAssertEqual(found(text), ["l"], text) }
        for text in ["谷歌的那个来做", "交给 Google 的"] { XCTAssertEqual(found(text), ["a"], text) }
        for text in ["让 DSH 看看", "深度求索那个"] { XCTAssertEqual(found(text), ["d"], text) }
        XCTAssertEqual(found("codexample 和 myclaude 不算，claude2 也不算"), [])
        XCTAssertEqual(found("codexample，然后是 codex-cli"), ["c"])
        XCTAssertEqual(found("claude -- code"), ["l"], "by its first word")
        XCTAssertFalse(Decision.occurs("Claude Code", in: "claude -- code") || Decision.occurs("Claude Code", in: "claude co de2"))
        XCTAssertEqual(found("改一下登录页"), [])
    }

    func testAnyAppNameMakesAValidAnswer() {
        let names = ["Codex", "Codex", "  两行\n名字\u{3000}带空格 ", "", String(repeating: "长", count: 300)]
        let made = Decision.options(names.enumerated().map { .init(id: "\($0)", name: $1) }).map(\.name)
        XCTAssertEqual(Array(made.prefix(4)), ["Codex", "Codex 2", "两行 名字 带空格", "应用 4"])
        XCTAssertEqual(Set(made).count, names.count)
        for name in made {
            XCTAssertTrue((1...128).contains(name.count) && name.utf8.count <= 512)
            XCTAssertEqual(name, name.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func testLongThingsAreCut() throws {
        let past = (1...20).map { Decision.Past(task: "第\($0)件" + String(repeating: "长", count: 200), app: "Codex") }
        var wordy = codex
        wordy = .init(id: "c", name: "Codex", duty: String(repeating: "活", count: 900))
        let ballot = try XCTUnwrap(Decision.ballot("做事", spoken: true, candidates: [wordy, claude],
                                                   habits: String(repeating: "偏", count: 5000), past: past))
        let question = try XCTUnwrap(try questions(ballot)["app"]?["instructions"] as? String)
        XCTAssertFalse(question.contains("第12件"))
        XCTAssertTrue(question.contains("第13件") && question.contains("第20件"))
        XCTAssertEqual(question.filter { $0 == "偏" }.count, Brain.habitsLimit)
        XCTAssertTrue(question.split(separator: "\n").filter { $0.hasPrefix("- ") }.allSatisfy { $0.count <= Decision.pastLimit + 12 })
        XCTAssertEqual(answers(try questions(ballot)["app"])["Codex"]?.filter { $0 == "活" }.count, Decision.dutyLimit)
        // Of a very long text both ends go, and the gap is marked.
        let long = String(repeating: "头", count: 3900) + String(repeating: "中", count: 900) + String(repeating: "尾", count: 900)
        let input = try XCTUnwrap(object(XCTUnwrap(Decision.ballot(long, spoken: true, candidates: [codex, claude])).body)["input"] as? String)
        XCTAssertEqual(input.filter { $0 == "头" }.count, 3000)
        XCTAssertEqual(input.filter { $0 == "尾" }.count, 900)
        XCTAssertTrue(input.contains("中间有 1700 个字没有放进来"))
    }

    /// The service counts code points and bytes, and one character on the screen can be many of them.
    func testNamesFitWhateverTheyAreMadeOf() {
        let family = "👨\u{200D}👩\u{200D}👧\u{200D}👦", stacked = "e" + String(repeating: "\u{301}", count: 900)
        for name in [String(repeating: family, count: 60), String(repeating: "한", count: 60).decomposedStringWithCanonicalMapping,
                     String(repeating: "长", count: 300), stacked, "a" + stacked] {
            let options = Decision.options([.init(id: "a", name: name), .init(id: "b", name: name)]).map(\.name)
            XCTAssertEqual(Set(options).count, 2)
            XCTAssertTrue(options.allSatisfy { !$0.isEmpty && $0.utf16.count <= 128 && $0.utf8.count <= 512 })
        }
        XCTAssertEqual(Decision.options([.init(id: "a", name: stacked)]).map(\.name), ["应用 1"])
    }

    // MARK: What comes back

    private func reply(_ answers: [String: Any], tokens: Int? = 321) -> Data {
        var whole: [String: Any] = ["answers": answers]
        if let tokens { whole["usage"] = ["total_input_tokens": tokens, "total_output_tokens": 0, "total_tokens": tokens] }
        return try! JSONSerialization.data(withJSONObject: whole)
    }

    private func choice(_ chances: [String: Any]) -> [String: Any] { ["type": "choice", "choice": "x", "confidence": 0.5, "probabilities": chances] }

    func testAnAnswerIsRead() throws {
        let ballot = try XCTUnwrap(Decision.ballot("让 Codex 改脚本，别给 Claude", spoken: true, follows: true, candidates: [codex, claude]))
        let data = reply(["kind": choice(["一件要做的事": 0.9, "几件分开的事": 0.05, "问一个问题": 0.03, "闲聊或没说清": 0.02]),
                          "follows": ["type": "noul", "noul": 0.1, "confidence": 0.9],
                          "depends": ["type": "noul", "noul": 0.2, "confidence": 0.8],
                          "named_1": choice(["由它来做": 0.8, "不由它做": 0.05, "只是提到": 0.15]),
                          "named_2": choice(["由它来做": 0.01, "不由它做": 0.95, "只是提到": 0.04]),
                          "app": choice(["Claude Code": 0.25, "Codex": 0.75])])
        let verdict = try Decision.read(data, status: 200, for: ballot).get()
        XCTAssertEqual(verdict.kinds[.task] ?? 0, 0.9, accuracy: 1e-9)
        XCTAssertEqual([verdict.follows, verdict.depends], [0.1, 0.2])
        XCTAssertEqual(verdict.wishes["c"]?[.wanted] ?? 0, 0.8, accuracy: 1e-9)
        XCTAssertEqual(verdict.wishes["l"]?[.barred] ?? 0, 0.95, accuracy: 1e-9)
        XCTAssertEqual(verdict.ranking.map(\.app), ["c", "l"])
        XCTAssertEqual(verdict.tokens, 321)
        XCTAssertTrue(verdict.isTask && verdict.hasWork && verdict.isPlainTask)
    }

    /// Only answers that were offered count, whatever else the service puts beside them.
    func testStrangeAnswersDoNotCount() throws {
        let ballot = try XCTUnwrap(Decision.ballot("改脚本", spoken: false, candidates: [codex, claude]))
        func ranking(_ chances: [String: Any]) -> [Decision.Share]? {
            try? Decision.read(reply(["app": choice(chances)]), status: 200, for: ballot).get().ranking
        }
        // Rounded figures need not add up to one.
        XCTAssertEqual(ranking(["Codex": 0.48, "Claude Code": 0.48, "别的": 0.04]), [.init(app: "c", chance: 0.5), .init(app: "l", chance: 0.5)])
        XCTAssertEqual(ranking(["Codex": 0.99])?.map(\.app), ["c", "l"])
        XCTAssertEqual(ranking(["Codex": -3, "Claude Code": 7])?.first, .init(app: "l", chance: 1))
        // A sliver of the odds must not be taken for all of them.
        for bad: [String: Any] in [[:], ["Codex": "很高"], ["别的": 1], ["Codex": 0, "Claude Code": 0], ["Codex": 0.02, "别的": 0.98],
                                   ["Codex": 0.4], ["Codex": 0.2, "Claude Code": 0.2, "别的": 0.6]] { XCTAssertNil(ranking(bad), "\(bad)") }
        func result(_ data: Data) -> Decision.Trouble? {
            if case .failure(let trouble) = Decision.read(data, status: 200, for: ballot) { return trouble }
            return nil
        }
        XCTAssertEqual(result(Data("<html>".utf8)), .garbled)
        XCTAssertEqual(result(Data("[]".utf8)), .garbled)
        XCTAssertEqual(result(reply([:])), .garbled)
        XCTAssertEqual(result(reply(["app": ["probabilities": [0.4, 0.6]]])), .garbled)
        XCTAssertEqual(result(Data(#"{"prompt_feedback":{"block_reason":"safety"}}"#.utf8)), .blocked)
        // An empty field says that nothing was blocked.
        let fine = Data(#"{"prompt_feedback":{"block_reason":null},"answers":{"app":{"probabilities":{"Codex":1}}}}"#.utf8)
        XCTAssertNil(result(fine))
        XCTAssertEqual(try Decision.read(reply(["app": choice(["Codex": 1])], tokens: nil), status: 200, for: ballot).get().tokens, 0)
        // Every question that was asked needs its answer.
        let spoken = try XCTUnwrap(Decision.ballot("让 Codex 改", spoken: true, follows: true, candidates: [codex, claude]))
        let whole: [String: Any] = ["kind": choice(["一件要做的事": 1]), "follows": ["noul": 0], "depends": ["noul": 0],
                                    "named_1": choice(["由它来做": 1]), "app": choice(["Codex": 1])]
        XCTAssertEqual(Set(whole.keys), Set(try questions(spoken).keys))
        XCTAssertNoThrow(try Decision.read(reply(whole), status: 200, for: spoken).get())
        for name in whole.keys {
            XCTAssertThrowsError(try Decision.read(reply(whole.filter { $0.key != name }), status: 200, for: spoken).get(), name)
        }
    }

    /// The figure is added up over many requests, so an absurd one must do no harm.
    func testAnAbsurdCountIsCut() throws {
        let ballot = try XCTUnwrap(Decision.ballot("改脚本", spoken: false, candidates: [codex, claude]))
        for (count, kept) in [("1e300", 10_000_000), ("9223372036854775807", 10_000_000), ("-5", 0), ("99999999999999999999999", 10_000_000), ("12", 12), ("true", 1), ("\"7\"", 0)] {
            let data = Data(#"{"answers":{"app":{"probabilities":{"Codex":1}}},"usage":{"total_input_tokens":\#(count)}}"#.utf8)
            XCTAssertEqual(try Decision.read(data, status: 200, for: ballot).get().tokens, kept, count)
        }
    }

    func testARefusalIsSaidInWords() {
        func trouble(_ status: Int, _ body: String) -> Decision.Trouble { Decision.trouble(status, Data(body.utf8)) }
        func body(_ code: String, _ message: String) -> String { #"{"error":{"code":"\#(code)","message":"\#(message)"}}"# }
        XCTAssertEqual(trouble(401, body("authentication", "The key is not valid.")), .key("The key is not valid."))
        XCTAssertEqual(trouble(403, ""), .project(nil))
        XCTAssertEqual(trouble(403, body("permission_denied", "The API is not enabled in this project.")), .project("The API is not enabled in this project."))
        XCTAssertEqual(trouble(400, #"{"error":{"code":400,"message":"API key not valid.","status":"INVALID_ARGUMENT"}}"#), .key("API key not valid."))
        XCTAssertEqual(trouble(400, #"{"error":{"code":400,"message":"User location is not supported for the API use.","status":"FAILED_PRECONDITION"}}"#), .region)
        // The region is served there, only not for nothing.
        XCTAssertEqual(trouble(400, #"{"error":{"code":400,"message":"Gemini API free tier is not available in your country. Please enable billing on your project in Google AI Studio.","status":"FAILED_PRECONDITION"}}"#), .unpaid)
        XCTAssertEqual(trouble(400, body("failed_precondition", "The Gemini API is not available in your country.")), .region)
        XCTAssertTrue(Decision.Trouble.unpaid.text.contains("开通付费") && !Decision.Trouble.unpaid.text.contains("不能用"))
        XCTAssertTrue(Decision.Trouble.key(nil).text.contains("等一分钟"))
        XCTAssertEqual(trouble(400, body("safety", "Request blocked")), .blocked)
        XCTAssertEqual(trouble(400, body("invalid_request", "bad")), .refused("bad"))
        XCTAssertEqual(trouble(402, body("payment_required", "x")), .credit)
        XCTAssertEqual(trouble(404, body("model_not_found", "x")), .gone("x"))
        XCTAssertEqual(trouble(429, body("quota_exceeded", "daily")), .limit("daily"))
        XCTAssertEqual(trouble(503, "<html>"), .down)
        XCTAssertEqual(trouble(302, ""), .refused(nil))
        XCTAssertTrue(Decision.Trouble.limit("daily").text.hasSuffix("（Google 说：daily）"))
        // Some of Google's complaints quote the key.
        let secret = "made-up-key-0123456789"
        let quoted = Data(body("permission_denied", "Consumer 'api_key:\(secret)' has been suspended.").utf8)
        XCTAssertEqual(Decision.trouble(403, quoted, secret: secret), .project("Consumer 'api_key:…' has been suspended."))
        // Long complaints say at the end what to do about them.
        guard case .refused(let words?) = trouble(400, body("invalid_request", String(repeating: "a", count: 900))) else { return XCTFail("no words") }
        XCTAssertEqual(words.count, 301)
    }

    // MARK: Which app it is

    private let third = Decision.Candidate(id: "a", name: "Antigravity", source: .antigravity)

    /// `wants` and `bars` are what the user said of the apps, `task` and the rest what the words are.
    private func verdict(_ chances: [(String, Double)], wants: [String: Double] = [:], bars: [String: Double] = [:],
                         task: Double? = nil, follows: Double = 0, depends: Double = 0) -> Decision.Verdict {
        var made = Decision.Verdict()
        // In the order `read` puts them in.
        made.ranking = chances.map { .init(app: $0.0, chance: $0.1) }.sorted { ($1.chance, $0.app) < ($0.chance, $1.app) }
        for (app, chance) in wants { made.wishes[app, default: [:]][.wanted] = chance }
        for (app, chance) in bars { made.wishes[app, default: [:]][.barred] = chance }
        if let task { made.kinds = [.task: task, .question: 1 - task] }
        (made.follows, made.depends) = (follows, depends)
        return made
    }

    private func with(_ app: Decision.Candidate, _ load: Decision.Load, _ doing: String?, _ limit: String? = nil) -> Decision.Candidate {
        var made = app
        (made.load, made.doing, made.limit) = (load, doing, limit)
        return made
    }

    func testTheMostFittingAppIsTaken() {
        let free = with(codex, .free, "空着", "周额度已用 30%"), rest = with(claude, .free, "空着")
        let clear = Decision.settle(verdict([("c", 0.82), ("l", 0.14)]), candidates: [free, rest])
        XCTAssertEqual(clear, .init(app: "c", rival: "l", sure: true, why: "把握 85%，其次 Claude Code 15%。Codex 空着，周额度已用 30%。"))
        // Ahead, but not by enough to go over without a click.
        let weak = Decision.settle(verdict([("l", 0.6), ("c", 0.4)]), candidates: [free, rest])
        XCTAssertEqual(weak, .init(app: "l", rival: "c", sure: false, why: "把握 60%，其次 Codex 40%。Claude Code 空着。"))
        XCTAssertNil(Decision.settle(verdict([]), candidates: []))
        // Without a verdict there is no pick among several.
        XCTAssertNil(Decision.settle(nil, candidates: [free, rest]))
        XCTAssertEqual(Decision.settle(nil, candidates: [free]), .init(app: "c", sure: true, why: "列表里只有它。Codex 空着，周额度已用 30%。"))
        // One that joined the list since is not weighed, and one that left is not taken.
        XCTAssertEqual(Decision.settle(verdict([("c", 0.8), ("l", 0.2)]), candidates: [free, rest, third])?.app, "c")
        XCTAssertEqual(Decision.settle(verdict([("a", 0.8), ("l", 0.15), ("c", 0.05)]), candidates: [free, rest])?.app, "l")
    }

    /// Whatever else is clear, without a click only goes what is quite certainly a task that stands by itself.
    func testDoubtAboutTheWordsWaitsForAClick() {
        func sure(_ verdict: Decision.Verdict, _ apps: [Decision.Candidate]? = nil) -> Bool? {
            Decision.settle(verdict, candidates: apps ?? [codex, claude])?.sure
        }
        let odds = [("c", 0.9), ("l", 0.1)]
        XCTAssertEqual(sure(verdict(odds, task: 0.7, follows: 0.3, depends: 0.3)), true)
        XCTAssertEqual(sure(verdict(odds, task: 0.69)), false)
        XCTAssertEqual(sure(verdict(odds, task: 0.9, follows: 0.31)), false)
        XCTAssertEqual(sure(verdict(odds, task: 0.9, depends: 0.31)), false)
        XCTAssertEqual(sure(verdict([], task: 0.69), [codex]), false)
        XCTAssertEqual(sure(verdict([], task: 0.7), [codex]), true)
        XCTAssertEqual(sure(verdict([], wants: ["c": 0.9], task: 0.69)), false)
        // Nor may the user have half asked for another one, or half ruled this one out.
        XCTAssertEqual(sure(verdict(odds, wants: ["l": 0.31], task: 0.9)), false)
        XCTAssertEqual(sure(verdict(odds, wants: ["l": 0.3], task: 0.9)), true)
        XCTAssertEqual(sure(verdict(odds, bars: ["c": 0.31], task: 0.9)), false)
    }

    func testAnAppAskedForByNameGoesFirst() {
        let full = with(claude, .spent, nil, "周额度已用 97%")
        XCTAssertEqual(Decision.settle(verdict([("c", 0.9), ("l", 0.1)], wants: ["l": 0.7]), candidates: [codex, claude]),
                       .init(app: "l", sure: true, why: "你点名的。"))
        // Even with nothing left, but then not without a click, and with another one at hand.
        XCTAssertEqual(Decision.settle(verdict([("c", 0.9), ("l", 0.1)], wants: ["l": 0.7]), candidates: [codex, full]),
                       .init(app: "l", rival: "c", sure: false, why: "你点名的，不过它的周额度已用 97%。"))
        // Likely is not certain: the figure is said, the app that fits best stands beside it, and it waits for a click.
        for chance in [0.6, 0.62, 0.69] {
            let choice = Decision.settle(verdict([("c", 0.9), ("l", 0.1)], wants: ["l": chance]), candidates: [codex, claude])
            XCTAssertEqual(choice, .init(app: "l", rival: "c", sure: false, why: "你像是点了它的名（\(Int((chance * 100).rounded()))%）。"))
        }
        // A mention is not a request.
        XCTAssertEqual(Decision.settle(verdict([("c", 0.9), ("l", 0.1)], wants: ["l": 0.4]), candidates: [codex, claude])?.app, "c")
        // An app that has left the list meanwhile cannot get it. Whether another one should is not for Harness Desk to say.
        for (chance, sure) in [(0.9, false), (0.31, false), (0.3, true)] {
            let choice = Decision.settle(verdict([("c", 0.9), ("l", 0.1)], wants: ["gone": chance]), candidates: [codex, claude])
            XCTAssertEqual([choice?.app == "c", choice?.sure], [true, sure], "\(chance)")
        }
    }

    /// An app that would get the task without a click for how well it fits does not lose that because the user seems to have named it too.
    func testALikelyNameDoesNotHoldBackAClearPick() {
        let rest = with(claude, .free, "空着")
        func settled(_ odds: [(String, Double)], named: Double = 0.62, other: Double = 0, bars: [String: Double] = [:], task: Double = 1,
                     of apps: [Decision.Candidate]? = nil) -> Decision.Choice? {
            Decision.settle(verdict(odds, wants: ["l": named, "c": other], bars: bars, task: task), candidates: apps ?? [codex, rest])
        }
        for named in [0.59, 0.6, 0.69, 0.7] {
            let choice = settled([("l", 0.8), ("c", 0.2)], named: named)
            XCTAssertEqual([choice?.app == "l", choice?.sure], [true, true], "\(named)")
        }
        XCTAssertEqual(settled([("l", 0.8), ("c", 0.2)]),
                       .init(app: "l", rival: "c", sure: true, why: "你像是点了它的名（62%）。把握 80%，其次 Codex 20%。Claude Code 空着。"))
        // Where the pick alone would wait for a click, the name does not help it over that.
        let waits = Decision.Choice(app: "l", rival: "c", why: "你像是点了它的名（62%）。")
        XCTAssertEqual(settled([("l", 0.69), ("c", 0.31)]), waits)
        XCTAssertEqual(settled([("l", 0.8), ("c", 0.2)], other: 0.31), waits)
        XCTAssertEqual(settled([("l", 0.8), ("c", 0.2)], bars: ["l": 0.31]), waits)
        XCTAssertEqual(settled([("l", 0.8), ("c", 0.2)], task: 0.69), waits)
        XCTAssertEqual(settled([("l", 0.8), ("c", 0.2)], of: [codex, with(claude, .spent, "空着", "周额度已用 97%")]),
                       .init(app: "l", rival: "c", why: "你像是点了它的名（62%），不过它的周额度已用 97%。"))
    }

    func testAnAppTheUserDoesNotWantIsOut() {
        let odds = [("c", 0.6), ("l", 0.3), ("a", 0.1)]
        let rest = with(claude, .free, "空着")
        XCTAssertEqual(Decision.settle(verdict(odds, bars: ["c": 0.9]), candidates: [codex, rest, third]),
                       .init(app: "l", rival: "a", sure: true, why: "你说了不要交给 Codex。把握 75%，其次 Antigravity 25%。Claude Code 空着。"))
        XCTAssertEqual(Decision.settle(verdict(odds, bars: ["c": 0.65]), candidates: [codex, rest, third])?.why,
                       "你像是说了不要交给 Codex（65%）。把握 75%，其次 Antigravity 25%。Claude Code 空着。")
        // Not enough to count.
        XCTAssertEqual(Decision.settle(verdict(odds, bars: ["c": 0.59]), candidates: [codex, rest, third])?.app, "c")
        // Even when it is the only one with something left of its limits.
        let full = with(claude, .spent, "空着", "周额度已用 97%")
        XCTAssertEqual(Decision.settle(verdict([("c", 0.9), ("l", 0.1)], bars: ["c": 0.9]), candidates: [codex, full]),
                       .init(app: "l", sure: false, why: "你说了不要交给 Codex。Claude Code 空着，周额度已用 97%。"))
        // The model that can talk may have passed it on, with one app left or more.
        var barred = codex
        barred.barred = true
        XCTAssertEqual(Decision.settle(nil, candidates: [barred, rest]), .init(app: "l", sure: true, why: "你说了不要交给 Codex。Claude Code 空着。"))
        XCTAssertNil(Decision.settle(verdict([("c", 1)], bars: ["c": 0.9, "l": 0.8]), candidates: [codex, claude]))
        // With one of two ruled out there is nothing left to weigh. It can only be the other one, as long as the first is out for certain.
        for odds in [[("l", 0.9), ("c", 0.1)], [("c", 0.95), ("l", 0.05)]] {
            XCTAssertEqual(Decision.settle(verdict(odds, bars: ["c": 0.9]), candidates: [codex, rest]),
                           .init(app: "l", sure: true, why: "你说了不要交给 Codex。Claude Code 空着。"))
            XCTAssertEqual(Decision.settle(verdict(odds, bars: ["c": 0.65]), candidates: [codex, rest]),
                           .init(app: "l", why: "你像是说了不要交给 Codex（65%）。Claude Code 空着。"))
        }
        // An app nothing is known about does not get a task because it is the last one there, not without a click.
        let stranger = Decision.Candidate(id: "s", name: "Orbit")
        XCTAssertEqual(Decision.settle(verdict([], bars: ["c": 0.9]), candidates: [codex, stranger]),
                       .init(app: "s", why: "你说了不要交给 Codex。看不出 Orbit 忙不忙。"))
        XCTAssertEqual(Decision.settle(verdict([("l", 0.9), ("c", 0.1)], bars: ["c": 0.9]), candidates: [codex, rest, stranger]),
                       .init(app: "l", why: "你说了不要交给 Codex。Orbit 没有写分工，没算进去。Claude Code 空着。"))
        // The figure on the card is also what decides on that.
        XCTAssertEqual(Decision.settle(verdict([("l", 0.55), ("c", 0.4), ("a", 0.05)], bars: ["c": 0.9]), candidates: [codex, rest, third]),
                       .init(app: "l", rival: "a", sure: true, why: "你说了不要交给 Codex。把握 92%，其次 Antigravity 8%。Claude Code 空着。"))
    }

    /// The model put nearly everything on an app the user does not want. What it gave the others tells them apart, but is no measure of how sure it was.
    func testThereAreNoFiguresWhereTheyWouldSayLittle() {
        let rest = with(claude, .free, "空着"), other = with(third, .free, "空着")
        func settled(_ l: Double, _ a: Double, _ apps: [Decision.Candidate], bars: Double = 0.9) -> Decision.Choice? {
            Decision.settle(verdict([("c", 1 - l - a), ("l", l), ("a", a)], bars: ["c": bars]), candidates: [codex] + apps)
        }
        XCTAssertEqual(settled(0.2, 0.04, [rest, other]),
                       .init(app: "l", rival: "a", why: "你说了不要交给 Codex。能选的应用里 Claude Code 最合适，其次 Antigravity。Claude Code 空着。"))
        XCTAssertEqual(settled(0.22, 0.04, [rest, other]),
                       .init(app: "l", rival: "a", sure: true, why: "你说了不要交给 Codex。把握 85%，其次 Antigravity 15%。Claude Code 空着。"))
        XCTAssertEqual(settled(0.05, 0.05, [rest, other]),
                       .init(app: "a", rival: "l", open: true, why: "你说了不要交给 Codex。Antigravity 和 Claude Code 差不多，你来定。"))
        let busy = with(claude, .busy, "正在做别的事"), used = with(claude, .spent, "空着", "周额度已用 96%")
        XCTAssertEqual(settled(0.06, 0.05, [busy, other]),
                       .init(app: "a", rival: "l", why: "你说了不要交给 Codex。和 Claude Code 差不多，Claude Code 正在做别的事，所以选了 Antigravity。Antigravity 空着。"))
        XCTAssertEqual(settled(0.1, 0.02, [used, other]),
                       .init(app: "a", rival: "l", why: "你说了不要交给 Codex。最合适的是 Claude Code，但它的周额度已用 96%，所以选了 Antigravity。Antigravity 空着。"))
        XCTAssertEqual(settled(0.02, 0.1, [used, other]),
                       .init(app: "a", why: "你说了不要交给 Codex。Antigravity 空着。Claude Code 额度快用完，没算进去。"))
        let seek = with(.init(id: "d", name: "DeepSeek Harness", source: .deepSeek), .free, "空着")
        XCTAssertEqual(Decision.settle(verdict([("c", 0.875), ("l", 0.045), ("a", 0.04), ("d", 0.04)], bars: ["c": 0.9]), candidates: [codex, busy, seek, other]),
                       .init(app: "a", rival: "d", open: true, why: "你说了不要交给 Codex。Antigravity 和 DeepSeek Harness 差不多，你来定。Claude Code 正在做别的事。"))
        // All of it was for an app the user did not name.
        XCTAssertEqual(Decision.settle(verdict([("a", 0.8), ("c", 0.15), ("l", 0.05)], wants: ["c": 0.9, "l": 0.8]), candidates: [codex, rest, third])?.why,
                       "你点了 Codex、Claude Code 的名。能选的应用里 Codex 最合适，其次 Claude Code。看不出 Codex 忙不忙。")
    }

    func testOfSeveralAppsAskedForOnlyThoseCount() {
        let odds = [("a", 0.6), ("c", 0.3), ("l", 0.1)]
        XCTAssertEqual(Decision.settle(verdict(odds, wants: ["c": 0.9, "l": 0.8]), candidates: [with(codex, .free, "空着"), claude, third]),
                       .init(app: "c", rival: "l", why: "你点了 Codex、Claude Code 的名。把握 75%，其次 Claude Code 25%。Codex 空着。"))
        XCTAssertEqual(Decision.settle(verdict(odds, wants: ["c": 0.9, "l": 0.65]), candidates: [codex, claude, third])?.why.hasPrefix("你像是点了 Codex、Claude Code 的名（65%）。"), true)
        // Nothing is known about one of them, so nobody asked how well it fits.
        let stranger = Decision.Candidate(id: "s", name: "Orbit")
        XCTAssertEqual(Decision.settle(verdict([("c", 0.7), ("l", 0.3)], wants: ["c": 0.9, "s": 0.9]), candidates: [codex, claude, stranger]),
                       .init(app: "c", rival: "s", open: true, why: "你点了 Codex、Orbit 的名。你来定。"))
        // What became of the others that were asked for is said.
        let used = with(codex, .spent, nil, "周额度已用 97%"), odds2 = verdict([("c", 0.7), ("l", 0.3)], wants: ["c": 0.9, "l": 0.9, "s": 0.9])
        XCTAssertEqual(Decision.settle(verdict([("c", 0.7), ("l", 0.3)], wants: ["c": 0.9, "s": 0.9]), candidates: [used, claude, stranger]),
                       .init(app: "s", why: "你点了 Codex、Orbit 的名。看不出 Orbit 忙不忙。Codex 额度快用完，没算进去。"))
        XCTAssertEqual(Decision.settle(odds2, candidates: [used, claude, stranger]),
                       .init(app: "l", rival: "s", open: true, why: "你点了 Codex、Claude Code、Orbit 的名。你来定。Codex 额度快用完，没算进去。"))
    }

    func testThoseThatFitAlikeAreToldApartByWhatTheyHaveOnTheirHands() {
        let even = verdict([("c", 0.52), ("l", 0.48)])
        XCTAssertEqual(Decision.settle(even, candidates: [codex, claude]),
                       .init(app: "c", rival: "l", open: true, why: "Codex 52%，Claude Code 48%，差不多，你来定。"))
        let busy = with(codex, .busy, "正在做别的事"), rest = with(claude, .free, "空着")
        XCTAssertEqual(Decision.settle(even, candidates: [busy, rest]),
                       .init(app: "l", rival: "c", why: "和 Codex 差不多（48% 对 52%），Codex 正在做别的事，所以选了 Claude Code。Claude Code 空着。"))
        // An app that cannot be seen at work is not said to be free.
        XCTAssertEqual(Decision.settle(even, candidates: [busy, claude])?.why,
                       "和 Codex 差不多（48% 对 52%），Codex 正在做别的事，所以选了 Claude Code。看不出 Claude Code 忙不忙。")
        let tight = with(claude, .tight, "空着", "5 小时额度已用 88%")
        XCTAssertEqual(Decision.settle(even, candidates: [busy, tight]),
                       .init(app: "c", rival: "l", why: "和 Claude Code 差不多（52% 对 48%），Claude Code 5 小时额度已用 88%，所以选了 Codex。Codex 正在做别的事。"))
        // What an app has on its hands never outweighs a clear answer.
        XCTAssertEqual(Decision.settle(verdict([("l", 0.8), ("c", 0.2)]), candidates: [codex, tight])?.app, "l")
    }

    func testAThirdAppThatFitsAsWellIsNotForgotten() {
        let odds = verdict([("c", 0.34), ("l", 0.33), ("a", 0.33)])
        let busy = with(codex, .busy, "正在做别的事"), asking = with(claude, .busy, "在等你授权"), rest = with(third, .free, "空着")
        XCTAssertEqual(Decision.settle(odds, candidates: [busy, asking, rest]),
                       .init(app: "a", rival: "c", why: "和 Codex 差不多（33% 对 34%），Codex 正在做别的事，所以选了 Antigravity。Antigravity 空着。"))
        // With two of the three at rest, the question is about those two.
        XCTAssertEqual(Decision.settle(odds, candidates: [busy, claude, rest]),
                       .init(app: "a", rival: "l", open: true, why: "Antigravity 33%，Claude Code 33%，差不多，你来定。Codex（34%）正在做别的事。"))
        // One that is well behind is not brought in.
        XCTAssertEqual(Decision.settle(verdict([("c", 0.45), ("l", 0.4), ("a", 0.15)]), candidates: [busy, asking, rest])?.open, true)
    }

    /// Limits are compared here, after the answer, so the service never learns of them.
    func testAnAppWithNothingLeftIsPassedOver() {
        let spent = with(codex, .spent, nil, "周额度已用 98%"), rest = with(claude, .free, "空着")
        // It was not the best one anyway.
        XCTAssertEqual(Decision.settle(verdict([("l", 0.76), ("a", 0.19), ("c", 0.05)]), candidates: [spent, rest, third]),
                       .init(app: "l", rival: "a", sure: true, why: "把握 76%，其次 Antigravity 19%。Claude Code 空着。Codex（5%）额度快用完，没算进去。"))
        // It was: that is said, it stays one click away, and nothing goes over unasked.
        XCTAssertEqual(Decision.settle(verdict([("c", 0.75), ("l", 0.24), ("a", 0.01)]), candidates: [spent, rest, third]),
                       .init(app: "l", rival: "c", sure: false, why: "最合适的是 Codex（75%），但它的周额度已用 98%，所以选了 Claude Code。Claude Code 空着。"))
        XCTAssertEqual(Decision.settle(verdict([("c", 0.9), ("l", 0.1)]), candidates: [spent, rest]),
                       .init(app: "l", rival: "c", sure: false, why: "最合适的是 Codex（90%），但它的周额度已用 98%，所以选了 Claude Code。Claude Code 空着。"))
        // The others fit alike, by the figures or because there are none for them.
        for odds in [[("c", 0.8), ("l", 0.1), ("a", 0.1)], [("c", 1), ("l", 0), ("a", 0)]] {
            XCTAssertEqual(Decision.settle(verdict(odds), candidates: [spent, rest, with(third, .free, "空着")])?.why,
                           "最合适的是 Codex（\(Int(odds[0].1 * 100))%），但它的周额度已用 98%。剩下的 Antigravity 和 Claude Code 差不多，你来定。")
            XCTAssertEqual(Decision.settle(verdict(odds), candidates: [spent, rest, with(third, .busy, "正在做别的事")])?.why,
                           "最合适的是 Codex（\(Int(odds[0].1 * 100))%），但它的周额度已用 98%。剩下的 Claude Code 和 Antigravity 差不多，Antigravity 正在做别的事，所以选了 Claude Code。Claude Code 空着。")
        }
        // How close they are is a matter of what is left to them, not of the whole.
        let working = with(claude, .busy, "正在做别的事"), idle = with(third, .free, "空着")
        XCTAssertEqual(Decision.settle(verdict([("c", 0.5), ("l", 0.3), ("a", 0.2)]), candidates: [spent, working, idle]),
                       .init(app: "l", rival: "c", sure: false,
                             why: "最合适的是 Codex（50%），但它的周额度已用 98%，所以选了 Claude Code。Claude Code 正在做别的事。"))
        // With all of them there, the best one is as good as any.
        let last = Decision.settle(verdict([("c", 0.9), ("l", 0.1)]), candidates: [spent, with(claude, .spent, "空着", "周额度已用 96%")])
        XCTAssertEqual(last, .init(app: "c", rival: "l", sure: false, why: "把握 90%，其次 Claude Code 10%。看不出 Codex 忙不忙，它的周额度已用 98%。所有应用的额度都快用完了。"))
        XCTAssertEqual(Decision.settle(nil, candidates: [spent])?.sure, false)
        // "All of them" is only said when it is all of them.
        let full = with(claude, .spent, "空着", "周额度已用 96%"), stranger = Decision.Candidate(id: "s", name: "Orbit")
        XCTAssertEqual(Decision.settle(verdict([("c", 0.9), ("l", 0.1)]), candidates: [spent, full, stranger])?.why,
                       "把握 90%，其次 Claude Code 10%。看不出 Codex 忙不忙，它的周额度已用 98%。它们的额度都快用完了。")
        XCTAssertEqual(Decision.settle(verdict([("c", 0.5), ("l", 0.4), ("a", 0.1)], bars: ["a": 0.9]), candidates: [spent, full, third])?.why,
                       "你说了不要交给 Antigravity。Codex 56%，Claude Code 44%，差不多，你来定。它们的额度都快用完了。")
    }

    /// What the card calls 把握 is what the model said. An app that is out for its limits does not make another one more certain.
    func testTheFiguresAreTheModelsOwn() {
        let spent = with(codex, .spent, nil, "周额度已用 97%"), rest = with(claude, .free, "空着"), other = with(third, .free, "空着")
        XCTAssertEqual(Decision.settle(verdict([("l", 0.51), ("c", 0.49)]), candidates: [spent, rest]),
                       .init(app: "l", why: "把握 51%。Claude Code 空着。Codex（49%）额度快用完，没算进去。"))
        XCTAssertEqual(Decision.settle(verdict([("l", 0.55), ("c", 0.3), ("a", 0.15)]), candidates: [spent, rest, other]),
                       .init(app: "l", rival: "a", why: "把握 55%，其次 Antigravity 15%。Claude Code 空着。Codex（30%）额度快用完，没算进去。"))
        // Every figure in a sentence is on the same scale.
        let seek = with(.init(id: "d", name: "DeepSeek Harness", source: .deepSeek), .free, "空着")
        XCTAssertEqual(Decision.settle(verdict([("c", 0.3), ("l", 0.29), ("d", 0.21), ("a", 0.2)]),
                                       candidates: [spent, with(claude, .busy, "正在做别的事"), seek, other]),
                       .init(app: "d", rival: "a", open: true, why: "最合适的是 Codex（30%），但它的周额度已用 97%。剩下的 DeepSeek Harness 和 Antigravity 差不多，你来定。Claude Code（29%）正在做别的事。"))
        XCTAssertEqual(Decision.settle(verdict([("l", 0.36), ("a", 0.34), ("c", 0.3)]), candidates: [spent, with(claude, .busy, "正在做别的事"), other]),
                       .init(app: "a", rival: "l", why: "和 Claude Code 差不多（34% 对 36%），Claude Code 正在做别的事，所以选了 Antigravity。Antigravity 空着。Codex（30%）额度快用完，没算进去。"))
        // What waits for a click for want of certainty never reads as if it had enough.
        for chance in [0.695, 0.699, 0.69999] {
            let choice = Decision.settle(verdict([("l", chance), ("c", 1 - chance)]), candidates: [codex, rest])
            XCTAssertEqual(choice?.sure, false)
            XCTAssertEqual(choice?.why.hasPrefix("把握 69%，"), true, choice?.why ?? "")
            XCTAssertEqual(Decision.settle(verdict([("c", 0.9), ("l", 0.1)], wants: ["l": chance]), candidates: [codex, rest])?.why, "你像是点了它的名（69%）。")
        }
        let enough = Decision.settle(verdict([("l", 0.7), ("c", 0.3)]), candidates: [codex, rest])
        XCTAssertEqual([enough?.sure, enough?.why.hasPrefix("把握 70%，")], [true, true])
        // Where the user ruled out what the model was all for, there are no figures for the rest.
        let odds = verdict([("c", 1), ("a", 0), ("l", 0)], bars: ["c": 0.9])
        XCTAssertEqual(Decision.settle(odds, candidates: [codex, rest, other]),
                       .init(app: "a", rival: "l", open: true, why: "你说了不要交给 Codex。Antigravity 和 Claude Code 差不多，你来定。"))
        XCTAssertEqual(Decision.settle(odds, candidates: [codex, rest, with(third, .busy, "正在做别的事")]),
                       .init(app: "l", rival: "a", why: "你说了不要交给 Codex。和 Antigravity 差不多，Antigravity 正在做别的事，所以选了 Claude Code。Claude Code 空着。"))
        XCTAssertEqual(Decision.settle(odds, candidates: [codex, rest, with(third, .spent, "空着", "周额度已用 96%")]),
                       .init(app: "l", why: "你说了不要交给 Codex。Claude Code 空着。Antigravity 额度快用完，没算进去。"))
    }

    func testEveryAppThatFitsAsWellIsNamed() {
        let seek = Decision.Candidate(id: "d", name: "DeepSeek Harness", source: .deepSeek), all = [codex, claude, seek, third]
        let choice = Decision.settle(verdict([("c", 0.26), ("l", 0.25), ("d", 0.25), ("a", 0.24)]), candidates: all)
        XCTAssertEqual(choice, .init(app: "c", rival: "d", open: true, why: "Codex 26%，DeepSeek Harness 25%，Claude Code 25%，Antigravity 24%，差不多，你来定。"))
        let spent = with(codex, .spent, nil, "周额度已用 97%")
        XCTAssertEqual(Decision.settle(verdict([("c", 0.4), ("l", 0.2), ("d", 0.2), ("a", 0.2)]), candidates: [spent, claude, seek, third])?.why,
                       "最合适的是 Codex（40%），但它的周额度已用 97%。剩下的 Antigravity、DeepSeek Harness 和 Claude Code 差不多，你来定。")
    }

    /// An app that can only be switched to, and that the user wrote nothing about, is a name and no more.
    func testAnAppNothingIsKnownAboutIsNotAskedAbout() throws {
        let stranger = Decision.Candidate(id: "s", name: "Orbit")
        var told = stranger
        told.duty = "画图"
        XCTAssertEqual(Set(answers(try questions(Decision.ballot("改脚本", spoken: true, candidates: [codex, claude, stranger]))["app"]).keys),
                       ["Codex", "Claude Code"])
        XCTAssertEqual(answers(try questions(Decision.ballot("改脚本", spoken: true, candidates: [codex, claude, told]))["app"])["Orbit"], "用户给它的分工：画图")
        // It can still be asked for by name.
        let named = try questions(Decision.ballot("让 Orbit 打开", spoken: true, candidates: [codex, claude, stranger]))
        XCTAssertEqual((named["named_1"]?["instructions"] as? String)?.contains("可能指的是 Orbit。"), true)
        XCTAssertNil(try questions(Decision.ballot("改脚本", spoken: true, candidates: [codex, stranger]))["app"])
        XCTAssertEqual(Decision.settle(nil, candidates: [codex, stranger]), .init(app: "c", why: "Orbit 没有写分工，没算进去。看不出 Codex 忙不忙。"))
        XCTAssertEqual(Decision.ignored([codex, claude, stranger]).map(\.name), ["Orbit"])
        XCTAssertTrue(Decision.ignored([stranger]).isEmpty && Decision.ignored([codex, told]).isEmpty)
        // When nothing is known of any, their names are all there is.
        let other = Decision.Candidate(id: "m", name: "Magpie")
        XCTAssertEqual(Set(answers(try questions(Decision.ballot("改脚本", spoken: true, candidates: [other, stranger]))["app"]).keys), ["Orbit", "Magpie"])
    }

    func testWhatAnAppHasOnItsHands() {
        var report = Report()
        report.available = true
        func made(open: Bool = true, showsWork: Bool = true, used: Double? = nil, left: Double = 86400, given: Decision.Given? = nil) -> Decision.Candidate {
            .init(id: "x", name: "X", open: open, showsWork: showsWork, report: report,
                  quota: used.map { Quota(windows: [.init(minutes: 300, used: $0, resets: now.addingTimeInterval(left))], asOf: now) }, given: given, now: now)
        }
        XCTAssertEqual(made().facts, "X 空着。")
        XCTAssertEqual(made(showsWork: false).facts, "看不出 X 忙不忙。")
        XCTAssertEqual(made(showsWork: false, used: 40).facts, "看不出 X 忙不忙，它的 5 小时额度已用 40%。")
        XCTAssertEqual(made(open: false).facts, "X 还没打开。")
        XCTAssertEqual(made(open: false).load, .free)
        // Proposed is not the same as handed over.
        XCTAssertEqual([made(given: .proposed).doing, made(given: .handed).doing], ["这次已经分到一件", "刚接了一件"])
        XCTAssertEqual([made(given: .proposed).load, made(given: .handed).load], [.busy, .busy])
        for (used, load) in [(79.0, Decision.Load.free), (80, .tight), (94, .tight), (95, .spent), (100, .spent)] {
            XCTAssertEqual(made(used: used).load, load, "\(used)")
        }
        XCTAssertEqual(made(used: 96).limit, "5 小时额度已用 96%")
        // It starts afresh before long, or has already.
        XCTAssertEqual(made(used: 99, left: 600).load, .free)
        XCTAssertNil(made(used: 99, left: 600).limit)
        XCTAssertEqual(made(used: 99, left: -5).load, .free)
        for (field, words) in [(\Report.active, "正在做别的事"), (\.waiting, "在等你回答"), (\.approvals, "在等你授权")] {
            report[keyPath: field] = 1
            XCTAssertEqual(made().doing, words)
            XCTAssertEqual(made().load, .busy)
        }
        XCTAssertEqual(made(used: 85).load, .tight)
        report = Report()
        XCTAssertNil(made().doing)
    }

    func testWordsThatNeedAModelThatCanTalk() {
        var verdict = Decision.Verdict()
        verdict.kinds = [.task: 0.6, .several: 0.2, .question: 0.1, .other: 0.1]
        XCTAssertTrue(verdict.isTask)
        verdict.follows = 0.5
        XCTAssertFalse(verdict.isTask)
        verdict.follows = 0
        // What hangs on how the apps are doing is for the one that is told.
        verdict.depends = 0.5
        XCTAssertFalse(verdict.isTask)
        verdict.depends = 0
        verdict.kinds = [.task: 0.45, .several: 0.4, .question: 0.15]
        XCTAssertFalse(verdict.isTask)
        XCTAssertTrue(verdict.hasWork)
        verdict.kinds = [.task: 0.1, .question: 0.9]
        XCTAssertFalse(verdict.isTask || verdict.hasWork)
    }

    func testOnlyWhatCanBeAKeyIsKept() {
        let made = "made-up-key-0123456789"
        XCTAssertEqual(Decision.key("  \(made)\n"), made)
        for bad in ["", "short", "two words in it 123456", "https://aistudio.google.com/docs/api-key", "密钥密钥密钥密钥密钥密钥密钥密钥密钥", String(repeating: "a", count: 513)] { XCTAssertNil(Decision.key(bad)) }
    }
}
