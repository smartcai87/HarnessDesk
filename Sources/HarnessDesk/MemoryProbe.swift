import Darwin

/// How much memory an app holds, counted the way Activity Monitor counts it and
/// summed over the processes the app started. Helpers that the system starts on
/// the app's behalf are not its children and are left out, so the figure is a
/// floor. Nothing is read but the list of processes, each one's parent and these
/// sizes. Run it off the main thread.
enum MemoryProbe {
    static func footprints(_ apps: [String: pid_t]) -> [String: UInt64] {
        guard !apps.isEmpty else { return [:] }
        let expected = proc_listallpids(nil, 0)
        guard expected > 0 else { return [:] }
        var pids = [pid_t](repeating: 0, count: Int(expected) + 64)
        let found = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard found > 0 else { return [:] }
        var children = [pid_t: [pid_t]]()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.stride)
        for pid in pids.prefix(Int(found)) where pid > 0 {
            var info = proc_bsdshortinfo()
            guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { continue }
            children[pid_t(info.pbsi_ppid), default: []].append(pid)
        }
        func footprint(_ pid: pid_t) -> UInt64 {
            var usage = rusage_info_v2()
            let status = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            return status == 0 ? usage.ri_phys_footprint : 0
        }
        return apps.mapValues { root in
            var total: UInt64 = 0
            var seen = Set<pid_t>()
            var queue = [root]
            // An app with more processes than this is not one this was written for.
            while let pid = queue.popLast(), seen.count < 2000 {
                guard seen.insert(pid).inserted else { continue }
                total += footprint(pid)
                queue += children[pid] ?? []
            }
            return total
        }
    }
}
