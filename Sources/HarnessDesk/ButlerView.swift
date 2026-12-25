import SwiftUI
import HarnessCore

/// The butler's part of the window: limits in full, the apps that have rested
/// and what may be done about them, and the last seven days in sums.
struct ButlerView: View {
    @ObservedObject var desk: Desk
    @Environment(\.colorScheme) private var scheme
    private var enabled: Binding<Bool> { Binding(get: { desk.butler }, set: { desk.setButler($0) }) }
    private var hours: Binding<Int> { Binding(get: { desk.idleHours }, set: { desk.setIdleHours($0) }) }

    var body: some View {
        // Reset times, rest and pace are said relative to now.
        TimelineView(.periodic(from: .now, by: 60)) { moment in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    if desk.butler {
                        limits(moment.date)
                        rest
                    }
                    week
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
            Toggle(isOn: enabled) { Text("管家").font(.system(size: 17, weight: .semibold)) }
                .toggleStyle(.switch)
            small("开启后，Harness Desk 会读各应用写在这台 Mac 上的额度数字，记下每个应用闲置了多久、占了多少内存，在列表里标出来，该提醒时提醒一句。只有你点了头的应用才会被退出。都在本机完成，不联网。")
        }
    }

    // MARK: Limits

    private func limits(_ now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            title("额度")
            card {
                let watched = desk.clients.filter { $0.source != nil }
                ForEach(Array(watched.enumerated()), id: \.element.id) { index, client in
                    if index > 0 { Divider().padding(.leading, 14) }
                    limit(client, now).padding(14)
                }
                if watched.isEmpty { small("列表里还没有能读到状态的应用。").padding(14) }
            }
        }
    }

    @ViewBuilder
    private func limit(_ client: Client, _ now: Date) -> some View {
        let quota = client.source.flatMap { desk.quotas[$0] }
        let windows = quota?.current(now) ?? []
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(nsImage: client.icon).resizable().interpolation(.high).frame(width: 20, height: 20)
                Text(client.label).font(.system(size: 13, weight: .medium))
                Spacer()
                if let plan = quota?.plan, !windows.isEmpty { small("套餐 " + plan) }
            }
            ForEach(windows, id: \.minutes) { window in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 10) {
                        Text(window.label + "额度").font(.system(size: 12)).frame(width: 74, alignment: .leading)
                        ProgressView(value: window.used, total: 100).tint(window.level == .fine ? Color.accentColor : window.level.foreground(scheme))
                        Text("\(Int(window.used.rounded()))%").font(.system(size: 12)).monospacedDigit().frame(width: 40, alignment: .trailing)
                            .foregroundStyle(window.level == .fine ? Color.primary : window.level.foreground(scheme))
                    }
                    small([Wording.moment(window.resets, now: now) + " 重置", outlook(window, now)].compactMap { $0 }.joined(separator: " · "))
                }
            }
            if let quota, !windows.isEmpty {
                small("截至 \(Wording.moment(quota.asOf, now: now))。" + (client.source?.adapter.quotaCoverage ?? "") + "。")
            } else if quota != nil {
                small("上次读到的额度已经过了重置时间，在本机再用一次后更新。")
            } else if client.source?.adapter.showsQuota == true {
                small("还没有读到。" + (client.source?.adapter.quotaCoverage ?? "") + "。")
            } else {
                small((client.source?.adapter.quotaCoverage ?? "") + "。")
            }
        }
    }

    private func outlook(_ window: Quota.Window, _ now: Date) -> String? {
        switch window.outlook(now: now) {
        case .lasts: return "照现在的速度够用到重置"
        case .runsOut(let end): return "照现在的速度 \(Wording.moment(end, now: now)) 用完"
        case nil: return nil
        }
    }

    // MARK: Rest

    private var rest: some View {
        VStack(alignment: .leading, spacing: 10) {
            title("闲置")
            HStack(spacing: 6) {
                Text("闲置超过").font(.system(size: 12))
                Picker("闲置多久算久", selection: hours) {
                    ForEach(Desk.idleChoices, id: \.self) { Text("\($0) 小时").tag($0) }
                }.labelsHidden().fixedSize()
                Text("的应用，在列表里标出来").font(.system(size: 12))
            }
            card {
                ForEach(Array(desk.clients.enumerated()), id: \.element.id) { index, client in
                    if index > 0 { Divider().padding(.leading, 14) }
                    resting(client).padding(.horizontal, 14).padding(.vertical, 10)
                }
            }
            small("闲置是指：不在前台，没有进行中的回合，没有等你处理的请求，也没有还没看的结果。Mac 睡着的时间不算。自动退出前会先在悬浮球旁提示 \(Int(desk.closingLead / 60)) 分钟，可以取消；用的是应用自己的“退出”，不强制结束。Harness Desk 只看得到主会话：应用里的定时任务、自动化和远程控制，退出后也会停。")
        }
    }

    private func resting(_ client: Client) -> some View {
        let open = desk.running.contains(client.id)
        return HStack(alignment: .center, spacing: 10) {
            Image(nsImage: client.icon).resizable().interpolation(.high).frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 3) {
                Text(client.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                small(desk.stateLine(client))
                if desk.canRetire(client) {
                    Toggle("闲置超过 \(desk.idleHours) 小时后自动退出", isOn: Binding(
                        get: { desk.retirees.contains(client.id) }, set: { desk.setRetires(client, $0) }))
                        .toggleStyle(.checkbox).font(.system(size: 12))
                } else {
                    small(client.source == nil ? "没有接入状态，不提供自动退出" : "读不到它是否正在处理任务，不提供自动退出")
                }
            }
            Spacer(minLength: 8)
            if open { Button("退出") { desk.quit(client) }.controlSize(.small).help("像它自己的“退出”一样请它退出") }
        }
    }

    // MARK: The last seven days

    private var week: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                title("近 7 天")
                Spacer()
                if desk.recorder.file != nil {
                    Button("刷新") { desk.loadWeek() }.buttonStyle(.link).font(.system(size: 12))
                }
            }
            if let report = desk.week, !report.apps.isEmpty {
                let rows = desk.weekRows(report)
                if !report.findings.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(report.findings.enumerated()), id: \.offset) { _, finding in
                            Text("· " + desk.finding(finding)).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                card {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider().padding(.leading, 14) }
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(row.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Spacer()
                                small("在前台 \(Wording.span(row.app.front)) · 开着 \(Wording.span(row.app.open))")
                            }
                            let line = desk.weekLine(row.app)
                            if !line.isEmpty { small(line) }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                    }
                }
                small(coverage(report))
            } else {
                small(desk.recording ? "这 7 天还没有可以汇总的记录。" : "这一栏来自使用记录，现在没有开启。")
            }
            if !desk.recording, desk.recorder.file != nil {
                // Started from the run loop, as a menu action is: the dialog must not hold up the main queue.
                Button("使用记录…") { RunLoop.main.perform { MainActor.assumeIsolated { desk.configureUsage() } } }
                    .controlSize(.small)
            }
        }
    }

    private func coverage(_ report: UsageReport) -> String {
        let whole = report.to.timeIntervalSince(report.from)
        var text = report.covered >= whole - 3600 ? "使用记录覆盖了这 7 天。" : "这 7 天里，使用记录开着的时间共 \(Wording.span(report.covered))，其余时间没有数字。"
        if !desk.recording { text += "记录现在是关着的。" }
        return text + "“在前台”只算显示器亮着的时间。"
    }
}
