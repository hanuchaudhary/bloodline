import Foundation
import Testing
@testable import NotchCore

private let user = #"{"id":"1","type":"user","content":[{"text":"hi"}]}"# + "\n" + #"{"$set":{"lastUpdated":"z"}}"# + "\n"
private func reply(_ calls: String = "") -> String { #"{"id":"2","type":"gemini","content":""\#(calls)}"# + "\n" }
private func call(_ name: String, _ status: String) -> String {
    reply(#","toolCalls":[{"id":"c","name":"\#(name)","args":{"file_path":"/w/a.ts"},"status":"\#(status)"}]"#)
}

final class GeminiTests {
    private let home = NSTemporaryDirectory() + "gemini-" + UUID().uuidString
    private let processes = [
        ProcessRow(pid: 5, parent: 1, tty: "ttys002", command: "gemini"),
        ProcessRow(pid: 6, parent: 5, tty: "ttys002", command: "gemini"),
    ]

    deinit { try? FileManager.default.removeItem(atPath: home) }

    /// Files are dated at the epoch, so `now` is also their age.
    private func scan(_ file: String, _ text: String, now: Int = 1000) throws -> [Session] {
        let project = home + "/.gemini/tmp/app"
        let path = "\(project)/chats/\(file)"
        try FileManager.default.createDirectory(atPath: project + "/chats", withIntermediateDirectories: true)
        try Data("/w/app\n".utf8).write(to: URL(filePath: project + "/.project_root"))
        try Data(text.utf8).write(to: URL(filePath: path))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: path)
        var adapter = GeminiAdapter()
        return adapter.scan(home: home, now: now, processes: processes)
    }

    private func one(_ messages: String) throws -> Session {
        try #require(scan("session-a.jsonl", #"{"sessionId":"g1","projectHash":"x","kind":"main"}"# + "\n" + messages).first)
    }

    @Test func statuses() throws {
        #expect(try one("") == Session(provider: .gemini, sessionID: "g1", title: "app", cwd: "/w/app", status: .idle, since: 0, pid: 5))
        #expect(try one(user).activity == "Thinking")
        let tool = try one(user + call("read_file", "scheduled"))
        #expect(tool.status == .working)
        #expect(tool.activity == "Reading a.ts")
        #expect(try one(call("read_file", "success")).activity == "Thinking")
        #expect(try one(call("read_file", "cancelled")).status == .done)
        #expect(try one(call("read_file", "awaiting_approval")).activity == "Needs permission: Reading a.ts")
        let question = try one(call("ask_user", "scheduled"))
        #expect(question.status == .needsYou)
        #expect(question.activity == "Waiting for your answer")
        #expect(try one(user + reply()).status == .done)
        #expect(try one(user + #"{"$rewindTo":"1"}"# + "\n").status == .done)
        #expect(try one(#"{"id":"3","type":"error","content":"x"}"# + "\n").status == .failed)
    }

    @Test func legacyQuietAndOldFiles() throws {
        let legacy = #"{"sessionId":"g0","summary":"Fix it","messages":[{"id":"1","type":"user","content":"hi"}]}"#
        let s = try #require(scan("session-b.json", legacy).first)
        #expect(s.title == "Fix it")
        #expect(s.status == .working)
        #expect(try scan("session-b.json", legacy, now: 400_000).first?.status == .done)
        #expect(try scan("session-b.json", legacy, now: 50_000_000).isEmpty)
    }

    @Test func subagentsAndMissingProcessesHaveNoSession() throws {
        #expect(try scan("session-c.jsonl", #"{"sessionId":"g2","kind":"subagent"}"# + "\n").isEmpty)
        var adapter = GeminiAdapter()
        #expect(adapter.scan(home: home, now: 1, processes: []).isEmpty)
    }
}
