import XCTest
@testable import HarnessCore

final class HandoffTests: XCTestCase {
    /// The three links below are the ones that were opened by hand against the
    /// installed apps on 2026-12-20. Each opened a new session with this text in
    /// its composer and sent nothing. A change here needs that check again.
    func testLinksMatchTheOnesTriedOnTheRealApps() {
        let task = "Harness Desk 派活测试，只回复 OK"
        let text = "Harness%20Desk%20%E6%B4%BE%E6%B4%BB%E6%B5%8B%E8%AF%95%EF%BC%8C%E5%8F%AA%E5%9B%9E%E5%A4%8D%20OK"
        func link(_ source: Source) -> String? {
            guard case .draft(let url) = Handoff(task, link: source.adapter.draft) else { return nil }
            return url.absoluteString
        }
        XCTAssertEqual(link(.codex), "codex://threads/new?prompt=" + text)
        XCTAssertEqual(link(.claude), "claude://code/new?q=" + text)
        XCTAssertEqual(link(.antigravity), "antigravity://open?prompt=" + text)
    }

    func testAClientWithoutALinkGetsTheClipboard() {
        XCTAssertNil(Source.deepSeek.adapter.draft)
        XCTAssertEqual(Handoff("任务", link: Source.deepSeek.adapter.draft), .paste)
        XCTAssertEqual(Handoff("任务", link: nil), .paste)
    }

    func testEveryCharacterThatCouldChangeTheLinkIsEscaped() throws {
        let link = DraftLink("test://new", field: "prompt")
        let task = "C++ & C#: 100% a=b?c/d\n第二行\t\"quoted\" <tag> ~ok_.-"
        let url = try XCTUnwrap(link.url(for: task))
        let value = try XCTUnwrap(url.absoluteString.components(separatedBy: "?prompt=").last)
        // Only letters, digits, four marks and escapes are left.
        XCTAssertNotNil(value.range(of: "^([A-Za-z0-9._~-]|%[0-9A-F]{2})+$", options: .regularExpression))
        XCTAssertTrue(value.contains("C%2B%2B%20%26%20C%23%3A%20100%25%20a%3Db%3Fc%2Fd%0A"))
        XCTAssertEqual(value.removingPercentEncoding, task)
        // The same reading a client's URL parser gives it.
        XCTAssertEqual(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
                       [URLQueryItem(name: "prompt", value: task)])
    }

    func testATaskTooLongForTheLinkGetsTheClipboard() throws {
        let link = DraftLink("test://new", field: "q", limit: 6)
        XCTAssertNotNil(link.url(for: "一二三四五六"))
        XCTAssertNil(link.url(for: "一二三四五六七"))
        // The limit counts UTF-16 units, as the clients do: this is three characters and six units.
        XCTAssertNotNil(link.url(for: "🙂🙂🙂"))
        XCTAssertNil(link.url(for: "🙂🙂🙂!"))
        XCTAssertEqual(Handoff("一二三四五六七", link: link), .paste)
        // The limit in use is far below the point where Claude starts to cut.
        for source in Source.allCases {
            guard let limit = source.adapter.draft?.limit else { continue }
            XCTAssertLessThanOrEqual(limit, 14336, source.label)
            let long = String(repeating: "长", count: limit)
            XCTAssertNotEqual(Handoff(long, link: source.adapter.draft), .paste, source.label)
            XCTAssertEqual(Handoff(long + "长", link: source.adapter.draft), .paste, source.label)
        }
    }

    // MARK: A link to one session

    private let id = "0198c0de-1234-7abc-8def-00112233aabb"

    /// Links of these two forms were opened against the installed apps on
    /// 2026-12-25, ChatGPT 26.1218.51550 and Claude 20.3155.1. Each showed the
    /// session it names, and nothing was sent or created. A change here needs
    /// that check again.
    func testSessionLinksHaveTheFormTriedOnTheRealApps() {
        XCTAssertEqual(Source.codex.adapter.link(to: id)?.absoluteString, "codex://threads/" + id)
        XCTAssertEqual(Source.codex.adapter.link(to: id.uppercased())?.absoluteString, "codex://threads/" + id.uppercased())
        XCTAssertEqual(Source.claude.adapter.link(to: "local_\(id).json")?.absoluteString, "claude://claude.ai/epitaxy/local_" + id)
    }

    func testOnlyTheClientsOwnIdentifierMakesASessionLink() {
        // To Codex these would be a new chat, one whose queue runs, one with a text typed in, or nothing.
        let foreign = ["", "new", "new?prompt=x", "wake/" + id, id + "?prompt=x", id + "/", "/" + id, "../" + id, id + "#x", id + "%20",
                       " " + id, id + " ", id + "\n", "\n" + id, id + "0", String(id.dropLast()), id + "\u{301}", "local_\(id).json",
                       id.replacingOccurrences(of: "-", with: ""), id.replacingOccurrences(of: "0", with: "０"), id + "|" + id,
                       "codex://threads/" + id, "+198c0de-1234-7abc-8def-00112233aabb", " 198c0de-1234-7abc-8def-00112233aabb"]
        for text in foreign { XCTAssertNil(Source.codex.adapter.link(to: text), text) }
        // To Claude, another page of the app or no session it knows.
        let strange = ["", ".json", id, id + ".json", "local_" + id, "local_.json", "local_\(id).json\n", "local_\(id).json.json",
                       "local_\(id)?x=1.json", "local_\(id)#x.json", "local_\(id)/..json", "local_../new.json", "local_%2e%2e.json",
                       "local_a b.json", "local_会话.json", "/local_\(id).json", "xlocal_\(id).json",
                       "local_" + String(repeating: "a", count: 65) + ".json"]
        for text in strange { XCTAssertNil(Source.claude.adapter.link(to: text), text) }
        XCTAssertNotNil(Source.claude.adapter.link(to: "local_" + String(repeating: "a", count: 64) + ".json"))
    }

    func testTheOtherClientsHaveNoLinkToASession() {
        for source in [Source.deepSeek, .antigravity] {
            for text in ["", id, "local_\(id).json", "session-one.json"] { XCTAssertNil(source.adapter.link(to: text), source.label) }
        }
        // A request that only a window's buttons gave away names no session.
        for source in Source.allCases {
            XCTAssertNil(source.adapter.link(to: Pending(source, session: "", .approval, since: Date()).session), source.label)
        }
    }

    // MARK: The task itself

    func testBlankTextIsNotATask() {
        XCTAssertNil(Handoff.task(""))
        XCTAssertNil(Handoff.task("  \n\t "))
        XCTAssertEqual(Handoff.task(" \n 修复登录页的报错 \n"), "修复登录页的报错")
        XCTAssertEqual(Handoff.task("第一行\n第二行"), "第一行\n第二行")
    }
}
