import Foundation
import Testing
@testable import NotchCore

private let ask = #"{"type":"user","message":{"role":"user","content":"do it"}}"# + "\n"
private let bash = #"{"message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"make","description":"Build the app"}}]},"type":"assistant"}"# + "\n"
private let result = #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"ok"}]}}"# + "\n"
private let text = #"{"message":{"role":"assistant","content":[{"type":"text","text":"Done."}]},"type":"assistant"}"# + "\n"

final class ClaudeTests {
    private let home = NSTemporaryDirectory() + "claude-" + UUID().uuidString
    private var adapter = ClaudeAdapter()

    deinit { try? FileManager.default.removeItem(atPath: home) }

    private func write(_ path: String, _ text: String) throws {
        let url = URL(filePath: "\(home)/.claude/\(path)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Not atomic, so a growing transcript keeps its inode.
        try Data(text.utf8).write(to: url)
    }

    /// Writes the session file and transcript, then scans.
    private func scan(_ extra: String, log: String = "", now: Int = 1000, command: String = "/bin/claude") throws -> [Session] {
        try write("sessions/7.json", #"{"pid":7,"sessionId":"s1","cwd":"/w/my.app","startedAt":10,"statusUpdatedAt":20,\#(extra)}"#)
        if !log.isEmpty { try write("projects/-w-my-app/s1.jsonl", log) }
        return adapter.scan(home: home, now: now, processes: [ProcessRow(pid: 7, parent: 1, tty: "ttys001", command: command)])
    }

    private func one(_ extra: String, log: String = "") throws -> Session {
        adapter = ClaudeAdapter()
        return try #require(scan(extra, log: log).first)
    }

    @Test func withoutATurnIsIdle() throws {
        let s = try one(#""status":"idle""#)
        #expect(s == Session(provider: .claude, sessionID: "s1", title: "my.app", cwd: "/w/my.app", status: .idle, since: 20, pid: 7))
    }

    @Test func busyShowsToolThenThinking() throws {
        let busy = #""status":"busy","name":"tidy-fox""#
        let a = try #require(scan(busy, log: ask + bash).first)
        #expect(a.status == .working)
        #expect(a.activity == "Build the app")
        #expect(a.title == "tidy-fox")
        let more = ask + bash + result + #"{"type":"ai-title","aiTitle":"Build it"}"# + "\n" + #"{"type":"assist"#
        let b = try #require(scan(busy, log: more, now: 2000).first)
        #expect(b.activity == "Thinking")
        #expect(b.title == "Build it")
        #expect(b.since == 20)
        #expect(try scan(busy + #","nameSource":"user""#).first?.title == "tidy-fox")
    }

    @Test func idleAfterATurnIsDoneOrFailed() throws {
        let s = try one(#""status":"idle""#, log: ask + text)
        #expect(s.status == .done)
        #expect(s.activity == "")
        let error = text.replacing(#""type":"assistant""#, with: #""isApiErrorMessage":true,"type":"assistant""#)
        #expect(try one(#""status":"idle""#, log: ask + error).status == .failed)
    }

    @Test func waitingNeedsYou() throws {
        let s = try one(#""status":"waiting","waitingFor":"permission prompt""#, log: ask + bash)
        #expect(s.status == .needsYou)
        #expect(s.activity == "Needs permission: Build the app")
        let question = try one(#""status":"busy""#, log: ask + bash.replacing("Bash", with: "AskUserQuestion"))
        #expect(question.status == .needsYou)
        #expect(question.activity == "Waiting for your answer")
        #expect(try one(#""status":"waiting","waitingFor":"dialog open""#, log: ask + text).status == .done)
    }

    @Test func sidechainAndBrokenLinesAreSkipped() throws {
        let side = bash.replacing(#"{"message""#, with: #"{"isSidechain":true,"message""#)
        #expect(try one(#""status":"busy""#, log: ask + "{oops\n" + side).activity == "Thinking")
    }

    @Test func deadReusedAndMissingAreDropped() throws {
        #expect(adapter.scan(home: home, now: 1, processes: []).isEmpty)
        #expect(try scan(#""status":"idle""#).count == 1)
        #expect(try scan(#""status":"idle""#, command: "/bin/zsh").isEmpty)
        #expect(adapter.scan(home: home, now: 1, processes: []).isEmpty)
    }

    @Test func transcriptInAnotherFolderIsFound() throws {
        try write("projects/-elsewhere/s1.jsonl", ask)
        #expect(try one(#""status":"idle""#).status == .done)
    }
}
