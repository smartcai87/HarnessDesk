import Foundation
import Security
import XCTest
@testable import HarnessCore
@testable import HarnessDesk

/// Answers in place of the network. No request of these tests leaves the process.
private final class Wire: URLProtocol {
    struct Seen {
        let url: URL?
        let method: String?
        let headers: [String: String]
        let body: Data
    }
    enum Reply {
        case answer(Int, [String: String], String)
        case redirect(String)
        case error(URLError.Code)
        case silence
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies = [Reply](), log = [Seen]()

    static func expect(_ next: Reply...) { lock.withLock { replies = next; log = [] } }
    static var seen: [Seen] { lock.withLock { log } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(buffer, count: count) }
            stream.close()
        }
        let reply = Self.lock.withLock { () -> Reply in
            Self.log.append(Seen(url: request.url, method: request.httpMethod, headers: request.allHTTPHeaderFields ?? [:], body: body))
            return Self.replies.isEmpty ? .error(.badServerResponse) : Self.replies.removeFirst()
        }
        func respond(_ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        }
        switch reply {
        case .answer(let status, let headers, let text):
            client?.urlProtocol(self, didReceive: respond(status, headers), cacheStoragePolicy: .allowed)
            client?.urlProtocol(self, didLoad: Data(text.utf8))
            client?.urlProtocolDidFinishLoading(self)
        case .redirect(let place):
            var next = request
            next.url = URL(string: place)
            let response = respond(307, ["Location": place])
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocolDidFinishLoading(self)
        case .error(let code): client?.urlProtocol(self, didFailWithError: URLError(code))
        case .silence: break
        }
    }
}

@MainActor
final class GoogleJudgeTests: XCTestCase {
    private let key = "made-up-key-0123456789"
    private let ballot = Decision.ballot("改脚本", spoken: false, candidates: [
        .init(id: "c", name: "Codex", source: .codex), .init(id: "l", name: "Claude Code", source: .claude)
    ])!
    private let good = #"{"answers":{"app":{"type":"choice","choice":"Codex","probabilities":{"Codex":0.9,"Claude Code":0.1},"confidence":0.8}},"usage":{"total_input_tokens":77}}"#

