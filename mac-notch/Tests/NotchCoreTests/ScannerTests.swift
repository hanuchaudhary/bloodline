import Foundation
import Synchronization
import Testing
@testable import NotchCore

private final class Script: Sendable {
    let polls = Mutex(0)
}

/// Answers the next list on each poll, then repeats the last.
private struct FakeAdapter: AgentAdapter {
    let lists: [[Session]]
    var script = Script()
    private var next = 0

    init(_ lists: [[Session]], script: Script = Script()) {
        self.lists = lists
        self.script = script
    }

    mutating func scan(home: String, now: Int, processes: [ProcessRow]) -> [Session] {
        script.polls.withLock { $0 += 1 }
        defer { next = min(next + 1, lists.count - 1) }
        return lists[next]
    }
}

private func session(_ id: String, _ status: Status, since: Int = 1, _ provider: Provider = .claude) -> Session {
    Session(provider: provider, sessionID: id, title: id, cwd: "/x", status: status, since: since)
}

@Suite struct ScannerTests {
    @Test func sortsAllProvidersByUrgencyThenNewest() async {
        let scanner = Scanner(home: "/x", adapters: [
            FakeAdapter([[session("idle", .idle, since: 9), session("old", .working, since: 1)]]),
            FakeAdapter([[session("new", .working, since: 5, .codex), session("ask", .needsYou, .codex)]]),
        ])
        #expect(await scanner.scan().map(\.sessionID) == ["ask", "new", "old", "idle"])
    }

    @Test func yieldsOnlyChanges() async {
        let a = [session("a", .working)], b = [session("a", .done, since: 2)]
        let script = Script()
        var seen: [[Session]] = []
        for await sessions in Scanner(home: "/x", adapters: [FakeAdapter([a, a, a, b], script: script)]).snapshots() {
            seen.append(sessions)
            if seen.count == 2 { break }
        }
        #expect(seen == [a, b])
        #expect(script.polls.withLock { $0 } == 4)
    }

    @Test func pollsFasterWhileBusyAndStopsWithItsConsumer() async throws {
        func polls(_ status: Status) async throws -> (during: Int, after: Int) {
            let script = Script()
            let scanner = Scanner(home: "/x", adapters: [FakeAdapter([[session("a", status)]], script: script)])
            let consumer = Task { for await _ in scanner.snapshots() {} }
            try await Task.sleep(for: .milliseconds(900))
            consumer.cancel()
            await consumer.value
            try await Task.sleep(for: .milliseconds(50))
            let during = script.polls.withLock { $0 }
            try await Task.sleep(for: .milliseconds(1300))
            return (during, script.polls.withLock { $0 })
        }
        async let busy = polls(.failed)
        async let quiet = polls(.done)
        let (b, q) = try await (busy, quiet)
        #expect(b.during >= 2 && b.during <= 4)
        #expect(q.during == 1)
        #expect(b.during == b.after && q.during == q.after)
    }
}
