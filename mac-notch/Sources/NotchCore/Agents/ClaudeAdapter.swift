import Foundation

/// Claude Code sessions, read from `~/.claude/sessions/<pid>.json` and the session transcripts.
public struct ClaudeAdapter: AgentAdapter {
    private var tracks: [String: Track] = [:]

    public init() {}

    public mutating func scan(home: String, now: Int, processes: [ProcessRow]) -> [Session] {
        let dir = home + "/.claude/sessions"
        var live: [String: Track] = [:]
        var sessions: [Session] = []
        for file in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where file.hasSuffix(".json") {
            guard let data = FileManager.default.contents(atPath: "\(dir)/\(file)") else { continue }
            let entry = Entry(JSON(data))
            guard !entry.id.isEmpty, !entry.spare, !entry.kind.hasPrefix("daemon"),
                  let process = processes.first(where: { Int($0.pid) == entry.pid }),
                  // Any other program means the pid was reused after a crash.
                  ["claude", "node", "bun"].contains(where: process.command.contains)
            else { continue }
            var track = live[entry.id] ?? tracks[entry.id] ?? Track()
            track.follow(home: home, now: now, entry: entry)
            sessions.append(track.session(now: now, pid: process.pid, entry: entry))
            live[entry.id] = track
        }
        tracks = live
        return sessions
    }
}

/// The fields used from one `sessions/<pid>.json`.
private struct Entry {
    let pid: Int
    let id, cwd, name, kind, status, waitingFor: String
    let namedByUser, spare: Bool
    /// When the CLI last changed its status.
    let stamp: Int

    init(_ json: JSON) {
        pid = json["pid"].int
        id = json["sessionId"].string
        cwd = json["cwd"].string
        name = json["name"].string
        kind = json["kind"].string
        status = json["status"].string
        waitingFor = json["waitingFor"].string
        namedByUser = json["nameSource"].string == "user"
        spare = json["spare"].bool
        let updated = json["statusUpdatedAt"].int
        stamp = updated != 0 ? updated : json["startedAt"].int
    }
}

/// Transcript state of one session.
private struct Track {
    /// A tool call without a result yet.
    struct Call {
        var id: String
        var line: String
        var asks: Bool
    }

    static let searchInterval = 5000

    var path: String?
    var searched: Int?
    var tail = LineTail()
    var title = ""
    var turns = false
    var failed = false
    var phase = "Thinking"
    var calls: [Call] = []
    var status = Status.idle
    var stamp = 0
    var since = 0

    /// Finds the transcript if needed and applies its new lines.
    mutating func follow(home: String, now: Int, entry: Entry) {
        if path == nil {
            if let searched, now < searched + Self.searchInterval { return }
            searched = now
            path = Self.find(home: home, entry: entry)
        }
        guard let path else { return }
        guard let (reset, lines) = tail.read(path) else {
            self.path = nil
            return
        }
        if reset {
            turns = false
            failed = false
            phase = "Thinking"
            calls = []
        }
        if tail.clipped { turns = true }
        for line in lines { apply(JSON(line)) }
    }

    private static func find(home: String, entry: Entry) -> String? {
        let root = home + "/.claude/projects"
        let folder = String(entry.cwd.utf16.map { unit -> Character in
            guard let c = Unicode.Scalar(unit).map(Character.init), c.isASCII, c.isLetter || c.isNumber else { return "-" }
            return c
        })
        let files = FileManager.default
        let direct = "\(root)/\(folder)/\(entry.id).jsonl"
        if files.fileExists(atPath: direct) { return direct }
        return ((try? files.contentsOfDirectory(atPath: root)) ?? []).lazy
            .map { "\(root)/\($0)/\(entry.id).jsonl" }
            .first(where: files.fileExists)
    }

    private mutating func apply(_ line: JSON) {
        switch line["type"].string {
        case "ai-title":
            title = line["aiTitle"].string
        case "assistant" where !line["isSidechain"].bool:
            turns = true
            failed = line["isApiErrorMessage"].bool
            apply(message: line["message"])
        case "user" where !line["isSidechain"].bool && !line["isMeta"].bool:
            apply(message: line["message"])
        case "system" where line["subtype"].string == "api_error":
            phase = "Retrying after an API error"
        default: break
        }
    }

    private mutating func apply(message: JSON) {
        let content = message["content"]
        if let text = content.value as? String { return prompt(text) }
        for block in content.array {
            switch block["type"].string {
            case "thinking", "redacted_thinking":
                phase = "Thinking"
            case "text":
                if message["role"].string == "user" { prompt(block["text"].string) } else { phase = "Writing a reply" }
            case "tool_use":
                let name = block["name"].string
                let detail = block["input"].text(["description", "file_path", "notebook_path", "pattern", "url", "path", "command"])
                calls.append(Call(id: block["id"].string, line: Activity.line(tool: name, detail: detail),
                                  asks: name == "AskUserQuestion" || name == "ExitPlanMode"))
            case "tool_result":
                let id = block["tool_use_id"].string
                calls.removeAll { $0.id == id }
                phase = "Thinking"
            default: break
            }
        }
    }

    /// A typed prompt starts a turn; local commands and interruptions do not.
    private mutating func prompt(_ text: String) {
        if ["<local-command", "<command-", "<bash-", "<system-reminder>"].contains(where: text.hasPrefix) { return }
        calls = []
        failed = false
        turns = true
        phase = "Thinking"
    }

    /// Joins what the CLI reports with what the transcript shows.
    mutating func session(now: Int, pid: Int32, entry: Entry) -> Session {
        let asking = calls.last?.asks ?? false
        // The CLI also reports "waiting" when the user opened a dialog such as /config between turns.
        let ownDialog = entry.waitingFor == "dialog open" && calls.isEmpty
        let next: Status = switch entry.status {
        case "waiting" where !ownDialog: .needsYou
        case "busy": asking ? .needsYou : .working
        default: failed ? .failed : turns ? .done : .idle
        }
        let activity = switch next {
        case .needsYou: need(entry.waitingFor, asking: asking)
        case .working: calls.last?.line ?? phase
        default: ""
        }
        if entry.stamp != stamp { since = entry.stamp } else if next != status { since = now }
        stamp = entry.stamp
        status = next
        let names = entry.namedByUser ? [entry.name, title] : [title, entry.name]
        return Session(provider: .claude, sessionID: entry.id,
                       title: names.first { !$0.isEmpty } ?? sessionTitle("", cwd: entry.cwd),
                       cwd: entry.cwd, status: next, activity: activity, since: since, pid: pid)
    }

    private func need(_ waitingFor: String, asking: Bool) -> String {
        if asking || ["input needed", "goal proposal", "dialog open"].contains(waitingFor) { return "Waiting for your answer" }
        if waitingFor == "sandbox request" { return "Needs permission: network access" }
        // Calls that need permission run one at a time, so the oldest open one is the one asking.
        guard waitingFor != "worker request", let call = calls.first else { return "Needs permission" }
        return Activity.cut("Needs permission: \(call.line)")
    }
}
