import SwiftUI
import HarnessCore

extension Pending {
    /// Red for what stands still until the user acts on a result, the colours of
    /// the dots for requests, and nothing loud for the rest.
    func tint(_ scheme: ColorScheme) -> Color {
        switch kind {
        case .approval: return Activity.approval.foreground(scheme)
        case .question: return Activity.question.foreground(scheme)
        case .result:
            switch weight {
            case .needsYou: return Activity.result.foreground(scheme)
            case .look: return .primary
            case .done: return .secondary
            }
        }
    }
}

/// One waiting session in full: whose it is, what it is, what was read about
/// it, and what can be done from here.
struct PendingRow: View {
    @ObservedObject var desk: Desk
    let item: Pending
    let now: Date
    @Environment(\.colorScheme) private var scheme

    private var place: String? { item.brief?.folder ?? item.ask.flatMap { Brief.folderName($0.folder) } }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let client = desk.client(of: item) {
                Image(nsImage: client.icon).resizable().interpolation(.high).frame(width: 26, height: 26)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(desk.title(of: item)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(Inbox.ago(item.since, now: now)).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.state).font(.system(size: 12, weight: .medium)).foregroundStyle(item.tint(scheme))
                    if let place { Text("· " + place).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                }
                if let detail = item.detail {
                    Text(detail).font(.system(size: 12)).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                actions.padding(.top, 2)
                if let reason = desk.unruled(item) {
                    Text(reason)
                        .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var actions: some View {
        let choices = desk.rules(for: item)
        return HStack(spacing: 10) {
            Button("去处理") { desk.open(item) }.controlSize(.small).help(desk.hint(item))
            if item.kind == .result, !item.session.isEmpty {
                Button("标为已读") { desk.settle(item) }.controlSize(.small)
            }
            if !choices.isEmpty {
                Menu {
                    ForEach(choices) { rule in Button(rule.line) { desk.add(rule) } }
                } label: {
                    Text("以后自动允许").font(.system(size: 11))
                }
                .menuStyle(.borderlessButton).controlSize(.small).fixedSize()
                .help("加一条规则。眼前这一次仍要你在应用里批准")
            }
        }
    }
}

/// The first few things that wait, in the list beside the ball. A click on one
/// leads to it, and the link opens the whole list.
struct InboxStrip: View {
    @ObservedObject var desk: Desk
    @Environment(\.colorScheme) private var scheme
    static let shown = 3

    static func shows(_ desk: Desk) -> Bool { desk.inbox && !desk.pending.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("待处理").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button(desk.pending.count > Self.shown ? "全部 \(desk.pending.count) 条" : "查看") { desk.openInbox?() }
                    .buttonStyle(.link).font(.system(size: 11)).help("打开待处理清单")
            }
            ForEach(desk.pending.prefix(Self.shown)) { item in
                Button { desk.open(item) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(item.state).font(.system(size: 11, weight: .medium)).foregroundStyle(item.tint(scheme))
                                .fixedSize()
                            Text(desk.title(of: item)).font(.system(size: 11)).lineLimit(1)
                        }
                        if let detail = item.detail {
                            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(desk.hint(item))
            }
        }
        .padding(.horizontal, 17).padding(.bottom, 9)
    }
}

/// The waiting list's part of the window: everything that waits, what was
/// filed without the user, and the rules that may answer a request.
struct InboxView: View {
    @ObservedObject var desk: Desk
    private var enabled: Binding<Bool> { Binding(get: { desk.inbox }, set: { desk.setInbox($0) }) }
    private var tidies: Binding<Bool> { Binding(get: { desk.tidies }, set: { desk.setTidies($0) }) }
    private var reads: Binding<Bool> { Binding(get: { desk.brainReads }, set: { desk.setBrainReads($0) }) }
    private var allows: Binding<Bool> {
        Binding(get: { desk.book.allows }, set: { on in
            // Asked from the run loop, as a menu action is: the dialog must not hold up the main queue.
            if on { RunLoop.main.perform { MainActor.assumeIsolated { desk.askToAllow() } } } else { desk.setAllows(false) }
        })
    }
    /// Whether the whole record is shown, not only its newest six entries.
    @State private var showsAll = false

    var body: some View {
        // Every line says how long ago.
        TimelineView(.periodic(from: .now, by: 60)) { moment in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    if desk.inbox {
                        waiting(moment.date)
                        filing(moment.date)
                        leave(moment.date)
                        if desk.brain { reading }
                    }
                }
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 480, idealWidth: 540, minHeight: 360, idealHeight: 640)
    }

    private func title(_ text: String) -> some View { Text(text).font(.system(size: 15, weight: .semibold)) }
    private func small(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: enabled) { Text("待处理").font(.system(size: 17, weight: .semibold)) }
                .toggleStyle(.switch)
            small(Self.about)
        }
    }

    static let about = "开启后，Harness Desk 把各应用里等你的会话列在一起：等授权的、在提问的、有新结果的。为了说清每一条是什么，它会读这些应用写在这台 Mac 上的会话名、所在文件夹，以及应用对刚结束那一轮的小结，或者回复的开头和它是不是以问号结尾。读到的只放在内存里，不写进磁盘。除非你允许大脑读这份清单，否则不会发到任何地方。"

    // MARK: What waits

    private func waiting(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            title(desk.pending.isEmpty ? "等你处理" : "等你处理 · \(desk.pending.count)")
            card {
                ForEach(Array(desk.pending.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider().padding(.leading, 14) }
                    PendingRow(desk: desk, item: item, now: now).padding(14)
                }
                if desk.pending.isEmpty { small("现在没有等你处理的事。").padding(14) }
            }
            small("正在前台的应用不列在这里。Claude Code 自己会写每一轮是完成了、等你过目还是卡住了；Codex 读得到回复的开头，以及它是不是以问号结尾；DeepSeek Harness 只读得到回复的开头，Antigravity 只读得到会话名。授权请求的内容要先为那个应用开启「增强提醒」才看得到。")
        }
    }

    // MARK: What was filed

    private func filing(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            title("不用你管的结果")
            Toggle("应用自己说已经完成、没有要你做的，直接标为已读", isOn: tidies)
                .toggleStyle(.checkbox).font(.system(size: 12))
            small("只认应用自己写下的结论，目前只有 Claude Code 会写。别的应用的结果，以及任何看着像在等你回话的，都照常提醒。Harness Desk 不自己判断一个结果要不要紧。")
            if !desk.tidied.isEmpty {
                card {
                    ForEach(Array(desk.tidied.prefix(8).enumerated()), id: \.element.id) { index, entry in
                        if index > 0 { Divider().padding(.leading, 14) }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(desk.title(of: entry.item)).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                Spacer(minLength: 4)
                                small(Inbox.ago(entry.at, now: now) + "收起")
                            }
                            if let detail = entry.item.detail { small(detail) }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                    }
                }
                small("这里只记到 Harness Desk 退出为止。")
            }
        }
    }

    // MARK: The rules

    private func leave(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            title("自动允许")
            if desk.canAllow {
                Toggle("符合下面规则的授权请求，直接允许，不再弹窗", isOn: allows)
                    .toggleStyle(.checkbox).font(.system(size: 12))
                small(Self.leaveAbout)
                card {
                    ForEach(Array(desk.book.rules.enumerated()), id: \.element.id) { index, rule in
                        if index > 0 { Divider().padding(.leading, 14) }
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(rule.line).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                                small(desk.name(of: rule.client) + (rule.folder.map { " · " + ($0 as NSString).abbreviatingWithTildeInPath } ?? "")
                                      + " · " + Wording.moment(rule.made, now: now) + " 添加")
                            }
                            Spacer(minLength: 8)
                            Button("删除") { desk.removeRule(rule.id) }.buttonStyle(.link).font(.system(size: 12))
                        }
                        .padding(.horizontal, 14).padding(.vertical, 9)
                    }
                    if desk.book.rules.isEmpty {
                        small("还没有规则。有授权请求在等你时，在上面那一条里选「以后自动允许」来添加。").padding(14)
                    }
                }
                record(now)
            } else {
                small("列表里没有能通过钩子回答授权请求的应用。目前只有 Claude Code 和 Codex 可以。")
            }
        }
    }

    static let leaveAbout = "先要在右键菜单里为那个应用开启「增强提醒」。规则只能从一条正在等你的请求生成，并且限定在它所在的项目文件夹里，同一客户端在那里的终端会话也算在内。可以是整条命令一字不差；可以是以头两个词开头的简单命令，只给构建、测试、检查、格式化和 git add 用，命令里不能有引号、分号、管道、重定向这类符号；也可以是某一个工具，涉及文件时不含 .git、.claude 这类决定工具怎么运行的。符合规则的请求不再问你，每一次都记在下面。不符合的照常弹窗。按 Claude Code 的文档，它自己的拒绝规则仍然优先。Harness Desk 没开着时什么都不放行。放行的命令会直接运行，Codex 的多半还是在沙箱外。以某两个词开头的规则管不了那个程序拿到其余参数后做什么，拿不准就只用整条命令。"

    @ViewBuilder
    private func record(_ now: Date) -> some View {
        if !desk.handled.isEmpty {
            HStack {
                Text("放行记录").font(.system(size: 12, weight: .medium))
                Spacer()
                Button("清空") { desk.eraseHandled() }.buttonStyle(.link).font(.system(size: 12))
            }
            .padding(.top, 4)
            card {
                let shown = showsAll ? desk.handled : Array(desk.handled.prefix(6))
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Divider().padding(.leading, 14) }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(entry.ask.line).font(.system(size: 12)).lineLimit(2).textSelection(.enabled)
                            Spacer(minLength: 4)
                            small(Wording.moment(entry.at, now: now))
                        }
                        small(desk.name(of: entry.app) + " · " + ((entry.ask.folder as NSString).abbreviatingWithTildeInPath) + " · 依据：" + entry.rule)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                }
            }
            if desk.handled.count > 6 {
                Button(showsAll ? "只看最近 6 条" : "全部 \(desk.handled.count) 条") { showsAll.toggle() }
                    .buttonStyle(.link).font(.system(size: 12))
            }
            small("记录存在这台 Mac 上，只有你能读，保留 \(Int(HandledLog.retention / 86400)) 天，最多 \(HandledLog.keep) 条。")
        }
    }

    // MARK: The brain

    private var reading: some View {
        VStack(alignment: .leading, spacing: 10) {
            title("大脑")
            Toggle("允许大脑读这份清单", isOn: reads).toggleStyle(.checkbox).font(.system(size: 12))
            small("开启后，你问大脑“现在有什么要我处理”这类问题时，它可以读到上面这份清单里每一条显示的内容：会话名、文件夹名、各应用写的小结，以及等授权的那条命令或文件名。这些文字会随那次请求经你的 Codex 命令行发给 OpenAI。在一次回答里，它读过清单之后再派的活一律等你点头，哪怕开了“直接交过去”。")
        }
    }
}
