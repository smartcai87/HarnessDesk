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

/// A task the brain would hand over, with the ways to take it up or turn it
/// down. In the list it is `compact`.
struct ProposalCard: View {
    @ObservedObject var desk: Desk
    let proposal: Proposal
    var compact = false
    private var client: Client? { desk.clients.first { $0.id == proposal.app } }
    private var fills: Bool { client.map { desk.draftLink($0) != nil } ?? false }
    private var others: [Client] { desk.clients.filter { $0.id != proposal.app } }
    private var title: String {
        switch proposal.state {
        case .waiting: return "交给 \(proposal.name)"
        case .handed: return "已交给 \(proposal.name)，由你发送"
        case .dropped: return "没有交给 \(proposal.name)"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 7) {
            HStack(spacing: 6) {
                if let client {
                    Image(nsImage: client.icon).resizable().interpolation(.high).frame(width: 16, height: 16)
                }
                Text(title).font(.system(size: compact ? 11 : 12, weight: .medium)).lineLimit(1)
                    .foregroundStyle(proposal.state == .waiting ? Color.primary : Color.secondary)
                Spacer(minLength: 0)
            }
            Text(proposal.task).font(.system(size: compact ? 11 : 12)).lineLimit(compact ? 3 : 14)
                .foregroundStyle(proposal.state == .dropped ? Color.secondary : Color.primary)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !compact, let why = proposal.why {
                Text(why).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if proposal.state == .waiting {
                HStack(spacing: 8) {
                    Button("交过去") { desk.accept(proposal.id) }.controlSize(.small)
                        .help(fills ? "在 \(proposal.name) 新建会话并填入任务，由你发送" : "复制任务并切到 \(proposal.name)，由你粘贴后发送")
                    if !others.isEmpty {
                        Menu {
                            ForEach(others) { other in Button(other.label) { desk.accept(proposal.id, as: other) } }
                        } label: { Text("改交给").font(.system(size: 11)) }
                        .menuStyle(.borderlessButton).controlSize(.small).fixedSize()
                        .help("把这个任务交给另一个应用")
                    }
                    Spacer(minLength: 2)
                    Button("不用了") { desk.drop(proposal.id) }.buttonStyle(.link).font(.system(size: 11))
                }
            }
        }
        .padding(compact ? 8 : 10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// Under the task line: what the brain is doing, and what it last said.
struct BrainStrip: View {
    @ObservedObject var desk: Desk

    /// Whether there is anything to show.
    static func shows(_ desk: Desk) -> Bool {
        guard desk.brain else { return false }
        return desk.thinking != nil || desk.engineState == .checking || desk.shown != nil
            || (desk.aimsAtBrain && desk.engineState != .ready)
    }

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
                ForEach(turn.proposals.filter { $0.state != .dropped }) { proposal in
                    ProposalCard(desk: desk, proposal: proposal, compact: true)
                }
                if desk.thinking == nil {
                    HStack(spacing: 10) {
                        Spacer(minLength: 0)
                        Button("收起") { desk.showing = nil }.buttonStyle(.link).font(.system(size: 11))
                        Button("完整对话") { desk.openBrain?() }.buttonStyle(.link).font(.system(size: 11))
                    }
                }
            } else if desk.thinking == nil, desk.engineState != .checking, desk.engineState != .ready {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(desk.engineLine).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    Button("查看") { desk.openBrain?() }.buttonStyle(.link).font(.system(size: 11))
                }
            }
        }
        .padding(.horizontal, 17).padding(.bottom, 8)
    }
}

/// Beside the ball while the list is closed: one proposal, to take up or turn down.
struct OfferView: View {
    @ObservedObject var desk: Desk
    let proposal: Proposal
    /// How many more are waiting.
    let more: Int
    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("大脑建议交给 \(proposal.name)").font(.system(size: 12, weight: .medium)).lineLimit(1)
            Text(proposal.task).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("交过去") { desk.accept(proposal.id) }.controlSize(.small)
                Button("不用了") { desk.drop(proposal.id) }.buttonStyle(.link).font(.system(size: 11))
                Spacer(minLength: 2)
                if more > 0 { Text("另有 \(more) 条").font(.system(size: 11)).foregroundStyle(.secondary) }
            }
        }
        .padding(.leading, 12).padding(.trailing, 10).padding(.vertical, 9)
        .accessibilityElement(children: .contain)
        .frame(width: BallPlacement.listWidth - 20, alignment: .leading)
        .background(.thickMaterial, in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.12)))
    }
}

