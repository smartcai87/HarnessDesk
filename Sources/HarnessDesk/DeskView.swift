import SwiftUI
import HarnessCore

private let blue = Color(red:0.14,green:0.39,blue:0.95)

enum Brand {
    /// Shared by the ball and the menu bar icon.
    static let symbol = "circle.hexagongrid.fill"
    static let brain = "brain.head.profile"
}

private struct RowStyle: ButtonStyle {
    var selected = false
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .background {
                RoundedRectangle(cornerRadius:11,style:.continuous)
                    .fill(selected ? blue.opacity(0.14) : Color.primary.opacity(hovering ? 0.06 : 0))
            }
            .opacity(configuration.isPressed ? 0.6 : 1)
            .onHover { hovering = $0 }
    }
}

private struct AppRow: View {
    @ObservedObject var desk: Desk
    @Environment(\.colorScheme) private var scheme
    let client: Client
    let index: Int
    private var lifted: Bool { desk.drag?.source == index }
    private func activate() {
        if !desk.editing { desk.show(client) }
    }

    var report: Report? { client.source.flatMap { desk.reports[$0] } }
    var subtitle: String {
        if desk.focusedID == client.id { return "当前应用" }
        if desk.opening == client.id { return "正在打开…" }
        if let kind = report?.activity {
            return (kind == .result ? client.source?.adapter.resultLabel : nil) ?? kind.label
        }
        if report?.available == false { return "状态暂不可用" }
        if desk.running.contains(client.id) { return desk.restLine(client) ?? "已打开" }
        return desk.butler && desk.retired.contains(client.id) ? "闲置后已退出" : "未打开"
    }
    /// The butler's figures for the tooltip.
    private var figures: [String?] { [desk.quotaDetails(client), desk.memoryLine(client)] }

