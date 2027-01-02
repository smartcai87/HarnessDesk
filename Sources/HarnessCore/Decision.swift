import Foundation

/// Which app should take a task, asked of a decision model. Such a model writes
/// no text: it is given questions with their possible answers and says how
/// likely each answer is. This file writes the questions, reads what comes back
/// and settles on an app. It opens no connection.
///
/// `ballot` holds everything that leaves this Mac: the words themselves, the
/// names and makers of the listed apps, what the user wrote about dividing work
/// and their last few choices. What the apps are doing and how full their limits
/// are stays here, and no request depends on it. Those are figures, and figures
/// are compared in `settle`.
public enum Decision {
    public static let model = "gemini-decision-2"
    public static let address = URL(string: "https://generativelanguage.googleapis.com/v1beta/decisions")!

    // Starting points, not measurements: nobody has compared the model's figures
    // with this user's choices yet.
    /// From here on an answer counts as given: what kind of thing was said, and whether an app was asked for.
    public static let clear = 0.6
    /// Two apps no further apart than this are as good as each other.
    public static let near = 0.15
    /// From here on a pick may go over without a click, where the user allows that at all.
    public static let sure = 0.7
    /// Up to here something is unlikely enough not to stand in the way of that.
    static let doubt = 0.3
    /// When the user rules out what had nearly all of the odds, less than this is
    /// left for the others together. Then their figures say little about them.
    static let slight = 0.25

    public static let dutyLimit = 200
    /// How many of the last choices go along, and how much of each task.
    public static let pastKept = 8, pastLimit = 80
    /// How much of the service's own words is shown.
    static let complaintLimit = 300

    // MARK: The apps

    /// What speaks against giving an app more to do just now, the least first.
    public enum Load: Int, Comparable, Sendable {
        case free
        /// At work, or waiting for the user.
        case busy
        /// A limit is filling up.
        case tight
        /// A limit is as good as used up.
        case spent
        public static func < (a: Load, b: Load) -> Bool { a.rawValue < b.rawValue }
    }

    /// What an app already got out of the same words.
    public enum Given: Sendable { case proposed, handed }

    /// One listed app. Only its name, who makes it and its duty are ever sent.
    public struct Candidate: Equatable, Sendable {
        /// Its bundle identifier.
        public var id: String
        public var name: String
        public var source: Source?
        /// What the user wrote it is for.
        public var duty: String?
        /// The user does not want it for this task.
        public var barred: Bool
        public var load = Load.free
        /// What it is doing, for the user to read. Nil when that cannot be seen: it may be at work all the same.
        public var doing: String?
        /// How full its limits are, where that is known.
        public var limit: String?

        /// `report` says what its sessions do, also while it is in front.
        /// `showsWork` is false for an app whose turns under way usually go
        /// unseen, and `given` says that it got another task out of the same words.
        public init(id: String, name: String, source: Source? = nil, duty: String? = nil, open: Bool = true,
                    showsWork: Bool = true, report: Report? = nil, quota: Quota? = nil, given: Given? = nil,
                    barred: Bool = false, now: Date = Date()) {
            self.id = id
            self.name = name
            self.source = source
            self.duty = duty.flatMap { Decision.line($0, Decision.dutyLimit) }
            self.barred = barred
            if let given {
                (doing, load) = (given == .handed ? "刚接了一件" : "这次已经分到一件", .busy)
            } else if !open {
                doing = "还没打开"
            } else if let report, report.available {
                if report.approvals > 0 { (doing, load) = ("在等你授权", .busy) }
                else if report.waiting > 0 { (doing, load) = ("在等你回答", .busy) }
                else if report.active > 0 { (doing, load) = ("正在做别的事", .busy) }
                else if showsWork { doing = "空着" }
            }
            // A window that starts afresh in a few minutes holds nobody up.
            let windows = quota?.current(now).filter { $0.resets.timeIntervalSince(now) > 15 * 60 } ?? []
            if let window = windows.max(by: { $0.used < $1.used }) {
                limit = "\(window.label)额度已用 \(Int(window.used.rounded()))%"
                switch window.level {
                case .fine: break
                case .tight: load = max(load, .tight)
                case .critical: load = .spent
                }
            }
        }

