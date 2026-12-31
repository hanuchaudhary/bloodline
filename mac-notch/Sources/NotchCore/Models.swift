import Foundation

/// The agent CLI that owns a session.
public enum Provider: String, Codable, CaseIterable, Sendable {
    case claude, codex, opencode, copilot, gemini

    public var name: String {
        switch self {
        case .claude: "Claude"
        case .codex: "Codex"
        case .opencode: "OpenCode"
        case .copilot: "Copilot"
        case .gemini: "Gemini"
        }
    }
}

/// What a session is doing, most urgent first.
public enum Status: Int, Comparable, Sendable {
    /// Blocked until the user answers a question or a permission prompt.
    case needsYou
    case failed
    case working
    /// The last turn finished and the user has not replied.
    case done
    /// Open, with no turn yet.
    case idle

    public static func < (a: Status, b: Status) -> Bool { a.rawValue < b.rawValue }
}

/// One live agent session. Times are Unix milliseconds.
public struct Session: Equatable, Identifiable, Sendable {
    public var provider: Provider
    /// Unique within its provider.
    public var sessionID: String
    /// Never empty; falls back to the project folder's name.
    public var title: String
    public var cwd: String
    public var status: Status
    /// Such as `Running tests`; empty when unknown.
    public var activity: String
    /// When `status` last changed.
    public var since: Int
    /// The process whose terminal shows the session, 0 when unknown.
    public var pid: Int32

    public var id: String { "\(provider.rawValue):\(sessionID)" }

    public init(provider: Provider, sessionID: String, title: String, cwd: String, status: Status, activity: String = "", since: Int, pid: Int32 = 0) {
        self.provider = provider
        self.sessionID = sessionID
        self.title = title
        self.cwd = cwd
        self.status = status
        self.activity = activity
        self.since = since
        self.pid = pid
    }
}

/// One row of the process table.
public struct ProcessRow: Equatable, Sendable {
    public var pid: Int32
    public var parent: Int32
    /// Such as `ttys003`; empty without a terminal.
    public var tty: String
    /// Executable path, or the script's path for a Node or Bun program.
    public var command: String

    public var name: String { (command as NSString).lastPathComponent }

    public init(pid: Int32, parent: Int32, tty: String = "", command: String) {
        self.pid = pid
        self.parent = parent
        self.tty = tty
        self.command = command
    }
}

public enum Look: String, Codable, Sendable { case black, glass }

public struct Settings: Codable, Equatable, Sendable {
    public var look = Look.glass
    public var hidden: Set<Provider> = []
    public init() {}
}

/// Finds the live sessions of one provider. Strictly read-only, and never throws: anything unreadable is skipped.
public protocol AgentAdapter {
    /// `now` is in Unix milliseconds. Keeps what it learned between calls, so an unchanged poll is cheap.
    mutating func scan(home: String, now: Int, processes: [ProcessRow]) -> [Session]
}
