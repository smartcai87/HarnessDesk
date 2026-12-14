import Foundation

/// Merge only on an explicit request. Never overwrite a file we cannot
/// understand, a symlink, or a config that changed while it was being read.
public struct HookConfiguration {
    public enum Problem: Error { case invalidFile, changed, unsupported }
    private let client: String
    private let events: [String]
    private let command: String
    public let file: URL

    public init(source: Source, home: URL, executable: URL) throws {
        let common = ["PermissionRequest", "PreToolUse", "PostToolUse", "UserPromptSubmit", "Stop", "SessionEnd"]
        switch source {
        case .codex:
            client = "codex"
            file = home.appendingPathComponent(".codex/hooks.json")
            events = common + ["Interrupt"]
        case .claude:
            client = "claude"
            file = home.appendingPathComponent(".claude/settings.json")
            events = common + ["PostToolUseFailure", "PermissionDenied", "StopFailure", "Notification"]
        default: throw Problem.unsupported
        }
        let path = executable.path.replacingOccurrences(of: "'", with: "'\\''")
        command = "'\(path)' --harness-desk-event \(client) || true"
    }

    private func read() throws -> (Data?, Object, [String: [Object]]) {
        let fm = FileManager.default
        if (try? fm.destinationOfSymbolicLink(atPath: file.path)) != nil { throw Problem.invalidFile }
        guard fm.fileExists(atPath: file.path) else { return (nil, [:], [:]) }
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, (values.fileSize ?? 0) <= 4 * 1024 * 1024 else { throw Problem.invalidFile }
        let data = try Data(contentsOf: file)
        guard let root = try JSONSerialization.jsonObject(with: data) as? Object,
              let hooks = (root["hooks"] ?? Object()) as? [String: [Object]] else { throw Problem.invalidFile }
        return (data, root, hooks)
    }

    private func owned(_ entry: Object) -> Bool {
        guard entry["type"] as? String == "command", let text = entry["command"] as? String else { return false }
        return text.hasPrefix("'/") && text.hasSuffix("/Contents/MacOS/HarnessDesk' --harness-desk-event \(client) || true")
    }

    public func installed() throws -> Bool {
        let (_, _, hooks) = try read()
        return events.contains { event in
            (hooks[event] ?? []).contains { ($0["hooks"] as? [Object])?.contains(where: owned) == true }
        }
    }

    public func setEnabled(_ enabled: Bool) throws {
        var (original, root, hooks) = try read()
        if !enabled && original == nil { return }
        for event in events {
            var groups = (hooks[event] ?? []).compactMap { group -> Object? in
                guard let steps = group["hooks"] as? [Object], steps.contains(where: owned) else { return group }
                var newGroup = group
                let others = steps.filter { !owned($0) }
                if others.isEmpty { return nil }
                newGroup["hooks"] = others
                return newGroup
            }
            if enabled {
                var group: Object = ["hooks": [["type": "command", "command": command, "timeout": 3] as Object]]
                if event == "PreToolUse" { group["matcher"] = "^(AskUserQuestion|request_user_input)$" }
                if event == "Notification" { group["matcher"] = "^(elicitation_dialog|elicitation_complete)$" }
                groups.append(group)
            }
            hooks[event] = groups.isEmpty ? nil : groups
        }
        if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes])
        let fm = FileManager.default
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard try read().0 == original else { throw Problem.changed }
        // Write a private sibling first. Preserve the previous file for rollback.
        let temporary = file.deletingLastPathComponent().appendingPathComponent(".harnessdesk-\(UUID().uuidString)")
        guard fm.createFile(atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw Problem.invalidFile
        }
        defer { try? fm.removeItem(at: temporary) }
        if original != nil {
            let backup = ".\(file.lastPathComponent).pre-harnessdesk-\(UUID().uuidString)"
            _ = try fm.replaceItemAt(file, withItemAt: temporary, backupItemName: backup, options: [.usingNewMetadataOnly, .withoutDeletingBackupItem])
        } else {
            try fm.moveItem(at: temporary, to: file)
        }
    }
}