        /// What is known of it just now, as a sentence of its own.
        var facts: String {
            guard let doing else { return "看不出 \(name) 忙不忙" + (limit.map { "，" + Decision.its($0) } ?? "") + "。" }
            return "\(name) \(doing)" + (limit.map { "，\($0)" } ?? "") + "。"
        }

        /// What speaks against giving it more.
        var hindrance: String { (load >= .tight ? limit : doing) ?? "手上有事" }

        /// Who makes it. Someone may ask for "the one from Google".
        var maker: String? {
            switch source {
            case .codex?: return "OpenAI"
            case .claude?: return "Anthropic"
            case .deepSeek?: return "DeepSeek"
            case .antigravity?: return "Google"
            case nil: return nil
            }
        }

        /// Other names it goes by.
        private var others: [String] {
            switch source {
            case .codex?: return ["ChatGPT"]
            case .claude?: return ["克劳德"]
            case .deepSeek?: return ["深度求索", "DSH"]
            case .antigravity?: return ["反重力"]
            case nil: return []
            }
        }

        /// The words the user may call it by.
        var words: [String] {
            var found = [name] + others + [maker].compactMap { $0 }
            if let first = name.split(separator: " ").first, first.count >= 4 { found.append(String(first)) }
            if source == .antigravity { found.append("谷歌") }
            return found.filter { !$0.isEmpty }
        }

        /// Who that is, for a model that has only read one of its names.
        var introduction: String {
            let known = others.map { "也叫 \($0)" } + [maker.map { "\($0) 出的" }].compactMap { $0 }
            return known.isEmpty ? "" : "（\(known.joined(separator: "，"))）"
        }
    }

    /// "它的周额度已用 97%", with a space before a figure.
    static func its(_ limit: String) -> String { "它的" + (limit.first?.isNumber == true ? " " : "") + limit }

    /// The apps the text may speak of. That one is spoken of does not say that it is to do the work.
    static func mentioned(in text: String, _ candidates: [Candidate]) -> [Candidate] {
        candidates.filter { $0.words.contains { occurs($0, in: text) } }
    }

    /// Whether the word is there as a word of its own, and not as part of a longer
    /// one in Latin letters. "ClaudeCode" and "claude-code" are "Claude Code" too.
    static func occurs(_ word: String, in text: String) -> Bool {
        func gap(_ letter: Character) -> Bool { letter == " " || letter == "-" || letter == "_" }
        func joins(_ a: Character, _ b: Character) -> Bool {
            [a, b].allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }
        let word = word.lowercased().filter { !gap($0) }.map { $0 }, text = Array(text.lowercased())
        guard let first = word.first, let last = word.last else { return false }
        for start in text.indices where text[start] == first && (start == 0 || !joins(text[start - 1], first)) {
            var at = start, found = 0
            while found < word.count, at < text.count {
                if text[at] == word[found] { found += 1 } else if !gap(text[at]) || gap(text[at - 1]) { break }
                at += 1
            }
            if found == word.count, at == text.count || !joins(last, text[at]) { return true }
        }
        return false
    }

    // MARK: What is asked

    /// What a sentence said to the brain may be.
    public enum Kind: String, CaseIterable, Sendable {
        case task = "一件要做的事"
        case several = "几件分开的事"
        case question = "问一个问题"
        case other = "闲聊或没说清"
    }

    /// What the user may mean by speaking of an app.
    public enum Wish: String, CaseIterable, Sendable {
        case wanted = "由它来做"
        case barred = "不由它做"
        case topic = "只是提到"
    }

    /// A task the user handed over, and the app they chose for it.
    public struct Past: Equatable, Sendable {
        public var task: String
        public var app: String
        public init(task: String, app: String) {
            self.task = task
            self.app = app
        }
    }

    /// One request as it is sent, and which app each of its questions and answers stands for.
    public struct Ballot: Equatable, Sendable {
        public let body: Data
        var asksKind = false
        var asksFollows = false
        var asksDepends = false
        /// By the name of the question.
        var mentions = [String: String]()
        /// By the answer to the question which app fits.
        var apps = [String: String]()
    }

