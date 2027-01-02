import Foundation
import HarnessCore

/// What one request came to.
struct BrainAnswer: Equatable {
    var text: String
    /// Tokens, as the engine counted them.
    var input = 0
    var cached = 0
    var output = 0
}

enum BrainFailure: Error, Equatable {
    /// The user stopped it.
    case stopped
    case timedOut
    /// The model reached for something Harness Desk does not offer, and the request was cut off there.
    case foreign(String)
    /// Anything else, in the engine's own words.
    case failed(String)
}

/// A request under way.
protocol BrainTask: AnyObject {
    func stop()
}

/// What does the brain's thinking. Harness Desk needs no key and no connection
/// of its own for it: an engine is a program the user already has and is signed
/// in to. Another one can stand in by meeting this protocol. The decision model
/// that may pick the apps is something else, see `Judge`.
protocol BrainEngine: AnyObject {
    /// For the window, e.g. "Codex 命令行".
    var name: String { get }
    /// Where the program is, or nil when it is not installed.
    var place: URL? { get }
    /// Changes whenever the program does. The check of its tools is remembered against it.
    var identity: String? { get }
    /// Runs one request. `helper` starts the tool server, `folder` is an empty
    /// place of its own to run in. `tool` says that one of Harness Desk's tools
    /// is being called. Both closures are called on the main queue, `done` once.
    func run(_ prompt: String, helper: [String], folder: URL, tool: @escaping @MainActor (String) -> Void,
             done: @escaping @MainActor (Result<BrainAnswer, BrainFailure>) -> Void) -> BrainTask
}

/// The Codex command line, run unattended for one request at a time.
final class CodexEngine: BrainEngine {
    let name = "Codex 命令行"
    let place: URL?
    /// How long one request may take.
    var timeout: TimeInterval = 150
    /// The program that serves the tools: this one, started again by the command line.
    var toolServer = Bundle.main.executablePath

    /// With no place given, the usual ones are tried.
    init(place: URL? = nil) {
        let fm = FileManager.default
        let app = URL(fileURLWithPath: "/Applications/ChatGPT.app")
        self.place = place ?? CodexBrain.candidates(home: fm.homeDirectoryForCurrentUser, app: app)
            .first { fm.isExecutableFile(atPath: $0.path) }
    }

    /// Where the link leads, with the file's size and date: a new version changes at least one.
    /// The last part changes when Harness Desk starts it with other switches.
    var identity: String? {
        guard let real = place?.resolvingSymlinksInPath(),
              let values = try? real.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
              let size = values.fileSize, let date = values.contentModificationDate else { return nil }
        return "\(real.path)|\(size)|\(Int(date.timeIntervalSince1970))|\(CodexBrain.fingerprint)"
    }

    func run(_ prompt: String, helper: [String], folder: URL, tool: @escaping @MainActor (String) -> Void,
             done: @escaping @MainActor (Result<BrainAnswer, BrainFailure>) -> Void) -> BrainTask {
        let run = CodexRun(tool: tool, done: done)
        guard let place, let program = toolServer else {
            run.finish(.failure(.failed("没有找到 codex 命令。")))
            return run
        }
        run.start(place, CodexBrain.arguments(helper: program, helperArguments: helper, folder: folder.path),
                  prompt: prompt, folder: folder, timeout: timeout)
        return run
    }
}

