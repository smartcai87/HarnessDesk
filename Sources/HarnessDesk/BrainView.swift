import SwiftUI
import HarnessCore

/// Says that a request is under way, and for how long.
struct ThinkingLine: View {
    let text: String
    var since: Date?

    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.small).scaleEffect(0.75).frame(width: 14, height: 14)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
            if let since {
                TimelineView(.periodic(from: since, by: 1)) { moment in
                    Text("\(max(0, Int(moment.date.timeIntervalSince(since)))) 秒").font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// What has just come takes no clicks for as long as a double click may last, and neither does what it has moved.
    /// They were for whatever stood there before.
    func settles<Value: Equatable>(after newest: Value?) -> some View { modifier(Settling(newest: newest)) }
}

private struct Settling<Value: Equatable>: ViewModifier {
    let newest: Value?
    @State private var settled: Value?

    func body(content: Content) -> some View {
        content.allowsHitTesting(settled == newest).task(id: newest) {
            guard (try? await Task.sleep(nanoseconds: UInt64(Desk.secondHalf * 1_000_000_000))) != nil else { return }
            settled = newest
        }
    }
}

/// How a card shows a task that is too long to be read there. All of it goes over.
private func excerpt(_ task: String) -> String { Brain.excerpt(task) { "中间 \($0) 个字没有显示" } }

/// A task the brain would hand over, with the ways to take it up or turn it
/// down. In the list it is `compact`.
struct ProposalCard: View {
    @ObservedObject var desk: Desk
    let proposal: Proposal
    var compact = false
    private var client: Client? { desk.clients.first { $0.id == proposal.app } }
    private var asks: Bool { desk.asks(proposal) }
    /// The app it is on its way to, for as long as that one is still counted on.
    private var goal: Client? {
        guard desk.arriving, desk.leaving.contains(proposal.id), let errand = desk.errand, errand.task == proposal.task else { return nil }
        return errand.app
    }
    private var title: String {
        if let goal { return "正在交给 \(goal.label)…" }
        switch proposal.state {
        case .choosing: return "正在挑应用…"
        case .waiting: return asks ? "交给谁？" : "交给 \(proposal.name)"
        case .handed: return proposal.pasted ? "已复制，待粘贴到 \(proposal.name)" : "已交给 \(proposal.name)，由你发送"
        case .dropped: return asks ? "没有交出去" : "没有交给 \(proposal.name)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            HStack(spacing: 6) {
                if proposal.state == .choosing || goal != nil {
                    ProgressView().controlSize(.small).scaleEffect(0.75).frame(width: 16, height: 16).accessibilityHidden(true)
                } else if let client, !asks {
                    Image(nsImage: client.icon).resizable().interpolation(.high).frame(width: 16, height: 16).accessibilityHidden(true)
                }
                Text(title).font(.system(size: compact ? 11 : 12, weight: .medium)).lineLimit(1)
                    .foregroundStyle(proposal.state == .waiting ? Color.primary : Color.secondary)
                Spacer(minLength: 0)
            }
            // What Codex wrote is there to be read before nodding. The user's own words stand right above.
            Text(excerpt(proposal.task)).font(.system(size: compact ? 11 : 12)).lineLimit(compact ? 3 : proposal.own ? 14 : nil)
                .foregroundStyle(proposal.state == .dropped ? Color.secondary : Color.primary)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            // In the list the brain's own words stand right above. A pick of the decision model comes without any.
            if let why = desk.reason(proposal), !compact || (proposal.state == .waiting && (proposal.weighed || asks)) {
                Text(why).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(compact ? 5 : nil).fixedSize(horizontal: false, vertical: true)
            }
            if [.waiting, .choosing].contains(proposal.state) { ProposalButtons(desk: desk, proposal: proposal, menu: true) }
        }
        .padding(compact ? 8 : 10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// What can be done with a proposal: give it to the app that was picked, to the
/// one that came second, or to any other, or to nobody. They stand in one row
/// where there is room, else in two or more.
struct ProposalButtons: View {
    @ObservedObject var desk: Desk
    let proposal: Proposal
    /// Every other app is there too, in a menu. Beside the ball there is none.
    let menu: Bool
    private var picked: Client? { desk.clients.first { $0.id == proposal.app } }
    private var rival: Client? { desk.clients.first { $0.id == proposal.rival } }
    /// Those without a button of their own. The one that came second only has it beside the first.
    var others: [Client] { desk.clients.filter { $0.id != proposal.app && (picked == nil || $0.id != proposal.rival) } }
    /// The words may have been no task. The model that can talk is only there with its command line.
    private var answers: Bool { proposal.own && proposal.state == .waiting && desk.engineState != .missing }
    private var help: String {
        (picked == nil ? "选一个应用来做这件事" : "把这个任务交给另一个应用") + (answers ? "，或者让大脑来回答" : "")
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { apps; more; Spacer(minLength: 2); no }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) { apps }
                HStack(spacing: 8) { more; Spacer(minLength: 2); no }
            }
            VStack(alignment: .leading, spacing: 5) {
                apps
                HStack(spacing: 8) { more; Spacer(minLength: 2); no }
            }
        }
    }

    @ViewBuilder
    private var apps: some View {
        if let picked {
            if proposal.open { give(picked) } else {
                Button("交过去") { desk.accept(proposal.id) }.controlSize(.small).fixedSize().help(hint(picked))
            }
            if let rival { give(rival) }
        } else if !menu {
            Button("选应用") { desk.openCard(proposal.id) }.controlSize(.small).fixedSize().help("打开列表，选一个应用")
        }
    }

    private func give(_ client: Client) -> some View {
        // Of a name without end the button shows the beginning. It would push everything else out of sight.
        Button { desk.accept(proposal.id, as: client) } label: { Text("给 \(client.label)").lineLimit(1) }.controlSize(.small).help(hint(client))
    }

    private func hint(_ client: Client) -> String {
        Handoff(proposal.task, link: desk.draftLink(client)) != .paste ? "在 \(client.label) 新建会话并填入任务，由你发送" : "复制任务并切到 \(client.label)，由你粘贴后发送"
    }

    @ViewBuilder
    private var more: some View {
        if menu, !others.isEmpty || answers {
            Menu {
                ForEach(others) { other in Button(other.label) { desk.accept(proposal.id, as: other) } }
                if answers {
                    if !others.isEmpty { Divider() }
                    Button("不是任务，让大脑回答") { desk.answerInstead(proposal.id) }
                        .disabled(desk.thinking != nil || desk.engineState == .checking)
                }
            } label: { Text(picked == nil ? "选应用" : rival == nil && !answers ? "改交给" : "更多").font(.system(size: 11)) }
            .menuStyle(.borderlessButton).controlSize(.small).fixedSize()
            .help(help)
        }
    }

    private var no: some View {
        Button("不用了") { desk.drop(proposal.id) }.buttonStyle(.link).font(.system(size: 11)).fixedSize()
    }
}

