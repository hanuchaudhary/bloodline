import Foundation
import Testing
@testable import NotchCore

@Suite struct PeekTests {
    /// The '#' and '%' check that the path survives as a URI.
    private func temporary() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "peek #1%20 \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Runs `sql` in the `sqlite3` tool, which holds the database open until its input closes. Within one process SQLite
    /// would share the writer's memory map with the reader and hide writes to the -shm file.
    private func writer(_ path: String, _ sql: String) throws -> (process: Process, input: Pipe) {
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/sqlite3")
        process.arguments = [path]
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: Data("\(sql);\nselect 'ready';\n".utf8))
        var seen = ""
        while !seen.contains("ready") {
            let data = output.fileHandleForReading.availableData
            try #require(!data.isEmpty)
            seen += String(decoding: data, as: UTF8.self)
        }
        return (process, input)
    }

    private func snapshot(_ path: String) throws -> (Data, [Int]) {
        var st = stat()
        try #require(stat(path, &st) == 0)
        let times = [st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec, st.st_ctimespec.tv_sec, st.st_ctimespec.tv_nsec]
        return (try Data(contentsOf: URL(filePath: path)), times + [Int(st.st_size), Int(st.st_ino)])
    }

    @Test func liveDatabaseIsReadWithoutTouchingItsFiles() throws {
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.path(percentEncoded: false) + "/a.db"
        let live = try writer(path, "pragma journal_mode=wal; create table t(x); insert into t values('one'), ('two')")
        defer {
            try? live.input.fileHandleForWriting.close()
            live.process.waitUntilExit()
        }
        let files = [path, path + "-wal", path + "-shm"]
        let before = try files.map(snapshot)
        #expect(before[1].0.count > 0)

        #expect(Peek.rows(path, "select x from t order by x") == ["one", "two"])
        #expect(Peek.rows(path, "select count(*) from t") == ["2"])
        #expect(Peek.rows(path, "insert into t values('three')") == nil)

        for (old, new) in zip(before, try files.map(snapshot)) {
            #expect(old.0 == new.0)
            #expect(old.1 == new.1)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).count == 3)
    }

    @Test func closedDatabaseIsReadWithoutCreatingFiles() throws {
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let root = folder.path(percentEncoded: false)
        let closed = try writer(root + "/a.db", "pragma journal_mode=wal; create table t(x); insert into t values(7)")
        try closed.input.fileHandleForWriting.close()
        closed.process.waitUntilExit()
        for side in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: root + "/a.db" + side) }
        #expect(Peek.rows(root + "/a.db", "select x from t") == ["7"])
        #expect(Peek.rows(root + "/none.db", "select 1") == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root) == ["a.db"])
    }

    @Test func thisProcess() throws {
        let folder = try temporary()
        defer { try? FileManager.default.removeItem(at: folder) }
        let part = folder.lastPathComponent
        let fd = open(folder.path(percentEncoded: false) + "/held.txt", O_CREAT | O_RDWR, 0o600)
        let held = Peek.openFiles(getpid(), containing: part)
        close(fd)
        #expect(held.count == 1 && held[0].hasSuffix("/held.txt"))
        #expect(Peek.openFiles(getpid(), containing: part).isEmpty)
        #expect(Peek.workingDirectory(getpid()) == FileManager.default.currentDirectoryPath)
        let age = Int(Date().timeIntervalSince1970 * 1000) - Peek.started(getpid())
        #expect(age >= 0 && age < 3_600_000)
    }

    @Test func missingProcess() {
        #expect(Peek.openFiles(-5, containing: "/").isEmpty)
        #expect(Peek.workingDirectory(-5) == "")
        #expect(Peek.started(-5) == 0)
    }
}