    /// Writes the request. Nil when there is nothing to ask, because one app is
    /// all there is to choose from. `spoken` marks words the user typed, about
    /// which it also has to be found out whether they are a task at all, and
    /// `follows` that something was said before them. Without `spoken` the text
    /// is a task that was already made out of what the user said.
    ///
    /// Every question sees the text and none sees another, so each one brings
    /// along what only it needs.
    public static func ballot(_ text: String, spoken: Bool, follows: Bool = false, candidates: [Candidate],
                              habits: String? = nil, past: [Past] = []) -> Ballot? {
        guard !candidates.isEmpty else { return nil }
        let title = spoken ? "用户这次说的话" : "这次的任务", text = Brain.excerpt(text)
        let everyone = options(candidates)
        let field = everyone.filter { option in known(candidates.filter { !$0.barred }).contains { $0.id == option.app.id } }
        var questions = [String: Any](), mentions = [String: String](), apps = [String: String]()
        func choice(_ question: String, _ answers: [String: String]) -> [String: Any] {
            ["type": "choice", "instructions": question, "criteria": answers]
        }
        func either(_ question: String, _ yes: String, _ no: String) -> [String: Any] {
            ["type": "noul", "instructions": question, "criteria": ["true_description": yes, "false_description": no]]
        }
        if spoken {
            // Neither of these two knows by itself what is meant by "the apps", or whose list it is.
            let listed = (everyone.count > 1 ? "几个应用，多数是编程 Agent：" : "一个应用：") + everyone.map(\.name).joined(separator: "、")
            let scene = "“\(title)”是用户对一个派活助手说的。这个助手管着用户电脑上的\(listed)。", these = everyone.count > 1 ? "这些" : "这个"
            questions["kind"] = choice(scene + "这段话属于哪一种？", [
                Kind.task.rawValue: "要让某个应用去做的事，比如改代码、写脚本、查出问题的原因、补测试、写文档、搜集资料。话很短、没说细节，或者里面分了几步，都算一件。",
                Kind.several.rawValue: "用户明说要拆成几件，或者要不止一个应用动手，比如一人做一半、各做一遍。",
                Kind.question.rawValue: "只想听到回答，不用谁去动手。比如问应用谁空着、额度还剩多少、哪个用得多、有什么在等用户处理，或者问一个几句话就能答完的知识。",
                Kind.other.rawValue: "打招呼、道谢、闲聊，或者看不出想让人做什么。"
            ])
            if follows {
                questions["follows"] = either("“\(title)”是不是要接着更早的对话才看得懂，也就是单看它不知道要做的是什么事？",
                                              "用“同样的”“刚才那个”“也给它一份”“再来一次”这类说法代替了要做的事。",
                                              "单看这段话就知道要做什么事。细节要到项目里去找，也算知道。")
            }
            questions["depends"] = either(scene + "它还有一份待处理清单，记着\(these)应用里等用户处理的事。用户是不是说了要先看\(these)应用现在的情况，或者看这份清单，才能定交给谁、做哪一件？",
                                          "比如谁空着给谁、哪个额度多给哪个、给刚做完的那个，或者说的是待处理清单里的某一条。",
                                          "没有这样的条件。只说了要做什么，或者直接说了给谁、不给谁，都算没有。说的是用户自己项目里的应用、清单或额度，也算没有。")
            let spokenOf = Set(mentioned(in: text, candidates).map(\.id))
            for (n, option) in everyone.filter({ spokenOf.contains($0.app.id) }).enumerated() {
                let name = option.name
                mentions["named_\(n + 1)"] = option.app.id
                questions["named_\(n + 1)"] = choice("“\(title)”里有一处可能指的是 \(name)\(option.app.introduction)。用户要不要由 \(name) 来做这件事？", [
                    Wish.wanted.rawValue: "用户说了让 \(name) 来做，或者把它算作可以来做的一个。",
                    Wish.barred.rawValue: "用户说了不要交给 \(name)。",
                    Wish.topic.rawValue: "没有说由不由它做。那一处指的是别的东西，或者提到它只是因为事情和它有关，比如给 \(name) 写适配、改它的设置、看它的日志，拿它举例或作比较。"
                ])
            }
        }
        if field.count > 1 {
            let divided = field.contains { $0.app.duty != nil }
            var question = "“\(title)”里的事，交给哪个应用做最合适？"
            if divided { question += "先看事情符合谁的分工。" }
            let habits = habits?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !habits.isEmpty { question += "\n\n用户还有这些要求，要照做：\n" + String(habits.prefix(Brain.habitsLimit)) }
            let lines = past.suffix(pastKept).compactMap { one in line(one.task, pastLimit).map { "- \($0) → \(one.app)" } }
            if !lines.isEmpty { question += "\n\n用户前几次是这样选的，可以参考：\n" + lines.joined(separator: "\n") }
            var answers = [String: String]()
            for option in field {
                let maker = option.app.maker.map { "\($0) 的编程 Agent。" }
                let duty = option.app.duty.map { "用户给它的分工：\($0)" } ?? (divided ? "用户没有写它的分工。" : nil)
                answers[option.name] = [maker, duty].compactMap { $0 }.joined()
                apps[option.name] = option.app.id
            }
            questions["app"] = choice(question, answers)
        }
        guard !questions.isEmpty else { return nil }
        let body: [String: Any] = ["model": model, "input": "【\(title)】\n" + text, "questions": questions]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return Ballot(body: data, asksKind: spoken, asksFollows: spoken && follows, asksDepends: spoken, mentions: mentions, apps: apps)
    }