    var body: some View {
        HStack(spacing:2) {
            Button(action: activate) {
                HStack(spacing:10) {
                    Image(nsImage:client.icon).resizable().interpolation(.high).frame(width:36,height:36)
                    VStack(alignment:.leading,spacing:3) {
                        Text(client.name).font(.system(size:13,weight:.medium)).lineLimit(1).minimumScaleFactor(0.85)
                        HStack(spacing:6) {
                            Text(desk.editing ? (client.source == nil ? "仅切换" : "支持回合提醒") : subtitle)
                                .font(.system(size:11)).lineLimit(1)
                                .foregroundStyle(desk.editing ? Color.secondary : (report?.activity?.foreground(scheme) ?? .secondary))
                            if !desk.editing, let quota = desk.quotaBrief(client) {
                                Spacer(minLength:2)
                                Text(quota.text).font(.system(size:11)).monospacedDigit().lineLimit(1)
                                    .foregroundStyle(quota.level.foreground(scheme)).layoutPriority(1)
                                    .accessibilityLabel("额度已用 " + quota.text)
                            }
                        }
                    }
                    Spacer(minLength:0)
                    if !desk.editing, let report, let kind = report.activity {
                        ActivityIndicator(kind: kind, count: report.number(kind))
                    }
                }
                .padding(.horizontal,9).frame(height: SidebarDrag.height)
            }
            .buttonStyle(RowStyle(selected:desk.focusedID == client.id))
            .overlay { RowPress(desk: desk, id: client.id, click: activate) }
            .help(([report?.details] + figures + ["长按拖动排序", hint]).compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
            .contextMenu {
                Button("切换到此应用") { desk.show(client) }
                if desk.access && desk.running.contains(client.id) {
                    Button("选择窗口…") { DispatchQueue.main.async { desk.chooseWindow(of: client) } }
                }
                if report?.count ?? 0 > 0 { Button("标为已读") { desk.read(client) } }
                if desk.butler && desk.running.contains(client.id) { Button("退出此应用") { desk.quit(client) } }
                Divider()
                Button("从列表移除") { desk.remove(client) }
            }
            if desk.editing {
                Button { desk.remove(client) } label: {
                    Image(systemName:"minus.circle.fill").foregroundStyle(.red).font(.title3)
                }.buttonStyle(.plain).help("移除，不退出应用")
            }
        }
        .background {
            if lifted {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .overlay(RoundedRectangle(cornerRadius: 11).stroke(blue.opacity(0.65)))
                    .shadow(color: .black.opacity(0.17), radius: 6, y: 3)
            }
        }
        .offset(y: desk.drag?.offset(for: index) ?? 0)
        .animation(lifted ? nil : .easeOut(duration: 0.14), value: desk.drag?.destination)
        .zIndex(lifted ? 1 : 0)
    }
    var hint: String { client.source?.adapter.coverage ?? "只能切换，没有接入任务提醒" }
}

/// The task line. With the brain on, what is typed can go to the brain, which
/// picks the app. Otherwise the user picks the app. Either way Harness Desk
/// hands the task over without sending it.
private struct DispatchRow: View {
    @ObservedObject var desk: Desk
    let target: Client
    @FocusState private var typing: Bool
    private var toBrain: Bool { desk.aimsAtBrain }
    private var busy: Bool { desk.thinking != nil || desk.engineState == .checking }
    private var ready: Bool { toBrain ? Brain.message(desk.task) != nil && !busy : Handoff.task(desk.task) != nil }
    /// Whether the app's own link takes the task, which goes over without the blank space around it.
    private func fills(_ client: Client) -> Bool { Handoff(Handoff.task(desk.task) ?? "", link: desk.draftLink(client)) != .paste }
    private var choice: Binding<String> {
        Binding(get: { toBrain ? Desk.brainTarget : target.id }, set: { id in
            if id == Desk.brainTarget { desk.aimAtBrain() } else { desk.clients.first { $0.id == id }.map(desk.aim(at:)) }
        })
    }
    /// A menu shows its picture at the picture's own size.
    private var icon: NSImage {
        let copy = target.icon.copy() as? NSImage ?? target.icon
        copy.size = CGSize(width: 20, height: 20)
        return copy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 6) {
                Menu {
                    Picker("交给", selection: choice) {
                        if desk.brain { Text("大脑 · 由它挑应用").tag(Desk.brainTarget) }
                        ForEach(desk.clients) { client in
                            Text(client.label + (fills(client) ? " · 填入新会话" : " · 复制后粘贴")
                                 + (desk.quotaBrief(client).map { " · " + $0.text } ?? "")).tag(client.id)
                        }
                    }.pickerStyle(.inline).labelsHidden()
                } label: {
                    if toBrain {
                        Image(systemName: Brand.brain).font(.system(size: 15, weight: .medium)).foregroundStyle(blue)
                            .frame(width: 20, height: 20)
                    } else { Image(nsImage: icon) }
                }
                .menuStyle(.borderlessButton).menuIndicator(.visible).fixedSize()
                .help("选择把任务交给谁")
                .accessibilityLabel(toBrain ? "交给大脑" : "交给 " + target.label)
                TextField(toBrain ? "告诉大脑要做什么…" : "交给 \(target.label)…", text: $desk.task, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...4)
                    .focused($typing)
                    .onSubmit { desk.submit() }
                    .accessibilityLabel(toBrain ? "告诉大脑要做什么…" : "交给 \(target.label)…")
                if toBrain && desk.thinking != nil {
                    Button { desk.unlessSending(desk.stopThinking) } label: {
                        Image(systemName: "stop.circle.fill").font(.system(size: 19)).foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.plain).help("停止这次请求").accessibilityLabel("停止")
                } else {
                    Button { if toBrain { desk.unlessStopping(desk.submit) } else { desk.submit() } } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 19))
                            .foregroundStyle(ready ? blue : Color.secondary.opacity(0.45))
                    }
                    .buttonStyle(.plain).disabled(!ready)
                    .help(toBrain ? "发给大脑，由它挑一个应用" : fills(target) ? "在 \(target.label) 新建会话并填入任务，由你发送"
                          : "复制任务并切到 \(target.label)，由你粘贴后发送")
                    .accessibilityLabel(toBrain ? "发给大脑" : fills(target) ? "填入新会话" : "复制并切换")
                }
            }
            .padding(.leading,7).padding(.trailing,8).padding(.vertical,7)
            .background(RoundedRectangle(cornerRadius:11,style:.continuous).fill(Color.primary.opacity(0.06)))
            if !ready, let handed = desk.handed {
                HStack(spacing: 6) {
                    Text(handed.pasted ? "上一条已复制，待粘贴到 \(handed.name)" : "上一条已填入 \(handed.name) 的新会话")
                        .font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
                    Spacer(minLength: 2)
                    Button("复制") { desk.copyHanded() }
                        .buttonStyle(.link).font(.system(size:11))
                        .help("新会话里没有出现这条任务时，复制后手动粘贴")
                }.padding(.horizontal,9)
            }
        }
        .padding(.horizontal,8).padding(.bottom,8)
        .onAppear { typing = true }
        .onChange(of: desk.expanded) { _, open in if open { typing = true } }
    }
}

extension Quota.Window.Level {
    func foreground(_ scheme: ColorScheme) -> Color {
        switch self {
        case .fine: return .secondary
        case .tight: return Activity.approval.foreground(scheme)
        case .critical: return Activity.result.foreground(scheme)
        }
    }
}