/// A remark of Harness Desk's own on what the brain did.
struct Aside: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// Under the task line: what the brain is doing, and what it last said.
struct BrainStrip: View {
    @ObservedObject var desk: Desk

    /// Whether there is anything to show.
    static func shows(_ desk: Desk) -> Bool {
        guard desk.brain else { return false }
        return desk.thinking != nil || desk.engineState == .checking || desk.shown != nil || !desk.waiting.isEmpty || ails(desk)
    }
    /// Whether a word on the command line is due. With the decision model in charge a plain task goes without it, and whatever does not says so.
    private static func ails(_ desk: Desk) -> Bool {
        guard desk.aimsAtBrain else { return false }
        switch desk.engineState {
        case .ready, .checking: return false
        case .missing, .unchecked: return !desk.decides
        case .refused: return true
        }
    }
    /// The cards that wait elsewhere in the conversation. In the list nothing else tells of them.
    private var others: Int { desk.waiting.filter { card in desk.shown?.proposals.contains { $0.id == card.id } != true }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if desk.engineState == .checking {
                ThinkingLine(text: "正在核对 Codex 的工具，大约 20 秒。每个版本通过一次就行")
            } else if desk.thinking != nil {
                ThinkingLine(text: desk.progress ?? "大脑在想…", since: desk.thinking)
            }
            if let turn = desk.shown {
                if !turn.text.isEmpty {
                    Text(turn.text).font(.system(size: 12)).lineLimit(7).multilineTextAlignment(.leading)
                        .foregroundStyle(turn.failed ? Color.orange : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let aside = turn.aside { Aside(text: aside) }
                // On a low display the cards scroll, so that the apps below keep their room. While one of them
                // waits for an answer, as much as the smallest such card needs stays in view.
                ViewThatFits(in: .vertical) {
                    cards(turn)
                    ScrollView { cards(turn) }
                        .frame(minHeight: turn.proposals.contains { [.waiting, .choosing].contains($0.state) } ? 72 : 0)
                }
            } else if desk.thinking == nil, Self.ails(desk) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(desk.engineLine).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Button("查看") { desk.openBrain?() }.buttonStyle(.link).font(.system(size: 11))
                }
            }
            if desk.thinking == nil, desk.shown != nil || others > 0 {
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    if desk.shown != nil { Button("收起") { desk.showing = nil }.buttonStyle(.link).font(.system(size: 11)) }
                    Button(others > 0 ? "完整对话（\(desk.shown == nil ? "有" : "另有") \(others) 条在等你）" : "完整对话") { desk.openBrain?() }
                        .buttonStyle(.link).font(.system(size: 11))
                }
            }
        }
        .padding(.horizontal, 17).padding(.bottom, 8)
    }

    private func cards(_ turn: BrainTurn) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(turn.proposals.filter { $0.state != .dropped }) { ProposalCard(desk: desk, proposal: $0, compact: true) }
        }
    }
}

