import AppKit
import HarnessCore

extension Desk {
    /// Says what the usage history holds before any of it is kept, and is the one
    /// place where it is switched on, switched off or deleted. Call it from a menu
    /// action, as the hooks dialog is: a dialog run from a block on the main queue
    /// would hold up everything else that queue delivers while it is open.
    func configureUsage() {
        guard let file = recorder.file else { return }
        let summary = recorder.summary()
        let path = (file.path as NSString).abbreviatingWithTildeInPath
        var state = recording ? "正在记录。" : "没有在记录。"
        if let summary, summary.count > 0 {
            state += "已有 \(summary.count) 条"
            if let first = summary.first { state += "，最早一条在 \(first.formatted(date: .abbreviated, time: .omitted))" }
            state += "。"
        }
        let alert = NSAlert()
        NSApp.activate(ignoringOtherApps: true)
        alert.messageText = "使用记录"
        alert.informativeText = """
        \(state)

        开启后，Harness Desk 会在这台 Mac 上记下这些事发生的时间：
        • 列表里的应用打开、退出、来到前台，加入或移出列表
        • 你在 Harness Desk 里点选应用或打开在等你的会话、把任务交给应用、把结果标为已读
        • 管家请闲置的应用退出
        • 你对大脑说了一句话，大脑提议把任务交给哪个应用，你没有采纳哪个提议或改交给了哪个应用，大脑查了近 7 天的汇总或读了待处理清单
        • 你的规则替你允许了一个授权请求，应用自己说已完成的结果被自动标为已读
        • 各会话的回合开始、停下来等你授权或回答、得到回应、结束
        • 显示器休眠和唤醒，记录本身的开和关

        每条只有时间、事件类型、应用标识和会话编号，采纳大脑的提议时还有它原来选的应用。切到列表外的应用时只记时间，不记是哪个应用。

        不记录提示词、回答、派出的任务内容、和大脑的对话、窗口标题和项目路径，不联网。每条保留 \(Int(UsageStore.retention / 86400)) 天，可以随时关闭或清空。

        文件：\(path)
        """
        alert.addButton(withTitle: recording ? "关闭记录" : "开启记录")
        alert.addButton(withTitle: "取消")
        if summary != nil { alert.addButton(withTitle: "清空记录…") }
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            if !setRecording(!recording) { report("无法开启使用记录", "未能在这里创建记录文件：\(path)") }
        case .alertThirdButtonReturn:
            let confirm = NSAlert()
            confirm.messageText = "清空使用记录？"
            confirm.informativeText = "已保存的 \(summary?.count ?? 0) 条记录会被删除，无法恢复。"
                + (recording ? "记录仍然开启，之后的使用会重新记下。" : "")
            // Return cancels. Deleting takes a click.
            let erase = confirm.addButton(withTitle: "清空")
            erase.hasDestructiveAction = true
            erase.keyEquivalent = ""
            confirm.addButton(withTitle: "取消").keyEquivalent = "\r"
            guard confirm.runModal() == .alertFirstButtonReturn else { return }
            if !eraseUsage() { report("未能清空使用记录", "请手动删除这个文件：\(path)") }
        default: break
        }
    }

    private func report(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }
}