/// The butler's one line under the task row: an app about to be quit, a limit
/// worth a word, or apps that have rested long. A click opens its window.
private struct ButlerStrip: View {
    @ObservedObject var desk: Desk
    let line: ButlerLine

    private var text: String {
        switch line {
        case .closing(let closing): return desk.closingText(closing)
        case .advice(let text, let more): return more > 0 ? text + "（另有 \(more) 条）" : text
        case .resting(let text, _): return text
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button { desk.openButler?() } label: {
                Text(text).font(.system(size:11)).foregroundStyle(.secondary).lineLimit(3)
                    .multilineTextAlignment(.leading).fixedSize(horizontal:false,vertical:true)
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("打开管家")
            switch line {
            case .closing(let closing):
                Button("先不退") { desk.keep(closing.id) }.buttonStyle(.link).font(.system(size:11))
                    .help("这次不退出，重新开始计时")
            case .resting(_, let id?):
                Button("退出") { desk.clients.first { $0.id == id }.map(desk.quit) }.buttonStyle(.link).font(.system(size:11))
                    .help("像它自己的“退出”一样请它退出")
            default:
                Button("查看") { desk.openButler?() }.buttonStyle(.link).font(.system(size:11))
            }
        }
        .padding(.horizontal,17).padding(.bottom,8)
    }
}

/// Gives a notice beside the ball the width of what it says, up to that of the
/// list, and the height it needs at that width. The panel asks for a size without
/// offering one, and `frame(maxWidth:)` would answer with the height of the text
/// on a single line: the lines it then breaks into were cut off above and below.
struct NoticeLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let free = content.sizeThatFits(.unspecified), width = BallPlacement.listWidth
        guard free.width > width else { return free }
        return CGSize(width: width, height: content.sizeThatFits(ProposedViewSize(width: width, height: nil)).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Says that an app is about to be quit, beside the ball, with a way to stop it.
struct ClosingView: View {
    @ObservedObject var desk: Desk
    let closing: Closing
    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var body: some View {
        NoticeLayout {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(closing.name) 已闲置 \(Wording.span(closing.quiet))").font(.system(size:12)).lineLimit(2)
                        .fixedSize(horizontal:false,vertical:true)
                    Text("\(Wording.time(closing.at)) 退出").font(.system(size:11)).foregroundStyle(.secondary)
                }
                Button("先不退") { desk.keep(closing.id) }.controlSize(.small)
                    .help("这次不退出，重新开始计时")
            }
            .padding(.leading,12).padding(.trailing,10).padding(.vertical,8)
            .accessibilityElement(children: .contain)
        }
        .background(.thickMaterial, in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.12)))
    }
}

/// A few words beside the ball that go away by themselves, on three lines at most.
/// About a waiting item they are a button that leads to it.
struct BubbleView: View {
    let note: Note
    var hint = ""
    var open: (Pending) -> Void = { _ in }
    /// Clicked. The note stays up for a moment and takes no second click.
    @State private var taken = false
    private let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

    var body: some View {
        NoticeLayout {
            if let item = note.item {
                Button {
                    taken = true
                    open(item)
                } label: {
                    HStack(spacing: 8) {
                        // Lines that break early leave a gap on their right. The arrow stays at the edge.
                        words.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.leading,12).padding(.trailing,10).padding(.vertical,9).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(taken).help(hint)
            } else {
                words.padding(.horizontal,12).padding(.vertical,9)
            }
        }
        .background(.thickMaterial, in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.12)))
    }

    private var words: some View {
        Text(note.text).font(.system(size:12)).lineLimit(3).fixedSize(horizontal:false,vertical:true)
    }
}