/// Beside the ball while the list is closed: one proposal, to take up or turn down.
struct OfferView: View {
    @ObservedObject var desk: Desk
    let proposal: Proposal
    private var more: Int { desk.more(than: proposal.id) }
    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(desk.asks(proposal) ? "这件事交给谁？" : "大脑建议交给 \(proposal.name)").font(.system(size: 12, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.8).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                if more > 0 { Text("另有 \(more) 条").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize() }
            }
            Text(excerpt(proposal.task)).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            if proposal.weighed || desk.asks(proposal), let why = desk.reason(proposal) {
                Text(why).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(4)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            ProposalButtons(desk: desk, proposal: proposal, menu: false)
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 9)
        .accessibilityElement(children: .contain)
        .frame(width: BallPlacement.listWidth - 20, alignment: .leading)
        .background(.thickMaterial, in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.12)))
        .settles(after: proposal.id)
    }
}

/// The brain's part of the window: its switch, what it runs on, and the whole conversation.
struct BrainView: View {
    @ObservedObject var desk: Desk
    @ObservedObject var tab = WindowTab()
    @FocusState private var typing: Bool
    private var enabled: Binding<Bool> { Binding(get: { desk.brain }, set: { desk.setBrain($0) }) }
    private var busy: Bool { desk.thinking != nil || desk.engineState == .checking }
    private var ready: Bool { Brain.message(tab.draft) != nil && !busy }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 14).layoutPriority(1)
            if desk.brain {
                Divider()
                conversation
                Divider()
                composer.padding(.horizontal, 16).padding(.vertical, 12)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(minWidth: 480, idealWidth: 540, minHeight: 360, idealHeight: 640)
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Switch and settings

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: enabled) { Text("大脑").font(.system(size: 17, weight: .semibold)) }
                .toggleStyle(.switch)
            if desk.brain {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(desk.engineLine).font(.system(size: 11)).fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(desk.engineState == .ready || desk.engineState == .checking ? Color.secondary : Color.orange)
                    if desk.engineState == .unchecked { Button("核对") { desk.checkEngine() }.buttonStyle(.link).font(.system(size: 11)) }
                    if case .refused = desk.engineState {
                        Button("重新核对") { desk.checkEngine() }.buttonStyle(.link).font(.system(size: 11))
                    }
                    if desk.engineState == .checking {
                        Button("停止") { desk.stopThinking() }.buttonStyle(.link).font(.system(size: 11))
                    }
                }
                // Inside it the settings would get their full height in a low window too. Beside it they take what is left.
                DisclosureGroup(isExpanded: $tab.unfolded) {} label: {
                    // By itself only the small triangle beside the words takes clicks.
                    Text("设置与说明").font(.system(size: 12)).contentShape(Rectangle()).onTapGesture { tab.unfolded.toggle() }
                }
                if tab.unfolded { ScrollView { BrainSettings(desk: desk).padding(.trailing, 10) }.frame(maxHeight: 380) }
            } else {
                small(BrainSettings.about)
                small("第一次开启会用一次 Codex 请求核对它的工具，大约 20 秒。Codex 命令行每次更新后会再核对一次。")
                if desk.keyed || desk.trial != nil { KeyLine(desk: desk) }
            }
        }
    }

    // MARK: Conversation

    private var conversation: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if desk.talk.isEmpty && !busy {
                        small("说一件要做的事，例如“把登录页的表单校验补上”，大脑会\(desk.decides ? "挑一个应用来接手" : "挑一个应用并把任务写好")。也可以问它“现在谁空着”“这周哪个用得最多”。对话只留在内存里，退出 Harness Desk 就没有了。")
                    }
                    ForEach(desk.talk) { turn in row(turn).id(turn.id) }
                    if desk.engineState == .checking {
                        ThinkingLine(text: "正在核对 Codex 的工具，大约 20 秒。每个版本通过一次就行").id("busy")
                    } else if desk.thinking != nil {
                        ThinkingLine(text: desk.progress ?? "大脑在想…", since: desk.thinking).id("busy")
                    }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 22).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .settles(after: desk.talk.last)
            }
            // It opens at its end, and goes there for whatever is new. What becomes of a card moves nothing.
            // A scroll anchor would do this too, but with one the clicks go to other places than those that are seen once the window gets lower.
            .onAppear { reader.scrollTo("end", anchor: .bottom) }
            .onChange(of: desk.talk.last.map { [$0.id: $0.proposals.map { $0.state == .choosing }] }) { _, _ in reader.scrollTo("end", anchor: .bottom) }
            .onChange(of: desk.thinking) { _, _ in reader.scrollTo("end", anchor: .bottom) }
        }
    }

    private func row(_ turn: BrainTurn) -> some View {
        VStack(alignment: turn.mine ? .trailing : .leading, spacing: 7) {
            if let aside = turn.aside { Aside(text: aside).frame(maxWidth: 400, alignment: .leading) }
            if !turn.text.isEmpty {
                Text(turn.mine ? Brain.excerpt(turn.text) { "中间 \($0) 个字没有显示，也没有给模型看" } : turn.text)
                    .font(.system(size: 13)).textSelection(.enabled)
                    .foregroundStyle(turn.failed ? Color.orange : Color.primary)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, turn.mine ? 11 : 0).padding(.vertical, turn.mine ? 7 : 0)
                    .background {
                        if turn.mine { RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.accentColor.opacity(0.16)) }
                    }
                    .frame(maxWidth: 400, alignment: turn.mine ? .trailing : .leading)
            }
            ForEach(turn.proposals) { proposal in
                ProposalCard(desk: desk, proposal: proposal).frame(maxWidth: 400)
            }
        }
        .frame(maxWidth: .infinity, alignment: turn.mine ? .trailing : .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(turn.mine ? "你说" : "大脑说")
    }

    private var composer: some View {
        HStack(alignment: .center, spacing: 8) {
            if !desk.talk.isEmpty {
                Button("清空") { desk.forgetTalk() }.buttonStyle(.link).font(.system(size: 11)).disabled(busy)
                    .help("清空这段对话。它只在内存里")
            }
            TextField("对大脑说…", text: $tab.draft, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...5)
                .focused($typing)
                .onSubmit(send).accessibilityLabel("对大脑说…")
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if desk.thinking != nil {
                Button { desk.unlessSending(desk.stopThinking) } label: {
                    Image(systemName: "stop.circle.fill").font(.system(size: 21)).foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain).help("停止这次请求").accessibilityLabel("停止")
            } else {
                Button { desk.unlessStopping(send) } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 21))
                        .foregroundStyle(ready ? Color.accentColor : Color.secondary.opacity(0.45))
                }
                .buttonStyle(.plain).disabled(!ready).help("发给大脑").accessibilityLabel("发给大脑")
            }
        }
        // Going to a line that holds something selects all of it, and the next letter would take its place.
        // Asked for in the same moment as the end of the conversation it would be forgotten.
        .onAppear { if tab.draft.isEmpty { DispatchQueue.main.async { typing = true } } }
    }

    private func send() {
        guard ready else { return }
        desk.ask(tab.draft)
        tab.draft = ""
        // What comes of it is shown below, where the open settings leave little room.
        tab.unfolded = false
    }
}