    /// The apps something is known about: who makes them, or what the user wrote
    /// they are for. Of any other the model could only guess. All of them when nothing is known of any.
    static func known(_ candidates: [Candidate]) -> [Candidate] {
        let found = candidates.filter { $0.source != nil || $0.duty != nil }
        return found.isEmpty ? candidates : found
    }

    /// The apps that are passed over because nothing is known about them. One of them still gets a task it is named for.
    public static func ignored(_ candidates: [Candidate]) -> [Candidate] {
        let known = known(candidates)
        return candidates.filter { app in !known.contains { $0.id == app.id } }
    }

    /// Each app under a name the service takes as an answer: on one line, not too long, and unlike the others.
    static func options(_ candidates: [Candidate]) -> [(name: String, app: Candidate)] {
        var taken = Set<String>()
        return candidates.enumerated().map { index, app in
            var name = line(app.name, 60) ?? ""
            // The service counts code points and bytes, at most 128 and 512 of them. One character can be made of many.
            while name.utf16.count > 120 || name.utf8.count > 480 { name.removeLast() }
            if name.isEmpty { name = "应用 \(index + 1)" }
            var unique = name, n = 2
            while !taken.insert(unique).inserted {
                unique = "\(name) \(n)"
                n += 1
            }
            return (unique, app)
        }
    }

    /// The text on one line and no longer than `limit`. Nil when nothing is left of it.
    static func line(_ text: String, _ limit: Int) -> String? {
        let words = text.unicodeScalars.split { CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains($0) }
        let joined = words.map { String(String.UnicodeScalarView($0)) }.joined(separator: " ")
        return joined.isEmpty ? nil : Brain.cut(joined, limit)
    }

    // MARK: What comes back

    public struct Share: Equatable, Sendable {
        /// The app's bundle identifier.
        public var app: String
        /// 0 to 1.
        public var chance: Double
        public init(app: String, chance: Double) {
            self.app = app
            self.chance = chance
        }
    }

    public struct Verdict: Equatable, Sendable {
        /// Empty when it was not asked what kind of thing was said.
        public var kinds = [Kind: Double]()
        /// How likely it is that the words mean nothing without what was said before.
        public var follows = 0.0
        /// How likely it is that what they ask for hangs on what the apps are doing just now.
        public var depends = 0.0
        /// What the user most likely wants of the apps they spoke of, by bundle identifier.
        public var wishes = [String: [Wish: Double]]()
        /// The apps that were asked about, the most fitting first.
        public var ranking = [Share]()
        /// What the request used, as the service counted it.
        public var tokens = 0
        public init() {}

