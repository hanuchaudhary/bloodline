import Foundation
import Testing
@testable import NotchCore

private let start = #""type":"session.start","data":{"context":{"cwd":"/w/demo"}}"#
private let ask = #""type":"user.message","data":{"content":"hello"}"#
private let turnStart = #""type":"assistant.turn_start","data":{"turnId":"0"}"#
private let tools = #""type":"assistant.message","data":{"content":"","toolRequests":[{"name":"bash"}]}"#
private let bash = #""type":"tool.execution_start","data":{"toolCallId":"c1","toolName":"bash","arguments":{"command":"npm test"}}"#
private let bashEnd = #""type":"tool.execution_complete","data":{"toolCallId":"c1","success":true}"#
private let turnEnd = #""type":"assistant.turn_end","data":{"turnId":"0"}"#
private let answer = #""type":"assistant.message","data":{"content":"ok","toolRequests":[]}"#
private let question = #""type":"tool.execution_start","data":{"toolCallId":"c2","toolName":"ask_user","arguments":{"question":"?"}}"#
private let intent = #""type":"tool.execution_start","data":{"toolCallId":"c3","toolName":"report_intent","arguments":{"intent":"Checking the menu"}}"#

/// 2026-01-02T00:00:00Z
private let midnight = 1_767_312_000_000

/// A home folder with one Copilot session held by pid 50, deleted with the object.
private final class CopilotHome {
    let path = FileManager.default.temporaryDirectory.appending(path: "copilot-\(UUID().uuidString)").path
    var folder: String { path + "/.copilot/session-state/s1" }

    init(_ events: [String], info: String = "id: s1\ncwd: /w/demo\nsummary: |-\n  Fix the menu\n  more\nbranch: main\n") throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try write("50", to: "inuse.50.lock")
        try write(info, to: "workspace.yaml")
        try log(events)
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }

    func write(_ text: String, to name: String) throws {
        try Data(text.utf8).write(to: URL(filePath: "\(folder)/\(name)"))
    }

    func log(_ events: [String]) throws {
        let lines = events.enumerated().map { #"{"timestamp":"2026-01-02T00:00:0\#($0.offset).000Z",\#($0.element)}"# + "\n" }
        try write(lines.joined(), to: "events.jsonl")
    }

    func scan(_ adapter: inout CopilotAdapter, after delay: Int = 0, pid: Int32 = 50) -> [Session] {
        let now = Int(Date().timeIntervalSince1970 * 1000) + delay
        return adapter.scan(home: path, now: now, processes: [ProcessRow(pid: pid, parent: 1, tty: "ttys001", command: "/opt/copilot")])
    }

    func scan() -> [Session] {
        var adapter = CopilotAdapter()
        return scan(&adapter)
    }
}

@Suite struct CopilotTests {
    @Test func newSessionThenWorking() throws {
        let home = try CopilotHome([start])
        var adapter = CopilotAdapter()
        let idle = try #require(home.scan(&adapter).first)
        #expect(idle == Session(provider: .copilot, sessionID: "s1", title: "Fix the menu", cwd: "/w/demo", status: .idle, since: midnight, pid: 50))

        try home.log([start, ask, turnStart, tools, bash])
        let busy = try #require(home.scan(&adapter).first)
        #expect(busy.status == .working)
        #expect(busy.activity == Activity.line(tool: "bash", detail: "npm test"))
        #expect(busy.since == midnight + 1000)
    }

    @Test func stepThatAskedForToolsIsNotTheEnd() throws {
        let session = try #require(CopilotHome([ask, turnStart, tools, bash, bashEnd, turnEnd]).scan().first)
        #expect(session.status == .working)
        #expect(session.activity == "Thinking")
    }

    @Test func showsTheStatedIntent() throws {
        #expect(try CopilotHome([ask, turnStart, intent]).scan().first?.activity == "Checking the menu")
    }

    @Test(arguments: [
        ([ask, turnStart, answer, turnEnd], Status.done, 3),
        ([ask, turnStart, tools, question], .needsYou, 3),
        ([ask, turnStart, #""type":"session.error","data":{"errorType":"query"}"#], .failed, 2),
        ([ask, turnStart, bash, #""type":"abort","data":{"reason":"user initiated"}"#], .done, 3),
    ])
    func turnStates(events: [String], status: Status, seconds: Int) throws {
        let session = try #require(CopilotHome(events).scan().first)
        #expect(session.status == status)
        #expect(session.since == midnight + seconds * 1000)
    }

    @Test(arguments: [
        ("summary: Plain words", "Plain words"),
        (#"summary: "Say \"hi\"""#, #"Say "hi""#),
        ("summary: 'It''s fine'", "It's fine"),
        ("summary: >\n\n  Folded\nbranch: main", "Folded"),
        ("branch: main", "hello"),
    ])
    func titles(info: String, title: String) throws {
        #expect(try CopilotHome([ask], info: info).scan().first?.title == title)
    }

    @Test func hidesClosedAndUnownedSessions() throws {
        #expect(try CopilotHome([ask, #""type":"session.shutdown","data":{}"#]).scan().isEmpty)
        let home = try CopilotHome([ask])
        var adapter = CopilotAdapter()
        #expect(home.scan(&adapter, pid: 51).isEmpty)
        #expect(home.scan(&adapter, after: 2 * 86_400_000).isEmpty)
    }

    @Test func listsFoldersOnceASecond() throws {
        let home = try CopilotHome([ask])
        var adapter = CopilotAdapter()
        let now = Int(Date().timeIntervalSince1970 * 1000)
        let rows = [ProcessRow(pid: 50, parent: 1, command: "copilot")]
        #expect(adapter.scan(home: home.path, now: now, processes: rows).count == 1)
        try FileManager.default.removeItem(atPath: home.folder + "/inuse.50.lock")
        #expect(adapter.scan(home: home.path, now: now + 999, processes: rows).count == 1)
        #expect(adapter.scan(home: home.path, now: now + 1000, processes: rows).isEmpty)
    }
}