/// That there is a key in the Keychain, the way to take it out again, and what
/// came of the last thing done with it. It is there for as long as the key is,
/// whatever is switched off.
struct KeyLine: View {
    @ObservedObject var desk: Desk

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if desk.keyed {
                HStack(spacing: 10) {
                    Text("Gemini 密钥在这台 Mac 的钥匙串里").font(.system(size: 12))
                    if desk.judges, desk.brain {
                        Button("试一下") { desk.tryKey() }.controlSize(.small).disabled(!desk.decides || desk.trial == .running)
                            .help("发一次真实请求：一句自带的示例，连同各应用的名字、分工和其他要求")
                    }
                    Button("删除密钥") { desk.forgetKey() }.buttonStyle(.link).font(.system(size: 11)).disabled(desk.trial == .running)
                }
            }
            switch desk.trial {
            case .running?: ThinkingLine(text: "正在处理…")
            case .passed(let text)?: Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            case .failed(let text)?: Text(text).font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            case nil: EmptyView()
            }
        }
    }
}

/// How the brain works, and the user's say in it.
struct BrainSettings: View {
    @ObservedObject var desk: Desk
    /// The key while it is being typed. It goes to the Keychain and is not kept here.
    @State private var secret = ""
    private var direct: Binding<Bool> { Binding(get: { desk.direct }, set: { desk.setDirect($0) }) }
    private var habits: Binding<String> { Binding(get: { desk.habits }, set: { desk.setHabits($0) }) }
    private var judges: Binding<Bool> { Binding(get: { desk.judges }, set: { desk.setJudges($0) }) }