        /// The words can go to one app as they are. Questions, several tasks at
        /// once, anything that has to be looked up first and anything unclear
        /// need a model that can talk.
        public var isTask: Bool { (kinds[.task] ?? 0) >= Decision.clear && max(follows, depends) < 0.5 }
        /// As above, with little doubt. A task that was made out of the words is one.
        var isPlainTask: Bool {
            (kinds.isEmpty || (kinds[.task] ?? 0) >= Decision.sure) && max(follows, depends) <= Decision.doubt
        }
        /// What they ask for hangs on states, limits or the waiting list. Of those only the model that can talk is told.
        public var needsStates: Bool { depends >= 0.5 }
        /// There is at least something to do in them.
        public var hasWork: Bool { (kinds[.task] ?? 0) + (kinds[.several] ?? 0) >= 0.5 }
    }

    /// Why there is no verdict.
    public enum Trouble: Error, Equatable, Sendable {
        /// Stopped by the user.
        case stopped
        case offline, late, unreachable
        /// The Keychain did not give the key out, with its reason.
        case locked(String)
        /// The service does not know the key.
        case key(String?)
        /// It knows the key, but does not serve the project it belongs to.
        case project(String?)
        case region
        /// The region is served, but only for projects that pay.
        case unpaid
        case credit
        case limit(String?)
        case blocked
        /// Neither the address nor the model is what it was.
        case gone(String?)
        case down
        case refused(String?)
        case garbled

        public var text: String {
            func said(_ words: String?) -> String { words.map { "（Google 说：\($0)）" } ?? "" }
            switch self {
            case .stopped: return "已停止"
            case .offline: return "这台 Mac 没有联网"
            case .late: return "等了几秒没有回答"
            case .unreachable: return "连不上 Google 的服务器"
            case .locked(let why): return "没有从钥匙串里读到密钥：\(why)"
            case .key(let words): return "Google 不认这个密钥，刚建的可能要等一分钟才生效" + said(words)
            case .project(let words): return "Google 拒绝了这个密钥，问题多半在它所属的项目：没有启用、没有验证，或者结算有问题" + said(words)
            case .region: return "Google 说你所在的地区不能用这个接口"
            case .unpaid: return "Google 说你所在的地区没有免费额度，要先给密钥所属的项目开通付费"
            case .credit: return "这个密钥所在项目的预付余额用完了"
            case .limit(let words): return "用量到了上限，要等它恢复" + said(words)
            case .blocked: return "Google 的安全过滤拦下了这段话"
            case .gone(let words): return "Google 那边找不到这个模型，可能已经改名或停用" + said(words)
            case .down: return "Google 的服务暂时出错"
            case .refused(let words): return "Google 没有受理这次请求" + said(words)
            case .garbled: return "Google 的回答和文档写的格式不一样"
            }
        }
    }

