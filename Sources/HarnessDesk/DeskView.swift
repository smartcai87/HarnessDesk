import SwiftUI
import HarnessCore

private let blue = Color(red:0.14,green:0.39,blue:0.95)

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
        if let kind = report?.activity {
            return kind == .result && client.source == .antigravity ? "已回到空闲" : kind.label
        }
        if desk.selected == client.id { return desk.opening ? "正在打开…" : "已选中" }
        if report?.available == false { return "状态暂不可用" }
        return desk.running.contains(client.id) ? "已打开" : "未打开"
    }

    var body: some View {
        HStack(spacing:2) {
            Button(action: activate) {
                HStack(spacing:10) {
                    Image(nsImage:client.icon).resizable().interpolation(.high).frame(width:36,height:36)
                    VStack(alignment:.leading,spacing:3) {
                        Text(client.name).font(.system(size:13,weight:.medium)).lineLimit(1).minimumScaleFactor(0.85)
                        Text(desk.editing ? (client.source == nil ? "仅切换窗口" : "支持回合提醒") : subtitle)
                            .font(.system(size:11))
                            .foregroundStyle(desk.editing ? Color.secondary : (report?.activity?.foreground(scheme) ?? .secondary))
                    }
                    Spacer(minLength:0)
                    if !desk.editing, let report, let kind = report.activity {
                        ActivityIndicator(kind: kind, count: report.number(kind))
                    }
                }
                .padding(.horizontal,9).frame(height: SidebarDrag.height)
            }
            .buttonStyle(RowStyle(selected:desk.selected == client.id))
            .overlay { RowPress(desk: desk, id: client.id, click: activate) }
            .help([report?.details, "长按拖动排序", hint].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
            .contextMenu {
                Button("切换到此应用") { desk.show(client) }
                if report?.count ?? 0 > 0 { Button("标为已读") { desk.read(client) } }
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
    var hint: String {
        guard let source = client.source else { return "仅切换窗口，没有接入任务提醒" }
        switch source {
        case .antigravity: return "主会话及子任务回到空闲时提醒，不能判断执行是否成功"
        case .claude: return "仅限 Claude 桌面端的 Code 会话"
        case .codex: return "仅限本机 Codex 桌面端的主会话"
        case .deepSeek: return "本机会话结束且已有回答时提醒"
        }
    }
}

struct DeskView: View {
    @ObservedObject var desk: Desk
    @Environment(\.colorScheme) var scheme
    private var surface: Color {
        scheme == .dark ? Color(white:0.115) : Color(red:0.986,green:0.989,blue:0.998)
    }
    var body: some View {
        HStack(spacing:0) {
            sidebar.frame(width:Layout.sidebar).background(.regularMaterial)
            VStack(spacing:0) {
                header.frame(height:Layout.header)
                ZStack {
                    if desk.opening {
                        ProgressView("正在打开 \(desk.current?.name ?? "")…")
                    } else if !desk.placed {
                        welcome
                    } else if desk.current?.id != "dev.smart.Orbit" {
                        VStack(spacing:16) {
                            Text(desk.current?.name ?? "").font(.title2.weight(.medium))
                            Button("显示窗口") { desk.resume() }.controlSize(.large)
                        }
                    }
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .background(surface)
                .clipShape(RoundedRectangle(cornerRadius:15))
                .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(.primary.opacity(0.065)))
                .padding([.bottom,.horizontal],Layout.gap)
            }
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            .background(Color(nsColor:.windowBackgroundColor))
        }
        .ignoresSafeArea()
        .tint(blue)
    }

    private var sidebar: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:5) {
                Spacer()
                Text("Harness Desk").font(.system(size:15,weight:.semibold))
                Spacer().frame(width:12)
            }.frame(height:Layout.header)
            HStack {
                Text(desk.drag == nil ? (desk.editing ? "长按拖动排序" : "应用") : "松手放置 · Esc 取消").font(.system(size:12,weight:.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button(desk.editing ? "完成" : "管理") {
                    if !desk.editing && desk.selected != nil { desk.release() }
                    desk.editing.toggle()
                }.buttonStyle(.plain).foregroundStyle(desk.editing ? blue : Color.secondary)
                    .font(.system(size:12))
            }
            .padding(.horizontal,19).padding(.top,11).padding(.bottom,9)
            ScrollView {
                VStack(spacing: SidebarDrag.spacing) {
                    ForEach(Array(desk.clients.enumerated()), id: \.element.id) { index, client in
                        AppRow(desk: desk, client: client, index: index)
                    }
                    Button { desk.add() } label: {
                        HStack(spacing:12) {
                            Image(systemName:"plus").font(.system(size:15,weight:.medium)).frame(width:32)
                            Text("添加应用")
                            Spacer()
                        }.foregroundStyle(.secondary).padding(.horizontal,11).frame(height:42)
                    }
                    .buttonStyle(RowStyle())
                }.padding(.horizontal,10)
            }
            Spacer(minLength:8)
            VStack(spacing:14) {
                let summary = desk.summary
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
                Divider()
                Button { desk.settings() } label: {
                    HStack(spacing:8) {
                        Image(systemName:desk.access ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(desk.access ? Color.green : .orange)
                        Text(desk.access ? "辅助功能已开启" : "开启辅助功能").font(.system(size:12))
                        Spacer()
                        Image(systemName:"arrow.up.right").font(.system(size:10)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开系统设置中的辅助功能")
            }.padding(.horizontal,19).padding(.bottom,21)
        }
    }

    private var header: some View {
        HStack(spacing:12) {
            Image(systemName:"rectangle.split.2x1").foregroundStyle(.secondary)
            Text(desk.current?.name ?? "工作台").font(.system(size:14,weight:.semibold)).lineLimit(1)
            if desk.windowChoices.count > 1 {
                Menu {
                    ForEach(Array(desk.windowChoices.enumerated()),id:\.offset) { n, win in
                        Button {
                            if let client = desk.current { desk.show(client,window:win) }
                        } label: {
                            let title = win.title
                            Label(title.isEmpty ? "窗口 \(n + 1)" : String(title.prefix(65)),
                                  systemImage:desk.selectedWindow == win.id ? "checkmark" : "macwindow")
                        }
                    }
                } label: { Text("\(desk.windowChoices.count) 个窗口") }
                .fixedSize()
            }
            Spacer(minLength:4)
            if let message = desk.notice {
                Text(message).foregroundStyle(.orange).font(.callout).lineLimit(1).help(message)
            }
            if let current = desk.current {
                if desk.access {
                    Button { desk.show(current) } label: {
                        Label("重新对齐",systemImage:"rectangle.inset.filled")
                    }.disabled(desk.opening)
                }
                Button { desk.release() } label: { Label("还原窗口",systemImage:"rectangle.on.rectangle") }
                    .help("退出集中切换，恢复各应用原来的位置和可见状态")
            } else {
                Text("\(desk.clients.filter { desk.running.contains($0.id) }.count) 个应用已打开")
                    .font(.system(size:12)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal,20)
    }

    private var welcome: some View {
        VStack(spacing:0) {
            HStack(spacing:-10) {
                ForEach(Array(desk.clients.prefix(5).enumerated()),id:\.element.id) { index, client in
                    Image(nsImage:client.icon).resizable().interpolation(.high)
                        .frame(width:72,height:72)
                        .rotationEffect(.degrees(Double(index - 2) * 6))
                        .offset(y:CGFloat(abs(index - 2) * 5))
                        .shadow(color:.black.opacity(0.09),radius:5,y:4)
                }
            }
            .padding(.bottom,35)
            Text(desk.access ? "从左侧选择一个应用" : "把应用窗口收在一起")
                .font(.system(size:26,weight:.semibold))
            Text(desk.access ? "选中的窗口会显示在这里，列表中的其他应用会暂时隐藏。" :
                    "开启辅助功能后，点左侧应用，窗口就会排列在这里。\n切换时，列表中的其他应用会暂时隐藏。")
                .font(.system(size:14)).foregroundStyle(.secondary).lineSpacing(5)
                .multilineTextAlignment(.center).padding(.top,13)
            if !desk.access {
                HStack(spacing:12) {
                    Button("在访达中显示") { desk.revealApp() }.controlSize(.large)
                    Button("打开辅助功能设置") { desk.settings() }.buttonStyle(.borderedProminent).controlSize(.large)
                }.padding(.top,26)
                Text("把下方浮条里的图标拖入设置列表，再打开开关。也可以点「+」添加。")
                    .foregroundStyle(.secondary).font(.system(size:12)).padding(.top,13)
            } else if let first = desk.clients.first {
                Button("打开 \(first.name)") { desk.show(first) }.buttonStyle(.borderedProminent)
                    .controlSize(.large).padding(.top,25)
            } else { Button("添加应用") { desk.add() }.padding(.top,25) }
            HStack(spacing: 16) {
                ForEach(Activity.allCases.reversed(), id: \.self) { kind in
                    HStack(spacing: 5) {
                        Circle().fill(Color(nsColor: kind.badgeColor)).frame(width: 8, height: 8)
                        Text(kind.label)
                    }
                }
            }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 38)
            Text("只提醒后台应用。右键菜单栏图标可设置增强提醒。")
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 10)
        }.padding(24)
    }
}
