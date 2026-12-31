import Foundation
import Testing
@testable import NotchCore

private let thread = "01900000-0000-7000-8000-000000000001"
/// 2026-01-02T00:00:00Z
private let midnight = 1_767_312_000_000

private func line(_ type: String, _ second: Int, _ payload: String) -> String {
    #"{"timestamp":"2026-01-02T00:00:0\#(second).000Z","type":"\#(type)","payload":\#(payload)}"#
}
private func event(_ second: Int, _ payload: String) -> String { line("event_msg", second, payload) }
private func item(_ second: Int, _ payload: String) -> String { line("response_item", second, payload) }

private let start = event(1, #"{"type":"task_started","turn_id":"t"}"#)
private let npmTest = Activity.line(tool: "exec_command", detail: "npm test")

/// A home folder with one rollout, whose thread belongs to pid 50.
private final class Home {
    let path = FileManager.default.temporaryDirectory.path(percentEncoded: false) + "codex-\(UUID().uuidString)"
    let id: String
    var adapter = CodexAdapter()

    init(id: String = thread) {
        self.id = id
        adapter.owners = [.init(id: id, pid: 50)]
    }
    deinit { try? FileManager.default.removeItem(atPath: path) }

    func write(_ file: String, _ text: String) throws {
        let url = URL(filePath: "\(path)/.codex/\(file)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func rollout(_ lines: [String], meta: String = #"{"cwd":"/w/demo","source":"cli","thread_source":"user"}"#) throws {
        let text = ([line("session_meta", 0, meta)] + lines).joined(separator: "\n") + "\n"
        try write("sessions/2026/01/02/rollout-2026-01-02T00-00-00-\(id).jsonl", text)
    }

    func play(_ lines: [String], processes: [ProcessRow] = []) throws -> Session {
        try rollout(lines)
        let sessions = adapter.collect(home: path, now: now, processes: processes)
        try #require(sessions.count == 1)
        return sessions[0]
    }
}

private var now: Int { Int(Date().timeIntervalSince1970 * 1000) }

@Suite struct CodexTests {
    @Test func turnStates() throws {
        let home = Home()
        var s = try home.play([])
        #expect(s.status == .idle && s.title == "demo" && s.cwd == "/w/demo" && s.pid == 50 && s.id == "codex:\(thread)")

        let call = item(2, #"{"type":"custom_tool_call","name":"exec","call_id":"c1","input":"await tools.exec_command({cmd:\"npm test\",\"workdir\":\"/w\"});"}"#)
        s = try home.play([start, call])
        #expect(s.status == .working && s.activity == npmTest && s.since == midnight + 1000)

        let output = item(3, #"{"type":"custom_tool_call_output","call_id":"c1","output":"ok"}"#)
        s = try home.play([start, call, output])
        #expect(s.status == .working && s.activity == "Thinking")

        let ask = item(4, #"{"type":"function_call","name":"request_user_input","call_id":"c2","arguments":"{}"}"#)
        s = try home.play([start, call, output, ask])
        #expect(s.status == .needsYou && s.since == midnight + 4000)
    }

    @Test(arguments: [
        (#"{"type":"task_complete","turn_id":"t"}"#, Status.done),
        (#"{"type":"task_complete","turn_id":"t","error":null}"#, .done),
        (#"{"type":"task_complete","turn_id":"t","error":{"message":"m"}}"#, .failed),
        (#"{"type":"turn_aborted","turn_id":"t","reason":"interrupted"}"#, .done),
        (#"{"type":"turn_aborted","turn_id":"t","reason":"budget_limited"}"#, .failed),
    ])
    func turnEnds(payload: String, status: Status) throws {
        let s = try Home().play([start, event(5, payload), #"{"half"#])
        #expect(s.status == status && s.activity == "" && s.since == midnight + 5000)
    }

    @Test func aNewTurnDropsOldCalls() throws {
        let ask = item(2, #"{"type":"function_call","name":"request_user_input","call_id":"c","arguments":"{}"}"#)
        let s = try Home().play([start, ask, event(3, #"{"type":"task_started","turn_id":"u"}"#)])
        #expect(s.status == .working && s.activity == "Thinking" && s.since == midnight + 1000)
    }

    @Test func escalatedCallWaitsUntilANewChildStarts() throws {
        let home = Home()
        let server = ProcessRow(pid: 60, parent: 50, command: "mcp")
        let policy = line("turn_context", 1, #"{"cwd":"/w/demo","approval_policy":"on-request","approvals_reviewer":"user"}"#)
        let call = item(2, #"{"type":"custom_tool_call","name":"exec","call_id":"c1","input":"await tools.exec_command({cmd:\"git push\",\"sandbox_permissions\":\"require_escalated\"});"}"#)
        #expect(try home.play([policy, start], processes: [server]).status == .working)
        #expect(try home.play([policy, start, call], processes: [server]).status == .needsYou)
        let git = ProcessRow(pid: 61, parent: 50, command: "git")
        #expect(try home.play([policy, start, call], processes: [server, git]).status == .working)
    }

    @Test func namesComeFromTheIndexAndTheFirstMessage() throws {
        let hello = event(1, #"{"type":"item_completed","item":{"type":"UserMessage","content":[{"type":"text","text":"<tag>\nAdd a button"}]}}"#)
        #expect(try Home().play([hello]).title == "Add a button")
        let home = Home()
        try home.write("session_index.jsonl", ["Old", "Buttons"].map { #"{"id":"\#(thread)","thread_name":"\#($0)"}"# + "\n" }.joined())
        #expect(try home.play([hello]).title == "Buttons")
    }

    @Test(arguments: [#"{"cwd":"/w","source":{"subagent":"review"}}"#, #"{"cwd":"/w","source":"cli","thread_source":"subagent"}"#])
    func subagentsStayHidden(meta: String) throws {
        let home = Home()
        try home.rollout([start], meta: meta)
        #expect(home.adapter.collect(home: home.path, now: now, processes: []).isEmpty)
    }

    @Test func ownersComeFromLockAndRolloutPaths() {
        #expect(CodexAdapter.owner(of: "/h/.codex/thread-writer-locks/\(thread).lock", pid: 7) == .init(id: thread, pid: 7))
        let path = "/h/.codex/sessions/2026/01/02/rollout-2026-01-02T00-00-00-\(thread).jsonl"
        #expect(CodexAdapter.owner(of: path, pid: 7) == .init(id: thread, path: path, pid: 7))
        #expect(CodexAdapter.owner(of: "/h/.codex/thread-writer-locks/.coordination.lock", pid: 7) == nil)
        #expect(CodexAdapter.owner(of: "/h/.codex/logs_2.sqlite", pid: 7) == nil)
    }

    @Test func scriptsBecomeActivityLines() {
        #expect(codexScript(#"text(await tools.apply_patch("*** Begin Patch\n*** Update File: /w/a/lib.rs\n@@"))"#)
            == Activity.line(tool: "apply_patch", detail: "/w/a/lib.rs"))
        #expect(codexScript(#"await tools.exec_command({"cmd": "echo \"a\" b"})"#) == Activity.line(tool: "exec_command", detail: #"echo "a" b"#))
        #expect(codexScript(#"await tools.view_image({path:"/w/shot.png"})"#) == Activity.line(tool: "view_image", detail: "/w/shot.png"))
        #expect(codexScript("text(1 + 1)") == "Running a script")
    }

    @Test func aHeldLockTiesAThreadToItsProcess() throws {
        // Its own thread, because tests running beside this one hold their rollouts open in the same process.
        let home = Home(id: "01900000-0000-7000-8000-000000000002")
        try home.rollout([start])
        let lock = "thread-writer-locks/\(home.id).lock"
        try home.write(lock, "")
        let me = ProcessRow(pid: getpid(), parent: 1, command: "/opt/codex")
        var adapter = CodexAdapter()
        let at = now
        func scan(after wait: Int) -> [Session] {
            adapter.scan(home: home.path, now: at + wait, processes: [me]).filter { $0.sessionID == home.id }
        }
        let fd = open("\(home.path)/.codex/\(lock)", O_RDONLY)
        let held = scan(after: 0)
        close(fd)
        #expect(held.map(\.pid) == [getpid()] && held.first?.status == .working)
        // The list of owners is kept for a second.
        #expect(scan(after: 999).count == 1)
        #expect(scan(after: 1000).isEmpty)
    }

    @Test func aDaemonThreadBelongsToTheWindowOpenedJustBeforeIt() throws {
        let born = 0x01a2_cd82_6172
        let id = "01a2cd82-6172-7a02-9d89-a37bb5c2c1e7"
        let windows: [CodexAdapter.Window] = [
            .init(pid: 1, cwd: "/x/a", started: born - 90000),
            .init(pid: 2, cwd: "/x/a", started: born - 3000),
            .init(pid: 3, cwd: "/x/a", started: born + 60000),
            .init(pid: 4, cwd: "/x/b", started: born - 100),
        ]
        #expect(CodexAdapter.window(windows, thread: id, cwd: "/x/a") == 2)
        #expect(CodexAdapter.window(windows, thread: id, cwd: "/x/b") == 4)
        #expect(CodexAdapter.window(windows, thread: id, cwd: "/x/c") == nil)
        #expect(CodexAdapter.window([windows[2]], thread: id, cwd: "/x/a") == 3)

        let home = Home()
        home.adapter.windows = [.init(pid: 9, cwd: "/w/demo", started: 1)]
        #expect(try home.play([start]).pid == 9)
        #expect(try home.play([start], processes: [.init(pid: 50, parent: 1, tty: "ttys001", command: "codex")]).pid == 50)
    }
}