    private func judge(patience: TimeInterval = 8) -> GoogleJudge {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Wire.self]
        return GoogleJudge(configuration: configuration, patience: patience)
    }

    private func ask(_ judge: GoogleJudge) async -> Result<Decision.Verdict, Decision.Trouble> {
        await withCheckedContinuation { hear in _ = judge.ask(ballot, key: key) { hear.resume(returning: $0) } }
    }

    private func trouble(_ judge: GoogleJudge? = nil) async -> Decision.Trouble? {
        if case .failure(let trouble) = await ask(judge ?? self.judge()) { return trouble }
        return nil
    }

    func testOneRequestToOneAddressWithTheKeyInAHeader() async throws {
        Wire.expect(.answer(200, ["Content-Type": "application/json", "Set-Cookie": "id=1; Path=/", "Cache-Control": "max-age=3600"], good), .answer(200, [:], good))
        let judge = judge()
        let verdict = try await ask(judge).get()
        XCTAssertEqual(verdict.ranking.map(\.app), ["c", "l"])
        XCTAssertEqual(verdict.tokens, 77)
        _ = await ask(judge)
        XCTAssertEqual(Wire.seen.count, 2, "nothing is answered from memory")
        for seen in Wire.seen {
            XCTAssertEqual(seen.url?.absoluteString, "https://generativelanguage.googleapis.com/v1beta/decisions")
            XCTAssertEqual(seen.method, "POST")
            XCTAssertEqual(seen.body, ballot.body)
            let headers = Dictionary(uniqueKeysWithValues: seen.headers.map { ($0.key.lowercased(), $0.value) })
            XCTAssertEqual(headers["x-goog-api-key"], key)
            XCTAssertEqual(headers["content-type"], "application/json")
            XCTAssertEqual(headers["user-agent"], "HarnessDesk")
            XCTAssertEqual(headers["accept-language"], "en")
            XCTAssertNil(headers["cookie"], "a cookie that was set is not sent back")
            XCTAssertNil(headers["authorization"])
            XCTAssertFalse(String(decoding: seen.body, as: UTF8.self).contains(key))
        }
    }

    func testRefusalsAndBrokenAnswersAreToldApart() async {
        for (reply, expected) in [
            (.answer(401, [:], #"{"error":{"code":"unauthenticated","message":"bad key"}}"#), .key("bad key")),
            (.answer(402, [:], ""), .credit),
            (.answer(429, [:], #"{"error":{"code":"rate_limit_exceeded","message":"slow down"}}"#), .limit("slow down")),
            (.answer(503, [:], "<html>"), .down),
            (.answer(200, [:], "<html>"), .garbled),
            (.answer(200, [:], ""), .garbled),
            (.error(.notConnectedToInternet), .offline),
            (.error(.timedOut), .late),
            (.error(.cannotFindHost), .unreachable),
            (.error(.secureConnectionFailed), .unreachable)
        ] as [(Wire.Reply, Decision.Trouble)] {
            Wire.expect(reply)
            let found = await trouble()
            XCTAssertEqual(found, expected)
            XCTAssertEqual(Wire.seen.count, 1, "it is asked once, whatever comes of it")
        }
    }

    /// Whoever answers cannot send the key and the words somewhere else.
    func testARedirectIsNotFollowed() async {
        Wire.expect(.redirect("https://example.com/elsewhere"), .answer(200, [:], good))
        let found = await trouble()
        XCTAssertEqual(found, .refused(nil))
        XCTAssertEqual(Wire.seen.map { $0.url?.host }, ["generativelanguage.googleapis.com"])
        // The same stand-in does lead a session astray that lets itself be led.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Wire.self]
        Wire.expect(.redirect("https://example.com/elsewhere"), .answer(200, [:], good))
        _ = try? await URLSession(configuration: configuration).data(from: Decision.address)
        XCTAssertEqual(Wire.seen.map { $0.url?.host }, ["generativelanguage.googleapis.com", "example.com"])
    }

    func testItGivesUpAfterAWhileAndCanBeStopped() async {
        Wire.expect(.silence)
        let started = Date()
        let late = await trouble(judge(patience: 0.4))
        XCTAssertEqual(late, .late)
        XCTAssertLessThan(Date().timeIntervalSince(started), 4)
        Wire.expect(.silence)
        let judge = judge()
        var heard: Result<Decision.Verdict, Decision.Trouble>?
        let task = judge.ask(ballot, key: key) { heard = $0 }
        task.stop()
        let stopped = await eventually { heard != nil }
        XCTAssertTrue(stopped)
        XCTAssertEqual(heard, .failure(.stopped))
    }

    // MARK: The keychain

    /// What macOS answers, in words. The keychain itself is the user's and is not touched here.
    func testWhatTheKeychainSaysIsUnderstood() {
        func read(_ status: OSStatus, _ data: Data? = nil) -> Result<String?, Decision.Trouble> { Keychain.outcome(status, data) }
        XCTAssertEqual(read(errSecSuccess, Data(key.utf8)), .success(key))
        XCTAssertEqual(read(errSecItemNotFound), .success(nil))
        for refusal in [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed] {
            XCTAssertEqual(read(refusal), .failure(.locked("没有得到允许")))
        }
        XCTAssertEqual(read(errSecSuccess), .failure(.locked("里面的内容读不懂")))
        XCTAssertEqual(read(errSecSuccess, Data([0xFF, 0xFE])), .failure(.locked("里面的内容读不懂")))
        guard case .failure(.locked(let other)) = read(errSecNotAvailable) else { return XCTFail("an unknown answer is a failure") }
        XCTAssertTrue(other.contains("\(errSecNotAvailable)"))
    }
}
