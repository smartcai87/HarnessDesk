import Foundation
import HarnessCore

/// The way from the brain's command line back into Harness Desk. The command
/// line starts this program a second time as a tool server (`serve`). That
/// server answers the protocol's own questions itself and passes each tool call
/// to the running Harness Desk over a message port of this login session. The
/// call is carried out there, by `receive`, and its answer goes back the same way.
///
/// Any program of the same user can find the port. The token is not a wall
/// against those, which can already open the same links themselves. It ties a
/// call to the one request under way, so that nothing left over from an earlier
/// request, and nothing outside a request, is ever carried out.
final class ToolBridge {
    static let argument = "--harness-desk-tools"
    /// Each bridge has a port of its own, so a check never talks to the installed app.
    let name: String
    private static var made = 0
    private var port: CFMessagePort?
    private let receive: (_ token: String, _ tool: String, _ arguments: Any?) -> (text: String, failed: Bool)

    /// `receive` is called on the main thread.
    init?(receive: @escaping (_ token: String, _ tool: String, _ arguments: Any?) -> (text: String, failed: Bool)) {
        self.receive = receive
        Self.made += 1
        name = (Bundle.main.bundleIdentifier ?? "dev.smart.HarnessDesk.debug") + ".tools.\(getpid()).\(Self.made)"
        var context = CFMessagePortContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        port = CFMessagePortCreateLocal(nil, name as CFString, { _, _, data, info in
            guard let data, CFDataGetLength(data) <= ToolService.lineLimit, let info,
                  let call = try? JSONSerialization.jsonObject(with: data as Data) as? [String: Any],
                  let token = call["token"] as? String, let tool = call["name"] as? String else { return nil }
            let outcome = Unmanaged<ToolBridge>.fromOpaque(info).takeUnretainedValue().receive(token, tool, call["arguments"])
            guard let reply = try? JSONSerialization.data(withJSONObject: ["text": outcome.text, "failed": outcome.failed])
            else { return nil }
            return Unmanaged.passRetained(reply as CFData)
        }, &context, nil)
        guard let port, let source = CFMessagePortCreateRunLoopSource(nil, port, 0) else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    deinit { if let port { CFMessagePortInvalidate(port) } }

    /// The words that add the waiting list to what the server offers, and that
    /// leave the app out of what a task needs.
    static let reading = "pending", judging = "judged"

    /// The arguments that make this program a tool server for one request.
    /// `pending` adds the tool that reads the waiting list, and `judged` says
    /// that a decision model picks the apps.
    func helper(token: String, pending: Bool = false, judged: Bool = false) -> [String] {
        [Self.argument, name, token] + (pending ? [Self.reading] : []) + (judged ? [Self.judging] : [])
    }

    /// Runs the tool server when that is what this program was started for, and
    /// returns once it is done. The words are those `helper` made.
    static func serve(_ words: [String]) {
        let extras = words.dropFirst(3)
        guard words.count >= 3, extras.allSatisfy({ [reading, judging].contains($0) }) else { return }
        serve(port: words[1], token: words[2], pending: extras.contains(reading), judged: extras.contains(judging))
    }

    /// The tool server. It runs until the command line closes its input.
    private static func serve(port name: String, token: String, pending: Bool, judged: Bool) {
        while let line = readLine(strippingNewline: true) {
            guard let answer = ToolService.answer(Data(line.utf8), pending: pending, judged: judged, call: { tool, arguments in
                forward(name, token: token, tool: tool, arguments: arguments)
            }) else { continue }
            FileHandle.standardOutput.write(answer + Data([0x0A]))
        }
    }

    private static func forward(_ name: String, token: String, tool: String, arguments: Any?) -> (text: String, failed: Bool) {
        var call: [String: Any] = ["token": token, "name": tool]
        if let arguments, JSONSerialization.isValidJSONObject([arguments]) { call["arguments"] = arguments }
        var answer: Unmanaged<CFData>?
        guard let payload = try? JSONSerialization.data(withJSONObject: call), payload.count <= ToolService.lineLimit,
              let port = CFMessagePortCreateRemote(nil, name as CFString),
              CFMessagePortSendRequest(port, 1, payload as CFData, 5, 15, CFRunLoopMode.defaultMode.rawValue, &answer)
                == kCFMessagePortSuccess,
              let data = answer?.takeRetainedValue() as Data?,
              let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = reply["text"] as? String else {
            return ("Harness Desk 没有回应：它可能已经退出，或者这次请求已经结束。", true)
        }
        return (text, reply["failed"] as? Bool ?? false)
    }
}