/// The brain's part of the window: its switch, what it runs on, and the whole conversation.
struct BrainView: View {
    @ObservedObject var desk: Desk
    @State private var draft = ""
    @State private var options = false
    @FocusState private var typing: Bool
    private var enabled: Binding<Bool> { Binding(get: { desk.brain }, set: { desk.setBrain($0) }) }
    private var direct: Binding<Bool> { Binding(get: { desk.direct }, set: { desk.setDirect($0) }) }
    private var habits: Binding<String> { Binding(get: { desk.habits }, set: { desk.setHabits($0) }) }
    private var busy: Bool { desk.thinking != nil || desk.engineState == .checking }
    private var ready: Bool { Brain.message(draft) != nil && !busy }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 22).padding(.top, 16).padding(.bottom, 14)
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
                DisclosureGroup(isExpanded: $options) { settings.padding(.top, 8) } label: {
                    Text("设置与说明").font(.system(size: 12))
                }
            } else {
                small(Self.about)
                small("第一次开启会用一次 Codex 请求核对它的工具，大约 20 秒。Codex 命令行每次更新后会再核对一次。")
            }
        }
    }

    static let about = "开启后，你说要做什么，由大脑挑一个应用来接手。大脑运行在这台 Mac 上你自己的 Codex 命令行里，用你的 Codex 登录和额度，Harness Desk 自己不联网、不存密钥。你对它说的话，连同列表里各应用的名字、当前状态和额度数字，会经 Codex 发给 OpenAI。各会话里的内容、窗口标题和项目路径不会发，除非你在「待处理」里允许它读清单。大脑能做的只有这几件事：把任务交给列表里的应用，查近 7 天的使用汇总，以及在你允许时读待处理清单。它交出的任务默认先给你看，你点头后才填进那个应用，最后都由你发送。"

    private var settings: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("选好后直接交过去，不用我再点一次", isOn: direct).toggleStyle(.checkbox).font(.system(size: 12))
                small("大脑选好应用后会立刻切过去并填好任务，仍然由你发送。它回答要十几秒，可能在你打字时切走；一次交多个任务时，只有第一个直接交。")
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("分工偏好").font(.system(size: 12))
                TextEditor(text: habits).font(.system(size: 12)).frame(height: 54)
                    .scrollContentBackground(.hidden).padding(5)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityLabel("分工偏好")
                small("写给大脑的话，例如“前端交给 Claude Code，脚本和重构交给 Codex”。它会随每次请求发出，最多 \(Brain.habitsLimit) 个字。")
            }
            small(Self.about)
            if !desk.butler { small("管家没有开启：大脑看不到各应用的额度和闲置时间。") }
            if !desk.recording {
                small("使用记录没有开启：大脑做过什么不会留下记录。近 7 天的汇总，它只查得到以前开启时记下的部分，没有开启过就是空的。")
            } else {
                small("大脑的每次提问、提议和你的取舍，都在使用记录里留一行，只有时间和应用，没有内容。")
            }
            if desk.spent.requests > 0 {
                small("Harness Desk 这次运行里，大脑开启以来用了 \(desk.spent.requests) 次 Codex 请求：输入 \(desk.spent.input) token（其中 \(desk.spent.cached) 来自缓存），输出 \(desk.spent.output) token。")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Conversation

    private var conversation: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if desk.talk.isEmpty && !busy {
                        small("说一件要做的事，例如“把登录页的表单校验补上”，大脑会挑一个应用并把任务写好。也可以问它“现在谁空着”“这周哪个用得最多”。对话只留在内存里，退出 Harness Desk 就没有了。")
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
            }
            .onChange(of: desk.talk) { _, _ in reader.scrollTo("end", anchor: .bottom) }
            .onChange(of: desk.thinking) { _, _ in reader.scrollTo("end", anchor: .bottom) }
        }
    }

    private func row(_ turn: BrainTurn) -> some View {
        VStack(alignment: turn.mine ? .trailing : .leading, spacing: 7) {
            if !turn.text.isEmpty {
                Text(turn.text).font(.system(size: 13)).textSelection(.enabled)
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
            TextField("对大脑说…", text: $draft, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...5)
                .focused($typing)
                .onSubmit(send)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            if desk.thinking != nil {
                Button { desk.stopThinking() } label: {
                    Image(systemName: "stop.circle.fill").font(.system(size: 21)).foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain).help("停止这次请求").accessibilityLabel("停止")
            } else {
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 21))
                        .foregroundStyle(ready ? Color.accentColor : Color.secondary.opacity(0.45))
                }
                .buttonStyle(.plain).disabled(!ready).help("发给大脑").accessibilityLabel("发给大脑")
            }
        }
        .onAppear { typing = true }
    }

    private func send() {
        guard ready else { return }
        desk.ask(draft)
        draft = ""
    }
}
