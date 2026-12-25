import Foundation

/// How lengths of time and moments are said in a line of the interface.
public enum Wording {
    /// "不到 1 分钟", "35 分钟", "2 小时", "2 小时 10 分", "3 天", "3 天 4 小时".
    /// Always rounded down, so nothing is said to have lasted longer than it did.
    public static func span(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(seconds, 0) / 60)
        if minutes < 1 { return "不到 1 分钟" }
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = minutes / 60
        if hours < 24 { return minutes % 60 == 0 ? "\(hours) 小时" : "\(hours) 小时 \(minutes % 60) 分" }
        return hours % 24 == 0 ? "\(hours / 24) 天" : "\(hours / 24) 天 \(hours % 24) 小时"
    }

    /// "今天 14:05", "明天 08:00", "昨天 22:10", "周四 08:00" for the five days
    /// after tomorrow, and "12月27日 08:00" for anything further off.
    public static func moment(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.month, .day, .hour, .minute, .weekday], from: date)
        let time = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return "今天 " + time
        case 1: return "明天 " + time
        case -1: return "昨天 " + time
        case 2...6: return ["周日", "周一", "周二", "周三", "周四", "周五", "周六"][((parts.weekday ?? 1) + 6) % 7] + " " + time
        default: return "\(parts.month ?? 0)月\(parts.day ?? 0)日 " + time
        }
    }

    /// "14:05", for a moment so near that its day goes without saying.
    public static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// Memory as people read it off a monitor: "约 820 MB", "约 1.4 GB".
    public static func memory(_ bytes: UInt64) -> String {
        let megabytes = (Double(bytes) / 1_048_576).rounded()
        if megabytes < 1000 { return "约 \(Int(megabytes)) MB" }
        return "约 " + String(format: "%.1f", megabytes / 1024) + " GB"
    }
}

extension Quota.Window {
    /// "周额度已用 85%，周四 08:00 重置".
    public func line(now: Date, calendar: Calendar = .current) -> String {
        "\(label)额度已用 \(Int(used.rounded()))%，\(Wording.moment(resets, now: now, calendar: calendar)) 重置"
    }
}

extension Advice {
    /// One line for the list or the note beside the ball. `name` is the app's short name.
    public func text(_ name: String, now: Date, calendar: Calendar = .current) -> String {
        func moment(_ date: Date) -> String { Wording.moment(date, now: now, calendar: calendar) }
        switch self {
        case .tight(_, let window):
            return "\(name) " + window.line(now: now, calendar: calendar)
        case .pace(_, let window, let end):
            return "照现在的速度，\(name) 的\(window.label)额度 \(moment(end)) 用完，\(moment(window.resets)) 才重置"
        case .spare(_, let window):
            return "\(name) 的\(window.label)额度 \(moment(window.resets)) 重置，还有 \(Int((100 - window.used).rounded(.down)))% 没用"
        }
    }
}
