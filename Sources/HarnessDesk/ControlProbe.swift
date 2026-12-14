import ApplicationServices
import Foundation
import HarnessCore

/// Read-only fallback for clients without events. Inspect button labels only,
/// never transcript text, text fields, or AX actions. Run off the UI thread.
enum ControlProbe {
    static func activity(pid: pid_t) -> Activity? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.06)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return nil }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.18
        var budget = 420
        var best: Activity?
        let fields = [kAXRoleAttribute, kAXChildrenAttribute, kAXEnabledAttribute] as CFArray
        let textFields = [kAXTitleAttribute, kAXDescriptionAttribute] as CFArray
        func attributes(_ element: AXUIElement, _ keys: CFArray) -> [Any]? {
            var values: CFArray?
            AXUIElementSetMessagingTimeout(element, 0.045)
            guard AXUIElementCopyMultipleAttributeValues(element, keys, [], &values) == .success
            else { return nil }
            return values as? [Any]
        }
        // Only combine neighboring controls. A group in one window cannot
        // complete an unrelated pair of labels from a different window.
        func scan(_ element: AXUIElement, depth: Int) -> [(String, Int)] {
            guard depth < 32, budget > 0, best != .approval,
                  ProcessInfo.processInfo.systemUptime < deadline else { return [] }
            budget -= 1
            guard let info = attributes(element, fields), info.count == 3, let role = info[0] as? String else { return [] }
            switch role {
            case kAXButtonRole, kAXRadioButtonRole, kAXMenuButtonRole:
                guard info[2] as? Bool != false, let names = attributes(element, textFields) else { return [] }
                return names.compactMap { item -> (String, Int)? in
                    guard let text = item as? String, !text.isEmpty, text.utf8.count <= 160 else { return nil }
                    return (text, depth)
                }
            case kAXStaticTextRole, kAXTextFieldRole, kAXTextAreaRole, kAXImageRole, kAXMenuBarRole:
                return []
            default: break
            }
            guard let children = info[1] as? [AXUIElement] else { return [] }
            var labels = [(String, Int)]()
            // Composers and action bars typically follow the chat history.
            for child in children.reversed() {
                if budget <= 0 || best == .approval || ProcessInfo.processInfo.systemUptime >= deadline { break }
                labels += scan(child, depth: depth + 1).filter { $0.1 - depth <= 3 }
            }
            if !labels.isEmpty, let match = ControlSignals.classify(labels.map(\.0)),
               match.rawValue > (best?.rawValue ?? -1) { best = match }
            return labels
        }
        for window in windows.prefix(5) { _ = scan(window, depth: 0) }
        return best
    }
}
