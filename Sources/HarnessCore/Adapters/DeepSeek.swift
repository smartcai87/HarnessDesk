import Foundation

struct DeepSeekAdapter: Adapter {
    let source = Source.deepSeek
    let label = "DeepSeek Harness"
    let key = "deepseek"
    let coverage = "本机会话结束且已有回答时提醒"
    let quotaCoverage = "按量计费，余额要联网查询，读不到"
    // A session file says that its turn is open.
    let showsWork = true
    // No link for a task or a session: `dsh://open` only brings the window
    // forward, and one with anything after it is ignored.

    func sessions(_ scan: inout Scan) throws -> [Snapshot] {
        let folder = scan.home.appendingPathComponent(".dsh/storages/session_projcache/sessions")
        let start = scan.start
        return try scan.sessionFiles(in: [folder]) { scan, id, file, stamp, data in
            let item = Parse.deepSeek(id: id, data: data, date: stamp.date, start: start)
            if scan.reads, item != nil { scan.briefs[id] = Parse.deepSeekBrief(data) }
            // A file caught mid-write is not JSON yet. Leave it unstamped and read it again.
            if item != nil || (try? JSONSerialization.jsonObject(with: data)) != nil { scan.stamps[file] = stamp }
            return item
        }
    }
}

extension Parse {
    static func deepSeek(id: String, data: Data, date: Date, start: Date) -> Snapshot? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? Object,
              let record = object["record"] as? Object, let rows = record["rows"] as? Object,
              let identity = record["identity"] as? Object else { return nil }
        func value(_ key: String) -> Object? { (rows[key] as? Object)?["val"] as? Object }
        guard let boundary = value("turnBoundary"), let turn = boundary["lastTurn"] as? Int else { return nil }
        let isNew = (identity["createdAt"] as? Double ?? 0) / 1000 >= start.timeIntervalSince1970
        let approval = value("approvalState")
        let active = boundary["openTurnStartSeq"] is NSNumber || approval?["turnOpen"] as? Bool == true
        // turnOpen and policy describe a run, not a pending decision.
        let requiresApproval = approval?["awaitingApproval"] as? Bool == true ||
            (approval?["pendingApprovals"] as? [Any])?.isEmpty == false
        let questions = value("userQuestions")?["questions"] as? Object
        let waiting = (questions?["active"] as? [Any])?.isEmpty == false
        let ended = (boundary["lastStepBoundary"] as? Object)?["kind"] as? String == "end"
        let last = (value("turnOutline")?["turns"] as? [Object])?.last
        let replied = last?["turn"] as? Int == turn && !(last?["response"] as? String ?? "").isEmpty
        let phase: Snapshot.Phase
        if active { phase = requiresApproval ? .approval : (waiting ? .waiting : .active) }
        else if turn > 0 && ended && replied { phase = .finished }
        else { phase = .stopped }
        return Snapshot(id, String(turn), phase, date, new: isNew)
    }

    /// DeepSeek Harness keeps the opening of each answer in its outline of the
    /// session, and gives no verdict. The end of the answer is not there, so
    /// nothing is said about whether it closes on a question.
    static func deepSeekBrief(_ data: Data) -> Brief? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? Object,
              let record = object["record"] as? Object, let rows = record["rows"] as? Object else { return nil }
        func value(_ key: String) -> Any? { (rows[key] as? Object)?["val"] }
        let turn = (value("turnBoundary") as? Object)?["lastTurn"] as? Int
        let last = ((value("turnOutline") as? Object)?["turns"] as? [Object])?.last
        let reply = last?["turn"] as? Int == turn ? last?["response"] as? String : nil
        return Brief(text: Brief.line(reply, Brief.textLimit) ?? "",
                     title: Brief.line(value("title") as? String, Brief.titleLimit),
                     folder: Brief.folderName(value("workingDirectory") as? String))
    }
}
