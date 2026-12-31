import Foundation
import Testing
@testable import NotchCore

private func row(_ pid: Int32, _ parent: Int32, _ tty: String, _ command: String) -> ProcessRow {
    ProcessRow(pid: pid, parent: parent, tty: tty, command: command)
}

@Suite struct JumpTests {
    @Test func findsITermThroughItsServer() {
        let table = [
            row(10, 1, "", "/Applications/iTerm.app/Contents/MacOS/iTerm2"),
            row(11, 10, "", "/Users/x/Library/Application Support/iTerm2/iTermServer-3.7.10"),
            row(12, 11, "ttys003", "/usr/bin/login"),
            row(13, 12, "ttys003", "-zsh"),
            row(14, 13, "ttys003", "claude"),
        ]
        #expect(Jump.plan(pid: 14, processes: table)
            == .init(targets: [.init(kind: .iterm, app: "/Applications/iTerm.app", tty: "ttys003")]))
    }

    @Test func picksATabInTerminalAndOnlyTheAppElsewhere() {
        let code = "/Applications/Visual Studio Code.app"
        let table = [
            row(10, 1, "", "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"),
            row(11, 10, "ttys001", "codex"),
            row(20, 1, "", code + "/Contents/MacOS/Electron"),
            row(21, 20, "", code + "/Contents/Frameworks/Code Helper (Plugin).app/Contents/MacOS/Code Helper (Plugin)"),
            row(22, 21, "ttys002", "/bin/zsh"),
            row(23, 22, "ttys002", "gemini"),
        ]
        #expect(Jump.plan(pid: 11, processes: table).targets.first?.kind == .terminal)
        #expect(Jump.plan(pid: 23, processes: table) == .init(targets: [.init(kind: .app, app: code, tty: "ttys002")]))
    }

    @Test func looksUpTmuxClientsForAPane() {
        let table = [
            row(10, 1, "", "/Applications/iTerm.app/Contents/MacOS/iTerm2"),
            row(12, 10, "ttys003", "-zsh"),
            row(13, 12, "ttys003", "tmux"),
            row(20, 1, "", "/opt/homebrew/bin/tmux"),
            row(21, 20, "ttys009", "-zsh"),
            row(22, 21, "ttys009", "claude"),
        ]
        let client = Jump.Target(kind: .iterm, app: "/Applications/iTerm.app", tty: "ttys003")
        #expect(Jump.plan(pid: 22, processes: table) == .init(targets: [client], pane: "ttys009"))
        #expect(Jump.plan(pid: 22, processes: Array(table[3...])) == .init())
    }

    @Test(arguments: [0, 1, 5, 6, 99] as [Int32])
    func goesNowhereWithoutAnOwner(pid: Int32) {
        let table = [
            row(5, 1, "", "/Users/x/Library/Claude/claude.app/Contents/MacOS/claude"),
            row(6, 7, "ttys001", "a"),
            row(7, 6, "ttys001", "b"),
        ]
        #expect(Jump.plan(pid: pid, processes: table) == .init())
    }

    @Test func refusesATTYThatIsNotPlain() {
        for bad in ["", "ttys", "ttys1\" & x", "ttys00a", "ttys001\n", "ttys٣", "console", "ttys123456789"] {
            #expect(Jump.plainTTY(bad) == "")
        }
        #expect(Jump.plainTTY("ttys012") == "ttys012")
    }

    /// What a jump would do, with `answer` standing in for the programs it runs.
    private func trace(_ plan: Jump.Plan, answer: ([String]) -> String?) -> [String] {
        var log: [String] = []
        Jump.follow(plan, run: { command in
            log.append(command[0] == "tmux" ? "tmux \(command[1])" : "osascript \(command.last!)")
            return answer(command)
        }, open: { log.append("open \($0)") })
        return log
    }

    @Test func opensTheAppWhenAutomationIsRefused() {
        let plan = Jump.Plan(targets: [.init(kind: .iterm, app: "/A b.app", tty: "ttys003")])
        #expect(trace(plan) { _ in "" } == ["osascript /dev/ttys003"])
        #expect(trace(plan) { _ in nil } == ["osascript /dev/ttys003", "open /A b.app"])
        #expect(trace(.init()) { _ in "" } == [])
    }

    @Test func anUnsafeTTYNeverReachesAppleScript() {
        let plan = Jump.Plan(targets: [.init(kind: .terminal, app: "/A.app", tty: "ttys1\" x")])
        #expect(trace(plan) { _ in "" } == ["open /A.app"])
    }

    @Test func followsTheTmuxClientThatShowsThePane() {
        let one = Jump.Target(kind: .terminal, app: "/A.app", tty: "ttys001")
        let two = Jump.Target(kind: .app, app: "/B.app", tty: "ttys002")
        let plan = Jump.Plan(targets: [one, two], pane: "ttys009")
        #expect(trace(plan) { command in
            switch command[1] {
            case "list-panes": "/dev/ttys001 %1 $0\n/dev/ttys009 %4 $1\n"
            case "list-clients": "/dev/ttys002\n"
            default: ""
            }
        } == ["tmux list-panes", "tmux list-clients", "tmux select-window", "tmux select-pane", "open /B.app"])
        #expect(trace(plan) { _ in nil } == ["tmux list-panes"])
        #expect(trace(.init(targets: [one], pane: "ttys009")) { $0[0] == "tmux" ? nil : "" }
            == ["tmux list-panes", "osascript /dev/ttys001"])
    }

    @Test func terminalScriptCompiles() throws { #expect(try compiles(Jump.terminalScript)) }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: "/Applications/iTerm.app")))
    func itermScriptCompiles() throws { #expect(try compiles(Jump.itermScript)) }

    private func compiles(_ script: String) throws -> Bool {
        let output = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).scpt")
        defer { try? FileManager.default.removeItem(at: output) }
        let process = try Process.run(URL(filePath: "/usr/bin/osacompile"), arguments: ["-e", script, "-o", output.path])
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}
