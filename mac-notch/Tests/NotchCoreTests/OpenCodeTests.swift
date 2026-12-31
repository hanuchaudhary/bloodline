import Foundation
import SQLite3
import Testing
@testable import NotchCore

private let schema = """
    pragma journal_mode=wal;
    create table session(id text, parent_id text, directory text, title text, time_created integer, time_updated integer, time_archived integer);
    create table message(id text, session_id text, time_created integer, time_updated integer, data text);
    create table part(id text, message_id text, session_id text, time_created integer, time_updated integer, data text);
    """

private let schemaV2 = """
    create table session_v2(id text, parent_id text, directory text, title text, time_created integer, time_updated integer, time_archived integer, time_suspended integer, time_idle integer, idle_outcome text);
    create table session_message(id text, session_id text, type text, seq integer, time_created integer, time_updated integer, data text);
    """

private let rowsV2 = """
    insert into session_v2 values('done', null, '/w/demo', 'Done one', 1, 100, null, null, 110, 'succeeded');
    insert into session_v2 values('fail', null, '/w/demo', 'Bad one', 1, 90, null, null, 95, 'failed');
    insert into session_v2 values('idle', null, '/w/demo', null, 1, 80, null, null, null, null);
    insert into session_v2 values('work', null, '/w/demo', 'Busy one', 1, 70, null, 65, null, null);
    insert into session_message values('m1', 'work', 'assistant', 1, 66, 67, '{"content":[{"type":"tool","name":"shell","time":{"created":67},"state":{"status":"running","input":{"command":"npm test"}}}],"time":{"created":66}}');
    insert into session_v2 values('ask', null, '/w/demo', 'Asking', 1, 60, null, 55, null, null);
    insert into session_message values('m2', 'ask', 'assistant', 1, 56, 57, '{"content":[{"type":"tool","name":"question","time":{"created":57},"state":{"status":"running","input":{"questions":[]}}}],"time":{"created":56}}');
    insert into session_v2 values('child', 'work', '/w/demo', 'Child', 1, 70, null, 65, null, null);
    insert into session_v2 values('old', null, '/w/demo', 'Archived', 1, 70, 71, null, null, null);
    """

private let rowsV1 = """
    insert into session values('done', null, '/w/demo', 'Same id', 1, 100, null);
    insert into session values('v1-work', null, '/w/demo', 'V1 busy', 1, 50, null);
    insert into message values('a', 'v1-work', 40, 41, '{"role":"assistant","time":{"created":40}}');
    insert into part values('p', 'a', 'v1-work', 42, 42, '{"type":"tool","tool":"read","state":{"status":"running","input":{"filePath":"/w/demo/a.ts"}}}');
    insert into session values('v1-done', null, '/w/demo', 'New session - 2026', 1, 49, null);
    insert into message values('b', 'v1-done', 40, 45, '{"role":"assistant","finish":"stop","time":{"created":40,"completed":45}}');
    insert into session values('v1-fail', null, '/w/demo', 'V1 bad', 1, 48, null);
    insert into message values('c', 'v1-fail', 40, 45, '{"role":"assistant","error":{"name":"APIError"},"time":{"created":40,"completed":45}}');
    """

/// A home folder with an OpenCode database, deleted with the object.
private final class OpenCodeHome {
    let path = FileManager.default.temporaryDirectory.appending(path: "opencode-\(UUID().uuidString)").path

    init(_ sql: String) throws {
        try FileManager.default.createDirectory(atPath: path + "/.local/share/opencode", withIntermediateDirectories: true)
        try run(sql)
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }

    func run(_ sql: String) throws {
        var db: OpaquePointer?
        try #require(sqlite3_open(path + "/.local/share/opencode/opencode.db", &db) == SQLITE_OK)
        defer { sqlite3_close(db) }
        try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }
}

@Suite struct OpenCodeTests {
    private let process = ProcessRow(pid: getpid(), parent: 1, tty: "ttys001", command: "/opt/bin/opencode")

    private func scan(_ adapter: inout OpenCodeAdapter, _ home: OpenCodeHome, now: Int = 1000) -> [String: Session] {
        let sessions = adapter.scan(home: home.path, now: now, processes: [process])
        return Dictionary(uniqueKeysWithValues: sessions.map { ($0.sessionID, $0) })
    }

    @Test func statesFromBothLayouts() throws {
        let home = try OpenCodeHome(schema + schemaV2 + rowsV2 + rowsV1)
        var adapter = OpenCodeAdapter()
        let found = scan(&adapter, home)
        #expect(found.count == 8)
        #expect(found["done"]?.status == .done)
        #expect(found["done"]?.title == "Done one")
        #expect(found["done"]?.since == 110)
        #expect(found["fail"]?.status == .failed)
        #expect(found["idle"]?.status == .idle)
        #expect(found["idle"]?.title == "demo")
        #expect(found["work"]?.status == .working)
        #expect(found["work"]?.activity == Activity.line(tool: "shell", detail: "npm test"))
        #expect(found["work"]?.since == 65)
        #expect(found["ask"]?.status == .needsYou)
        #expect(found["ask"]?.since == 57)
        #expect(found["v1-work"]?.status == .working)
        #expect(found["v1-work"]?.activity == Activity.line(tool: "read", detail: "/w/demo/a.ts"))
        #expect(found["v1-done"]?.status == .done)
        #expect(found["v1-done"]?.title == "demo")
        #expect(found["v1-done"]?.since == 45)
        #expect(found["v1-fail"]?.status == .failed)
    }

    @Test func seesAWriteBetweenPolls() throws {
        let home = try OpenCodeHome(schema + schemaV2 + rowsV2)
        var adapter = OpenCodeAdapter()
        #expect(scan(&adapter, home)["work"]?.status == .working)
        try home.run("update session_v2 set time_suspended = null, time_idle = 200, idle_outcome = 'interrupted' where id = 'work'")
        #expect(scan(&adapter, home)["work"]?.status == .done)
    }

    @Test func readsADatabaseWithOnlyTheOldLayout() throws {
        let home = try OpenCodeHome(schema + rowsV1)
        var adapter = OpenCodeAdapter()
        #expect(scan(&adapter, home).count == 4)
    }

    @Test func silentVersion1TurnGoesStale() throws {
        let home = try OpenCodeHome(schema + rowsV1)
        var adapter = OpenCodeAdapter()
        #expect(scan(&adapter, home)["v1-work"]?.status == .working)
        #expect(scan(&adapter, home, now: 1_900_000)["v1-work"]?.status == .done)
    }

    @Test func namesTheProcessInTheSessionFolder() throws {
        let cwd = Peek.workingDirectory(getpid())
        let home = try OpenCodeHome(schema + schemaV2 + rowsV2
            + "insert into session_v2 values('here', null, '\(cwd)', 'Here', 1, 100, null, null, 110, 'succeeded');")
        var adapter = OpenCodeAdapter()
        let found = scan(&adapter, home)
        #expect(found["here"]?.pid == getpid())
        #expect(found["done"]?.pid == 0)
    }

    @Test func showsNothingWithoutAProcessOrDatabase() throws {
        let home = try OpenCodeHome(schema + schemaV2 + rowsV2)
        var adapter = OpenCodeAdapter()
        #expect(adapter.scan(home: home.path, now: 1000, processes: []).isEmpty)
        #expect(adapter.scan(home: "/nonexistent", now: 1000, processes: [process]).isEmpty)
    }
}
