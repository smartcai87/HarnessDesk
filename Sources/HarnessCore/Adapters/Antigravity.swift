import Foundation

struct AntigravityAdapter: Adapter {
    let source = Source.antigravity
    let label = "Antigravity"
    let key = "antigravity"
    let coverage = "主会话及子任务回到空闲时提醒，不能判断执行是否成功"
    let resultLabel: String? = "已回到空闲"
    let quotaCoverage = "没有把额度写在本机，读不到"
    // The summaries carry a running status.
    let showsWork = true
    // No link for a conversation. The plain link would put a new one in its place.
    let draft: DraftLink? = DraftLink("antigravity://open", field: "prompt")

    func sessions(_ scan: inout Scan) throws -> [Snapshot] {
        let start = scan.start
        let file = scan.home.appendingPathComponent(".gemini/antigravity/conversation_summaries.db")
        let found = try ReadOnlyQuery.rows(file, named: scan.reads, scan: &scan) { named in
            """
            SELECT conversation_id, strftime('%s',last_modified_time) || substr(strftime('%f',last_modified_time),3),
            strftime('%s',last_user_input_time) || substr(strftime('%f',last_user_input_time),3),
            status, not_fully_idle, killed, last_user_input_time\(named ? ", substr(COALESCE(title,''), 1, 400)" : "")
            FROM conversation_summaries WHERE nesting_depth = 0 AND COALESCE(parent_conversation_id,'') = ''
            AND COALESCE(source,'') != 'CORTEX_TRAJECTORY_SOURCE_CLI' AND last_user_input_step_index >= 0
            """
        }.compactMap { row -> Snapshot? in
                guard let item = Parse.antigravity(Array(row.prefix(7)), start: start) else { return nil }
                // The summaries name a conversation and say nothing of its result.
                if row.count == 8 { scan.briefs[item.id] = Brief(title: Brief.line(row[7], Brief.titleLimit)) }
                return item
            }
        // The query returns every conversation each time.
        scan.listed = Set(found.map(\.id))
        return found
    }
}

extension Parse {
    static func antigravity(_ row: [String], start: Date) -> Snapshot? {
        guard row.count == 7, let modified = Double(row[1]), let input = Double(row[2]), input > 0 else { return nil }
        let phase: Snapshot.Phase
        if row[5] != "0" { phase = .stopped }
        else if row[3] == "CASCADE_RUN_STATUS_IDLE" && row[4] == "0" { phase = .finished }
        else if row[3] == "CASCADE_RUN_STATUS_RUNNING" || row[4] == "1" { phase = .active }
        else { phase = .stopped }
        return Snapshot(row[0], row[6], phase, Date(timeIntervalSince1970: modified),
                        new: input >= start.timeIntervalSince1970)
    }
}