    /// Reads the answer to a ballot. `secret` is the key it was asked with: the
    /// service puts it into some of its complaints, and it is not to be shown.
    public static func read(_ data: Data, status: Int, for ballot: Ballot, secret: String? = nil) -> Result<Verdict, Trouble> {
        guard (200..<300).contains(status) else { return .failure(trouble(status, data, secret: secret)) }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .failure(.garbled) }
        // The documents disagree on whether a blocked request comes back as an error or like this.
        if let reason = (object["prompt_feedback"] as? [String: Any])?["block_reason"], !(reason is NSNull) { return .failure(.blocked) }
        guard let answers = object["answers"] as? [String: Any] else { return .failure(.garbled) }
        func number(_ value: Any?) -> Double? {
            guard let found = (value as? NSNumber)?.doubleValue, found.isFinite else { return nil }
            return min(max(found, 0), 1)
        }
        /// The probability of each known answer, together 1. Anything that was not
        /// among the answers is left out, and where that is much, nothing can be made of the rest.
        func shares(_ question: String, _ known: [String]) -> [String: Double]? {
            guard let found = (answers[question] as? [String: Any])?["probabilities"] as? [String: Any] else { return nil }
            let given = known.map { ($0, number(found[$0]) ?? 0) }
            let whole = given.reduce(0) { $0 + $1.1 }
            guard whole > 0.9 else { return nil }
            return Dictionary(given.map { ($0.0, $0.1 / whole) }, uniquingKeysWith: { first, _ in first })
        }
        var verdict = Verdict()
        if ballot.asksKind {
            guard let found = shares("kind", Kind.allCases.map(\.rawValue)) else { return .failure(.garbled) }
            for (name, chance) in found { Kind(rawValue: name).map { verdict.kinds[$0] = chance } }
        }
        for (question, field) in [("follows", \Verdict.follows), ("depends", \.depends)]
        where question == "follows" ? ballot.asksFollows : ballot.asksDepends {
            guard let found = number((answers[question] as? [String: Any])?["noul"]) else { return .failure(.garbled) }
            verdict[keyPath: field] = found
        }
        for (question, app) in ballot.mentions {
            guard let found = shares(question, Wish.allCases.map(\.rawValue)) else { return .failure(.garbled) }
            verdict.wishes[app] = Dictionary(uniqueKeysWithValues: Wish.allCases.map { ($0, found[$0.rawValue] ?? 0) })
        }
        if !ballot.apps.isEmpty {
            guard let found = shares("app", Array(ballot.apps.keys)) else { return .failure(.garbled) }
            verdict.ranking = ballot.apps.map { Share(app: $0.value, chance: found[$0.key] ?? 0) }
                .sorted { ($1.chance, $0.app) < ($0.chance, $1.app) }
        }
        // Added up over many requests, so nothing absurd may get in.
        let tokens = ((object["usage"] as? [String: Any])?["total_input_tokens"] as? NSNumber)?.doubleValue ?? 0
        verdict.tokens = tokens.isFinite ? Int(min(max(tokens, 0), 10_000_000)) : 0
        return .success(verdict)
    }

    /// What went wrong, from the status and the service's own words.
    static func trouble(_ status: Int, _ data: Data, secret: String? = nil) -> Trouble {
        let error = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? [String: Any]
        let words = (error?["message"] as? String).flatMap { said in
            line(secret.map { $0.isEmpty ? said : said.replacingOccurrences(of: $0, with: "…") } ?? said, complaintLimit)
        }
        let code = ((error?["code"] as? String) ?? (error?["status"] as? String) ?? "").lowercased()
        func says(_ part: String) -> Bool { words?.range(of: part, options: .caseInsensitive) != nil }
        if says("free tier is not available") { return .unpaid }
        if says("location is not supported") || says("not available in your country") || says("region is not supported") { return .region }
        if ["safety", "prohibited_content", "blocklist", "image_safety", "content_blocked"].contains(code) { return .blocked }
        switch status {
        case 401: return .key(words)
        case 403: return .project(words)
        case 402: return .credit
        case 404: return .gone(words)
        case 408, 500...: return .down
        case 429: return .limit(words)
        default: return says("api key") ? .key(words) : .refused(words)
        }
    }

    // MARK: Which app it is

    public struct Choice: Equatable, Sendable {
        /// The app that is put forward.
        public var app: String
        /// The next best, or the best where its limits ruled it out. When `open`, it is as good as the first.
        public var rival: String?
        /// Too close to call: the user picks one of the two.
        public var open = false
        /// Settled enough to go over without a click, where the user allows that.
        public var sure = false
        /// The reason, for the user to read.
        public var why: String
    }

    /// Settles on an app. What the user said of an app comes first: one they do
    /// not want is out, and one they asked for gets the task whatever else is
    /// true. Otherwise it is the most fitting one that has something left of its
    /// limits. Of several that fit about as well, the one with the least on its
    /// hands is taken, and when that does not tell them apart, the user is
    /// asked. Nil when there is no app to put forward.
    ///
    /// Every figure in the reason is the model's own, as a share of what it gave
    /// to all apps the user did not rule out. An app that is passed over for its
    /// limits keeps its share, for that makes no other one fit any better.
    public static func settle(_ verdict: Verdict?, candidates: [Candidate]) -> Choice? {
        typealias Weighed = (app: Candidate, chance: Double)
        /// What falls short of `sure` is not rounded up to it.
        func percent(_ chance: Double) -> String {
            let line = Int((sure * 100).rounded()), shown = Int((chance * 100).rounded())
            return "\(chance < sure ? min(shown, line - 1) : shown)%"
        }
        func names(_ apps: [Candidate]) -> String { apps.map(\.name).joined(separator: "、") }
        func chance(_ wish: Wish, _ app: Candidate) -> Double { verdict?.wishes[app.id]?[wish] ?? 0 }
        /// What the user said of these apps, with the figure where it is no more than likely.
        func said(_ what: String, _ apps: [Weighed], _ rest: String) -> String {
            guard let least = apps.map(\.chance).min() else { return "" }
            return (least >= sure ? "你" : "你像是") + what + names(apps.map(\.app)) + rest + (least >= sure ? "。" : "（\(percent(least))）。")
        }

        let barred = candidates.filter { $0.barred || chance(.barred, $0) >= clear }
            .map { (app: $0, chance: $0.barred ? 1 : chance(.barred, $0)) }
        /// Neither the words nor what they say of the apps leave much doubt. That
        /// goes for an app too that has left the list since it was asked about.
        func plain(_ app: Candidate) -> Bool {
            verdict?.isPlainTask ?? true && chance(.barred, app) <= doubt && barred.allSatisfy { $0.chance >= sure }
                && (verdict?.wishes ?? [:]).allSatisfy { $0.key == app.id || $0.value[.wanted] ?? 0 <= doubt }
        }
        let open = candidates.filter { one in !barred.contains { $0.app.id == one.id } }
        let wanted = open.filter { chance(.wanted, $0) >= clear }
        if wanted.count == 1, let app = wanted.first {
            let held = app.load >= .tight ? app.limit.map { "，不过" + its($0) } ?? "" : ""
            let other = verdict?.ranking.first { share in open.contains { $0.id == share.app && $0.id != app.id && $0.load < .spent } }
            guard chance(.wanted, app) < sure else {
                return Choice(app: app.id, rival: app.load < .spent ? nil : other?.app, sure: app.load < .spent && plain(app), why: "你点名的\(held)。")
            }
            let likely = "你像是点了它的名（\(percent(chance(.wanted, app)))）"
            // Where it would get the task without a click anyway, that it seems to have been named does not take this away.
            var unnamed = verdict
            unnamed?.wishes[app.id]?[.wanted] = 0
            if let same = settle(unnamed, candidates: candidates), same.app == app.id, same.sure {
                return Choice(app: app.id, rival: same.rival, sure: true, why: "\(likely)。\(same.why)")
            }
            return Choice(app: app.id, rival: other?.app, why: "\(likely)\(held)。")
        }

        // Asked for by name, an app needs nothing more to be known about it.
        let field = wanted.isEmpty ? known(open) : wanted
        let able = field.filter { $0.load < .spent }, exhausted = able.isEmpty, pool = exhausted ? field : able
        let given = (verdict?.ranking ?? []).compactMap { share in field.first { $0.id == share.app }.map { (app: $0, chance: share.chance) } }
        let whole = given.reduce(0) { $0 + $1.chance }, rough = whole < slight
        /// The best first. Without figures at all, none is better than another.
        let ranking = given.map { (app: $0.app, chance: whole > 0.001 ? $0.chance / whole : 0) }
        /// An app with its figure, if there is one worth giving.
        func shown(_ one: Weighed) -> String { one.app.name + (rough ? "" : "（\(percent(one.chance))）") }
        /// Between a name and what is said of it there is a space, unless brackets are there already.
        func tell(_ name: String, _ more: String) -> String { name + (name.hasSuffix("）") ? "" : " ") + more }
        /// The best of all, where nothing is left of its limits.
        let missed = ranking.first.flatMap { best in best.chance == 0 || pool.contains { $0.id == best.app.id } ? nil : best }
        /// What limits did to the choice. Where the apps were `weighed`, with their figures, and without `missed`, of which the reason speaks itself.
        func limits(weighed: Bool) -> String {
            let spent = field.filter { app in !pool.contains { $0.id == app.id } && !(weighed && app.id == missed?.app.id) }
                .map { app in weighed ? ranking.first { $0.app.id == app.id }.map(shown) ?? app.name : app.name }
            return (spent.isEmpty ? "" : tell(spent.joined(separator: "、"), "额度快用完，没算进去。"))
                + (exhausted && field.count > 1 ? "\(field.count == candidates.count ? "所有应用" : "它们")的额度都快用完了。" : "")
        }
        let before = said("说了不要交给 ", barred, "") + said("点了 ", wanted.map { ($0, chance(.wanted, $0)) }, " 的名")

        let left = ranking.filter { one in pool.contains { $0.id == one.app.id } }
        guard let best = left.first, ranking.count > 1, wanted.isEmpty || left.count == pool.count else {
            // There was nothing to weigh, or which one fits was not asked of all of these.
            guard let only = pool.first else { return nil }
            if pool.count > 1 {
                return wanted.isEmpty ? nil : Choice(app: only.id, rival: pool[1].id, open: true, why: before + "你来定。" + limits(weighed: false))
            }
            let strange = wanted.isEmpty ? ignored(open) : []
            let alone = candidates.count == 1 ? "列表里只有它。" : strange.isEmpty ? "" : "\(names(strange)) 没有写分工，没算进去。"
            // With every other one ruled out it can only be this one, if anything is known about it.
            let certain = open.count == 1 && !exhausted && !ignored(candidates).contains { $0.id == only.id }
            return Choice(app: only.id, sure: certain && plain(only), why: before + alone + only.facts + limits(weighed: false))
        }

        // What is left is weighed among itself. Where nothing at all speaks for any of it, all of it fits alike.
        let rest = left.reduce(0) { $0 + $1.chance }, after = limits(weighed: true)
        let close = left.filter { rest <= 0.001 || (best.chance - $0.chance) / rest <= near }
        let light = close.filter { one in close.allSatisfy { one.app.load <= $0.app.load } }
        let ruledOut = missed.map { "最合适的是 \(shown($0))，但" + its($0.app.hindrance) }
        if light.count > 1 {
            let alike = names(light.dropLast().map(\.app)) + " 和 \(light[light.count - 1].app.name) "
            let even = ruledOut.map { "\($0)。剩下的 \(alike)" }
                ?? (rough ? alike : light.map { "\($0.app.name) \(percent($0.chance))，" }.joined())
            let busy = best.app.id == light[0].app.id ? "" : tell(shown(best), best.app.hindrance) + "。"
            return Choice(app: light[0].app.id, rival: light[1].app.id, open: true, why: "\(before)\(even)差不多，你来定。\(busy)\(after)")
        }
        let taken = light[0], tail = taken.app.facts + after
        if let passed = close.first(where: { $0.app.id != taken.app.id }) {
            let alike = ruledOut.map { "\($0)。剩下的 \(taken.app.name) 和 \(passed.app.name) 差不多" }
                ?? "和 \(passed.app.name) 差不多" + (rough ? "" : "（\(percent(taken.chance)) 对 \(percent(passed.chance))）")
            return Choice(app: taken.app.id, rival: passed.app.id,
                          why: "\(before)\(alike)，\(passed.app.name) \(passed.app.hindrance)，所以选了 \(taken.app.name)。\(tail)")
        }
        if let missed, let ruledOut {
            return Choice(app: taken.app.id, rival: missed.app.id, why: "\(before)\(ruledOut)，所以选了 \(taken.app.name)。\(tail)")
        }
        let next = left.count > 1 ? left[1] : nil
        let odds = rough ? next.map { "能选的应用里 \(taken.app.name) 最合适，其次 \($0.app.name)。" } ?? ""
            : "把握 \(percent(taken.chance))\(next.map { "，其次 \($0.app.name) \(percent($0.chance))" } ?? "")。"
        return Choice(app: taken.app.id, rival: next?.app.id, sure: !rough && best.chance >= sure && !exhausted && plain(taken.app), why: before + odds + tail)
    }

    // MARK: The key, and trying it

    /// The key as it is kept, or nil when what was typed cannot be one. What a
    /// key looks like is not written down anywhere, so only the plainest mistakes
    /// are caught.
    public static func key(_ typed: String) -> String? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (16...512).contains(text.count), text.unicodeScalars.allSatisfy({ (0x21...0x7E).contains($0.value) }), !text.contains("://") else { return nil }
        return text
    }

    /// What is asked when the user tries the key.
    public static let sample = "把登录页的报错提示改得清楚一点"
}
