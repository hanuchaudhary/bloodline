import Foundation
import Testing
@testable import NotchCore

@Suite struct ProcessesTests {
    @Test func listsThisProcess() throws {
        let row = try #require(Processes.list().first { $0.pid == getpid() })
        #expect(row.parent == getppid())
        #expect(row.command.hasPrefix("/"))
    }

    @Test func agreesWithPS() throws {
        let ps = Process(), pipe = Pipe()
        ps.executableURL = URL(filePath: "/bin/ps")
        ps.arguments = ["-axo", "pid=,ppid=,tty="]
        ps.standardOutput = pipe
        try ps.run()
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        ps.waitUntilExit()
        let rows = Dictionary(uniqueKeysWithValues: Processes.list().map { ($0.pid, $0) })
        var shared = 0, same = 0
        for line in text.split(separator: "\n") {
            let words = line.split(separator: " ")
            guard words.count == 3, let pid = Int32(words[0]), let row = rows[pid] else { continue }
            shared += 1
            if String(row.parent) == words[1] && row.tty == (words[2] == "??" ? "" : words[2]) { same += 1 }
        }
        #expect(shared > 10)
        #expect(same >= shared - 3)     // A process may be adopted between the two reads.
    }

    @Test func keepsAgentsAndTheirChildren() {
        let all = [
            ProcessRow(pid: 1, parent: 0, command: "/sbin/launchd"),
            ProcessRow(pid: 5, parent: 1, command: "/opt/bin/codex"),
            ProcessRow(pid: 6, parent: 5, command: "/bin/zsh"),
            ProcessRow(pid: 7, parent: 6, command: "/bin/ls"),
            ProcessRow(pid: 8, parent: 1, command: "/x/claude/versions/2.1"),
        ]
        #expect(Processes.relevant(all).map(\.pid) == [5, 6, 8])
    }

    @Test func scriptIsTheFirstPlainArgument() {
        func bytes(_ count: Int32, _ text: String) -> ArraySlice<UInt8> {
            withUnsafeBytes(of: count) { Array($0) }[...] + Array(text.utf8)
        }
        #expect(Processes.script(arguments: bytes(4, "/bin/node\0\0\0node\0--flag\0/opt/My Tools/gemini\0x\0")) == "/opt/My Tools/gemini")
        #expect(Processes.script(arguments: bytes(1, "/bin/node\0\0node\0HOME=/x\0")) == nil)
        #expect(Processes.script(arguments: bytes(9, "/bin/node\0")) == nil)
        #expect(Processes.script(arguments: []) == nil)
    }
}