/// One `codex exec` process. Its output is read on two queues of their own and
/// everything else happens under the lock.
private final class CodexRun: BrainTask, @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private let tool: @MainActor (String) -> Void
    private let done: @MainActor (Result<BrainAnswer, BrainFailure>) -> Void
    private var finished = false
    private var failure: BrainFailure?
    private var said: String?
    private var complaint: String?
    private var answer = BrainAnswer(text: "")
    private var errors = Data()

    init(tool: @escaping @MainActor (String) -> Void, done: @escaping @MainActor (Result<BrainAnswer, BrainFailure>) -> Void) {
        self.tool = tool
        self.done = done
    }

    func start(_ program: URL, _ arguments: [String], prompt: String, folder: URL, timeout: TimeInterval) {
        let input = Pipe(), output = Pipe(), log = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardInput = input
        process.standardOutput = output
        process.standardError = log
        do { try process.run() } catch {
            finish(.failure(.failed("没能启动 Codex 命令行：\(error.localizedDescription)")))
            return
        }
        // A command line that is already gone must not take Harness Desk with it.
        let writer = input.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        DispatchQueue.global(qos: .userInitiated).async {
            try? writer.write(contentsOf: Data(prompt.utf8))
            try? writer.close()
        }
        let reading = DispatchGroup()
        for (pipe, lines) in [(output, true), (log, false)] {
            reading.enter()
            DispatchQueue(label: "dev.smart.harnessdesk.brain.read").async { [self] in
                var rest = Data()
                while true {
                    let chunk = pipe.fileHandleForReading.availableData
                    if chunk.isEmpty { break }
                    guard lines else { keep(chunk); continue }
                    rest.append(chunk)
                    while let end = rest.firstIndex(of: 0x0A) {
                        take(rest[rest.startIndex..<end])
                        rest.removeSubrange(rest.startIndex...end)
                    }
                    // No line of the stream is this long. Something else is talking.
                    if rest.count > 4 * 1024 * 1024 { rest.removeAll() }
                }
                if lines, !rest.isEmpty { take(rest) }
                reading.leave()
            }
        }
        reading.notify(queue: .global(qos: .userInitiated)) { [self] in
            process.waitUntilExit()
            conclude()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [self] in end(.timedOut) }
    }

    func stop() { end(.stopped) }

    /// Ends the process, which is only ever the one started here.
    private func end(_ reason: BrainFailure) {
        lock.lock()
        let first = failure == nil && !finished
        if first { failure = reason }
        lock.unlock()
        guard first else { return }
        if process.isRunning {
            process.terminate()
            let pid = process.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self] in
                if process.isRunning { kill(pid, SIGKILL) }
            }
        }
        // Something it started may still hold its output open. The answer does not wait for that.
        DispatchQueue.global().asyncAfter(deadline: .now() + 4) { [self] in finish(.failure(reason)) }
    }

    private func keep(_ chunk: Data) {
        lock.lock()
        errors.append(chunk)
        if errors.count > 8192 { errors.removeFirst(errors.count - 4096) }
        lock.unlock()
    }

    private func take(_ line: Data) {
        guard let event = CodexBrain.event(Data(line)) else { return }
        switch event {
        case .message(let text):
            lock.lock(); said = text; lock.unlock()
        case .tool(let name):
            let tool = tool
            DispatchQueue.main.async { MainActor.assumeIsolated { tool(name) } }
        case .usage(let input, let cached, let output):
            lock.lock()
            answer.input += input
            answer.cached += cached
            answer.output += output
            lock.unlock()
        case .failure(let text):
            lock.lock(); complaint = text; lock.unlock()
        case .foreign(let what):
            end(.foreign(what))
        }
    }

    private func conclude() {
        lock.lock()
        var result: Result<BrainAnswer, BrainFailure>
        if let failure {
            result = .failure(failure)
        } else if process.terminationStatus == 0, let said, !said.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            answer.text = said.trimmingCharacters(in: .whitespacesAndNewlines)
            result = .success(answer)
        } else {
            let last = String(decoding: errors, as: UTF8.self).split(separator: "\n").map(String.init)
                .last { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let why = complaint ?? last.map { String($0.suffix(300)) } ?? "没有给出回答（退出码 \(process.terminationStatus)）"
            result = .failure(.failed(why))
        }
        lock.unlock()
        finish(result)
    }

    func finish(_ result: Result<BrainAnswer, BrainFailure>) {
        lock.lock()
        let first = !finished
        finished = true
        lock.unlock()
        guard first else { return }
        let done = done
        DispatchQueue.main.async { MainActor.assumeIsolated { done(result) } }
    }
}
