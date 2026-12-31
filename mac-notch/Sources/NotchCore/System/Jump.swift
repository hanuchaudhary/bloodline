import AppKit

/// Brings the terminal or app that owns an agent to the front.
public enum Jump {
    enum Kind {
        /// Select the iTerm2 session on `tty`.
        case iterm
        /// Select the Terminal tab on `tty`.
        case terminal
        /// Bring the app forward, nothing finer.
        case app
    }

    struct Target: Equatable {
        var kind: Kind
        /// Bundle path such as `/Applications/iTerm.app`.
        var app: String
        /// Such as `ttys003`; empty when unknown.
        var tty: String
    }

    struct Plan: Equatable {
        /// Where to go. Empty when no GUI app owns the agent. Inside tmux, one entry per attached client.
        var targets: [Target] = []
        /// The agent's tmux pane tty; empty outside tmux.
        var pane = ""
    }

    /// Brings the agent's terminal forward, in the background. Does nothing when no app owns it.
    public static func to(pid: Int32) {
        DispatchQueue.global(qos: .userInitiated).async {
            follow(plan(pid: pid, processes: Processes.list()), run: run, open: open)
        }
    }

    /// Works out where the agent lives, from the process table alone.
    static func plan(pid: Int32, processes: [ProcessRow]) -> Plan {
        let table = Dictionary(processes.map { ($0.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let (target, tty, tmux) = walk(pid, table)
        if let target { return Plan(targets: [target]) }
        guard tmux, !tty.isEmpty else { return Plan() }
        // The tmux server has no terminal of its own: the clients attached to it do.
        let clients = processes
            .filter { isTmux($0) && $0.parent > 1 && !plainTTY($0.tty).isEmpty }
            .compactMap { walk($0.pid, table).target }
        return clients.isEmpty ? Plan() : Plan(targets: clients, pane: tty)
    }

    /// Follows the parents of `pid`. Answers the owning app, if any, and whether the walk met a tmux server.
    private static func walk(_ pid: Int32, _ table: [Int32: ProcessRow]) -> (target: Target?, tty: String, tmux: Bool) {
        var app = "", tty = "", tmux = false, next = pid
        // The step limit ends a cycle made by pid reuse while the table was read.
        for step in 0..<64 {
            guard next > 1, let row = table[next] else { break }
            if tty.isEmpty { tty = plainTTY(row.tty) }
            // An agent binary can itself sit in a bundle outside /Applications that has no window.
            if let bundle = bundle(of: row.command), step > 0 || bundle.contains("/Applications/") { app = bundle }
            if isTmux(row) && row.parent <= 1 { tmux = true }
            next = row.parent
        }
        guard !app.isEmpty else { return (nil, tty, tmux) }
        let kind: Kind = switch (app as NSString).lastPathComponent {
        case _ where tty.isEmpty: .app
        case "iTerm.app", "iTerm2.app": .iterm
        case "Terminal.app": .terminal
        default: .app
        }
        return (Target(kind: kind, app: app, tty: tty), tty, tmux)
    }

    /// Accepts only `ttys` plus digits, since the name reaches AppleScript; anything else becomes empty.
    static func plainTTY(_ tty: String) -> String {
        tty.wholeMatch(of: /ttys[0-9]{1,8}/) == nil ? "" : tty
    }

    /// Outermost bundle of an executable path, so a helper app resolves to the app that ships it.
    private static func bundle(of command: String) -> String? {
        guard command.hasPrefix("/"), let range = command.range(of: ".app/Contents/") else { return nil }
        return command[..<range.lowerBound] + ".app"
    }

    private static func isTmux(_ row: ProcessRow) -> Bool { row.name == "tmux" || row.name.hasPrefix("tmux:") }

    /// `run` answers a command's output, or nil when it fails.
    static func follow(_ plan: Plan, run: ([String]) -> String?, open: (String) -> Void) {
        func go(_ target: Target) {
            let script: String? = switch target.kind {
            case .iterm: itermScript
            case .terminal: terminalScript
            case .app: nil
            }
            let tty = plainTTY(target.tty)
            // A refused Automation prompt makes osascript fail, and opening the app needs no permission.
            if let script, !tty.isEmpty, run(["/usr/bin/osascript", "-e", script, "/dev/" + tty]) != nil { return }
            open(target.app)
        }

        guard !plan.pane.isEmpty else { plan.targets.first.map(go); return }
        let panes = run(["tmux", "list-panes", "-a", "-F", "#{pane_tty} #{pane_id} #{session_id}"]) ?? ""
        guard let pane = panes.split(separator: "\n").map({ $0.split(separator: " ").map(String.init) })
            .first(where: { $0.count == 3 && $0[0] == "/dev/" + plan.pane })
        else {
            if plan.targets.count == 1 { go(plan.targets[0]) }
            return
        }
        let clients = run(["tmux", "list-clients", "-t", pane[2], "-F", "#{client_tty}"]) ?? ""
        guard let client = clients.split(separator: "\n").first,
              let target = plan.targets.first(where: { "/dev/" + $0.tty == client }) else { return }
        _ = run(["tmux", "select-window", "-t", pane[1]])
        _ = run(["tmux", "select-pane", "-t", pane[1]])
        go(target)
    }

    /// macOS attributes the Automation request of a child `osascript` to this app, and unlike NSAppleScript it does
    /// not need the main thread.
    private static func run(_ command: [String]) -> String? {
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = command
        var environment = ProcessInfo.processInfo.environment
        environment["PATH", default: "/usr/bin:/bin"] += ":/opt/homebrew/bin:/usr/local/bin:/opt/local/bin"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    private static func open(_ app: String) {
        NSWorkspace.shared.openApplication(at: URL(filePath: app), configuration: .init())
    }

    static let itermScript = """
        on run argv
            set wanted to item 1 of argv
            if application id "com.googlecode.iterm2" is not running then error "not running"
            tell application id "com.googlecode.iterm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is wanted then
                                select w
                                select t
                                select s
                                activate
                                return
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            error "no such session"
        end run
        """

    static let terminalScript = """
        on run argv
            set wanted to item 1 of argv
            if application id "com.apple.Terminal" is not running then error "not running"
            tell application id "com.apple.Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is wanted then
                            set selected of t to true
                            set index of w to 1
                            activate
                            return
                        end if
                    end repeat
                end repeat
            end tell
            error "no such tab"
        end run
        """
}