/// The list that opens beside the ball. Its height follows its rows, and it
/// scrolls when the display is too short for all of them.
struct ListView: View {
    @ObservedObject var desk: Desk
    private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    private var adding: Bool { desk.editing || desk.clients.isEmpty }
    /// Three apps stay in view on a low display, however much there is above them.
    private static let fewRows = 3 * SidebarDrag.height + 2 * SidebarDrag.spacing
    private var rowsHeight: CGFloat {
        let rows = CGFloat(desk.clients.count)
        let apps = rows * SidebarDrag.height + max(rows - 1, 0) * SidebarDrag.spacing
        return adding ? apps + (rows > 0 ? SidebarDrag.spacing : 0) + 42 : apps
    }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text(desk.drag == nil ? (desk.editing ? "长按拖动排序" : "Harness Desk") : "松手放置 · Esc 取消")
                    .font(.system(size:13,weight:.semibold))
                    .foregroundStyle(desk.editing || desk.drag != nil ? Color.secondary : Color.primary)
                Spacer()
                Button(desk.editing ? "完成" : "管理") { desk.editing.toggle() }
                    .buttonStyle(.plain).foregroundStyle(desk.editing ? blue : Color.secondary)
                    .font(.system(size:12))
            }
            .padding(.horizontal,17).frame(height:42)
            // These two are asked first how much room they need, the longer text that is being typed before the cards.
            // Otherwise the cards are cut while the rows below have some to spare.
            if let target = desk.target { DispatchRow(desk: desk, target: target).layoutPriority(2) }
            // Whatever the brain says moves all of this.
            Group {
                if BrainStrip.shows(desk) { BrainStrip(desk: desk).layoutPriority(1) }
                if let line = desk.butlerLine() { ButlerStrip(desk: desk, line: line) }
                if InboxStrip.shows(desk) { InboxStrip(desk: desk) }
                ScrollView {
                    VStack(spacing: SidebarDrag.spacing) {
                        ForEach(Array(desk.clients.enumerated()), id: \.element.id) { index, client in
                            AppRow(desk: desk, client: client, index: index)
                        }
                        if adding {
                            Button { desk.add() } label: {
                                HStack(spacing:12) {
                                    Image(systemName:"plus").font(.system(size:15,weight:.medium)).frame(width:32)
                                    Text("添加应用")
                                    Spacer()
                                }.foregroundStyle(.secondary).padding(.horizontal,11).frame(height:42)
                            }
                            .buttonStyle(RowStyle())
                        }
                    }.padding(.horizontal,8)
                }
                .frame(minHeight: min(rowsHeight, Self.fewRows), idealHeight: rowsHeight, maxHeight: rowsHeight)
                footer
            }
            .settles(after: desk.shown)
        }
        .frame(width: BallPlacement.listWidth)
        // Where even that does not fit, the bottom is cut off and not the top.
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
        .background(.thickMaterial, in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false))
        .clipShape(shape)
        .tint(blue)
        .onExitCommand { desk.expanded = false }
    }

    private var footer: some View {
        let summary = desk.summary
        let quiet = desk.notice == nil && summary.activity == nil && desk.access
        return VStack(alignment:.leading,spacing:10) {
            if let message = desk.notice {
                Text(message).foregroundStyle(.orange).font(.system(size:12)).lineLimit(3)
                    .fixedSize(horizontal:false,vertical:true)
            }
            if let kind = summary.activity {
                HStack(spacing: 6) {
                    ActivityIndicator(kind: kind, count: summary.number(kind))
                    Text(kind == .result ? "待查看" : kind.label).font(.system(size:12))
                    Spacer(minLength: 2)
                    if summary.count > 0 {
                        Button(kind == .result ? "全部已读" : "清除 \(summary.count) 条未读") { desk.read() }
                            .buttonStyle(.link).font(.system(size:12))
                            .help("只清除已结束的回合，不处理授权和问题")
                    }
                }.help(summary.details)
            }
            if !desk.access {
                Button { desk.settings() } label: {
                    HStack(spacing:8) {
                        Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange)
                        Text("开启辅助功能").font(.system(size:12))
                        Spacer()
                        Image(systemName:"arrow.up.right").font(.system(size:10)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("用于识别后台的授权和提问按钮，并恢复最小化的窗口。不开启也能切换应用。")
            }
        }
        .padding(.horizontal,17).padding(.top,quiet ? 0 : 9).padding(.bottom,quiet ? 8 : 13)
    }
}

/// The collapsed app: one disc that carries the most urgent background state.
struct BallView: View {
    @ObservedObject var desk: Desk
    var handle: BallHandle

    var body: some View {
        let summary = desk.summary
        var handle = handle
        handle.details = summary.details
        return ZStack(alignment:.topTrailing) {
            Circle().fill(.thickMaterial)
                .overlay(Circle().strokeBorder(.primary.opacity(0.14)))
                .overlay {
                    Image(systemName: Brand.symbol).font(.system(size:19,weight:.medium)).foregroundStyle(blue)
                }
                .frame(width: BallPlacement.disc, height: BallPlacement.disc)
                .padding(BallPlacement.inset)
            if let kind = summary.activity {
                ActivityIndicator(kind: kind, count: summary.number(kind))
                    .padding(.horizontal,2)
                    .background(Color(nsColor:.windowBackgroundColor), in: Capsule())
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.12)))
                    // Sit on the rim of the disc instead of in the corner of its square.
                    .padding(.top,5).padding(.trailing,3)
            }
        }
        .frame(width: BallPlacement.ball.width, height: BallPlacement.ball.height)
        .overlay { handle }
    }
}