    static let about = "开启后，你说要做什么，由大脑挑一个应用来接手。大脑运行在这台 Mac 上你自己的 Codex 命令行里，用你的 Codex 登录和额度。你对它说的话，连同列表里各应用的名字、当前状态、额度数字和你写的分工，会经 Codex 发给 OpenAI。各会话里的内容、窗口标题和项目路径不会发，除非你在「待处理」里允许它读清单。大脑能做的只有这几件事：把任务交给列表里的应用，查近 7 天的使用汇总，以及在你允许时读待处理清单。它交出的任务默认先给你看，你点头后才填进那个应用，最后都由你发送。Harness Desk 自己只在一种情况下联网：你在设置里开启了决策模型，并存了密钥。"

    /// What else keeps a task from going over by itself, where the decision model picked the app. Codex's picks are not weighed.
    /// And of limits it only knows while the butler is on.
    private var doubts: String {
        "；由决策模型挑、但它没什么把握的，比如对应用的把握不到 \(Int((Decision.sure * 100).rounded()))%，或者任务就是你的原话、它却看不准那是不是一件普通任务"
            + (desk.butler ? "；由决策模型挑、但最合适的应用额度快用完的" : "")
    }

    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func field<Content: View>(_ content: Content) -> some View {
        content.textFieldStyle(.plain).font(.system(size: 12)).padding(.horizontal, 7).padding(.vertical, 5)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Whoever wants to be rid of this looks for it here, and must not have to scroll.
            VStack(alignment: .leading, spacing: 4) {
                Toggle("选好后直接交过去，不用我再点一次", isOn: direct).toggleStyle(.checkbox).font(.system(size: 12))
                small("选好应用后会立刻切过去并填好任务，仍然由你发送，可能在你打字时切走。一次交多个任务时，只有第一个直接交。照样等你点的有：等它挑的时候又有别的任务交了过去（重新复制上一条也算），或者上一个任务还没交到的；大脑读过待处理清单以后，在同一段对话里写出的\(doubts)。")
            }
            decision
            duties
            VStack(alignment: .leading, spacing: 4) {
                Text("其他要求").font(.system(size: 12))
                TextEditor(text: habits).font(.system(size: 12)).frame(height: 54)
                    .scrollContentBackground(.hidden).padding(5)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityLabel("其他要求")
                small("不属于某一个应用的要求，例如“写文档的事别交给 Codex”。它会随每次请求发出，最多 \(Brain.habitsLimit) 个字。")
            }
            small(Self.about)
            if !desk.butler { small("管家没有开启：大脑看不到各应用的额度和闲置时间。") }
            if !desk.recording {
                small("使用记录没有开启：大脑做过什么不会留下记录。近 7 天的汇总，它只查得到以前开启时记下的部分，没有开启过就是空的。")
            } else {
                small("你每次对大脑说话，它每次选定应用，以及你采纳还是没有采纳，都在使用记录里留一行，只有时间和应用，没有内容。一开始就问你“交给谁？”而你没有交出去的，不记。")
            }
            if desk.spent.requests > 0 {
                small("Harness Desk 这次运行里，大脑开启以来用了 \(desk.spent.requests) 次 Codex 请求：输入 \(desk.spent.input) token（其中 \(desk.spent.cached) 来自缓存），输出 \(desk.spent.output) token。")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onDisappear {
            if !secret.isEmpty { desk.trial = nil }
            secret = ""
        }
        // What was said of a key that would not do is not said of the next one.
        .onChange(of: secret) { _, _ in if case .failed = desk.trial, !desk.keyed { desk.trial = nil } }
        .onChange(of: desk.judges) { _, _ in secret = "" }
    }

    // MARK: The decision model

    private var decision: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("由决策模型挑应用（Google Gemini Decision 2）", isOn: judges).toggleStyle(.checkbox).font(.system(size: 12))
            small("决策模型不写文字，只给每个选项一个概率。开启后，你说的话先发给它：是一件普通的任务，就由它挑应用，不启动 Codex；是提问、要拆成几件、要看各应用现在的情况，或者离开上文看不懂，才交给 Codex。连不上它时，由 Codex 挑；轮到给 Codex 写好的任务挑应用时才连不上，就请你来选。")
            if desk.judges, !desk.keyed {
                HStack(spacing: 8) {
                    field(SecureField("粘贴你的 Gemini API 密钥", text: $secret).onSubmit(keep).accessibilityLabel("Gemini API 密钥"))
                    Button("存进钥匙串", action: keep).controlSize(.small)
                        .disabled(secret.isEmpty || desk.trial == .running)
                }
                HStack(spacing: 8) {
                    small("还没有密钥，现在仍由 Codex 挑。密钥由你自己在 Google AI Studio 里创建。")
                    Button("怎么创建") { NSWorkspace.shared.open(Desk.keyPage) }.buttonStyle(.link).font(.system(size: 11))
                }
            }
            if desk.keyed || desk.trial != nil { KeyLine(desk: desk) }
            if desk.judges {
                small("发给 Google 的有：你说的话或 Codex 据此写出的任务，各应用的名字和厂商，下面写的分工和其他要求，以及这段对话里你最近点头交出的任务，最多 \(Decision.pastKept) 个，每个只取开头 \(Decision.pastLimit) 个字和交给了谁。各应用的状态和额度，Harness Desk 不发，只在这台 Mac 上比较；Codex 写的任务里，有可能带着它拿到的内容：前面聊过的话，各应用的状态和额度，或者近 7 天的汇总。")
                small("按 Google 的条款，密钥没有绑定付费账户时，内容会用来改进它的产品，也可能有人看到。绑定后不会用来改进产品，但仍会保留 55 天，用来查滥用，被标记的内容可能有人看。")
                small("概率是模型自己给的，还没有拿你的选择核对过准不准。")
                if desk.judgeSpend.requests > 0 {
                    small("Harness Desk 这次运行里，大脑开启以来问了它 \(desk.judgeSpend.requests) 次，共 \(desk.judgeSpend.tokens) 个 token。")
                }
            }
        }
    }

    private func keep() {
        guard !secret.isEmpty else { return }
        desk.keepKey(secret) { kept in if kept { secret = "" } }
    }

    // MARK: Who is for what

    private var duties: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("各应用的分工").font(.system(size: 12))
            ForEach(desk.clients) { client in
                HStack(spacing: 7) {
                    Image(nsImage: client.icon).resizable().interpolation(.high).frame(width: 16, height: 16).accessibilityHidden(true)
                    Text(client.label).font(.system(size: 12)).lineLimit(1).frame(width: 118, alignment: .leading)
                    field(TextField("例如：页面和样式", text: Binding(get: { desk.duty(of: client) }, set: { desk.setDuty($0, for: client) }))
                        .accessibilityLabel("\(client.label) 的分工"))
                }
            }
            small(desk.clients.isEmpty ? "列表里还没有应用。先在悬浮球的列表里点「添加应用」。"
                  : desk.clients.allSatisfy { desk.duty(of: $0).isEmpty }
                  ? "还没有写。给每个应用写一句它适合做什么，挑的时候更有依据\(desk.decides ? "，不然决策模型差不多只能按名字猜" : "")。"
                  : "会随每次请求发出，每个最多 \(Decision.dutyLimit) 个字。")
            if let ignored { small(ignored) }
        }
    }

    /// The apps the decision model is not asked about.
    private var ignored: String? {
        let names = desk.decides ? Decision.ignored(desk.candidates()).map(\.name) : []
        return names.isEmpty ? nil : "Harness Desk 不了解 \(names.joined(separator: "、"))。写了分工，\(names.count > 1 ? "它们" : "它")才参与挑选，由你点名也行。"
    }
}
