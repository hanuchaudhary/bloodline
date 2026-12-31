import Foundation

/// Gemini CLI sessions, read from `~/.gemini/tmp/<project>/chats/session-*.json[l]`. Format: gemini-cli v0.74.1,
/// packages/core/src/services/chatRecording{Service,Types}.ts and config/projectRegistry.ts.
public struct GeminiAdapter: AgentAdapter {
    /// A session file older than this is not the one a running CLI has open.
    private static let staleAfter = 43_200_000

    private var tracks: [String: Track] = [:]

    public init() {}

    /// One session per running CLI, taking the most recently written files.
    public mutating func scan(home: String, now: Int, processes: [ProcessRow]) -> [Session] {
        let all = processes.filter { $0.name == "gemini" }
        // Gemini relaunches itself as a child process; only the outer one counts.
        let outer = all.filter { p in !all.contains { $0.pid == p.parent } }
        guard !outer.isEmpty else {
            tracks = [:]
            return []
        }
        findFiles(root: home + "/.gemini/tmp", now: now)
        // Files do not name their process, so a pid is known only when there is one candidate.
        let pid = outer.count == 1 ? outer[0].pid : 0
        var sessions: [Session] = []
        for (path, var track) in tracks.sorted(by: { $0.value.modified > $1.value.modified }) {
            if sessions.count == outer.count { break }
            track.follow(path)
            if !track.subagent { sessions.append(track.session(path: path, now: now, pid: pid)) }
            tracks[path] = track
        }
        return sessions
    }

    /// Keeps the tracks of recent session files, adding the new ones.
    private mutating func findFiles(root: String, now: Int) {
        let files = FileManager.default
        var found: [String: Track] = [:]
        for project in (try? files.contentsOfDirectory(atPath: root)) ?? [] {
            let dir = "\(root)/\(project)"
            for file in (try? files.contentsOfDirectory(atPath: dir + "/chats")) ?? []
            where file.hasPrefix("session-") && (file.hasSuffix(".jsonl") || file.hasSuffix(".json")) {
                let path = "\(dir)/chats/\(file)"
                var st = stat()
                guard stat(path, &st) == 0, st.modifiedMs + Self.staleAfter >= now else { continue }
                var track = tracks[path] ?? Track(cwd: Self.cwd(dir, name: project))
                track.modified = st.modifiedMs
                found[path] = track
            }
        }
        tracks = found
    }

    /// The CLI marks each project folder with its real path; older versions only have a hash as name.
    private static func cwd(_ dir: String, name: String) -> String {
        let marker = try? String(contentsOfFile: dir + "/.project_root", encoding: .utf8)
        return marker?.trimmingCharacters(in: .whitespacesAndNewlines) ?? name
    }
}

/// State of one session file.
private struct Track {
    enum Phase { case empty, thinking, tool, asking, approval, finished, failed }

    /// The file never says that a turn was abandoned, so silence for this long ends it.
    static let quietAfter = 300_000
    static let legacyBytes = 16 << 20

    let cwd: String
    var modified = 0
    var tail = LineTail()
    /// `modified` when a whole-file `.json` was last parsed.
    var parsed: Int?
    var id = ""
    var title = ""
    var subagent = false
    var phase = Phase.empty
    var tool = ""
    var status = Status.idle
    var since = 0

    init(cwd: String) { self.cwd = cwd }

    mutating func follow(_ path: String) {
        if path.hasSuffix(".json") {
            guard parsed != modified else { return }
            parsed = modified
            var st = stat()
            guard stat(path, &st) == 0, st.st_size <= Self.legacyBytes, let data = FileManager.default.contents(atPath: path) else { return }
            return apply(JSON(data))
        }
        guard let (reset, lines) = tail.read(path) else { return }
        if reset { phase = .empty }
        for line in lines { apply(JSON(line)) }
    }

    /// One line of a `.jsonl` file, or a whole `.json` file.
    private mutating func apply(_ record: JSON) {
        if record["$set"].exists {
            apply(meta: record["$set"])
        } else if record["$rewindTo"].exists {
            phase = .finished
        } else if record["sessionId"].exists {
            apply(meta: record)
        } else {
            apply(message: record)
        }
    }

    private mutating func apply(meta: JSON) {
        if meta["sessionId"].exists { id = meta["sessionId"].string }
        if meta["summary"].exists { title = meta["summary"].string }
        if meta["kind"].exists { subagent = meta["kind"].string == "subagent" }
        for message in meta["messages"].array { apply(message: message) }
    }

    private mutating func apply(message: JSON) {
        switch message["type"].string {
        case "user": phase = .thinking
        case "error": phase = .failed
        case "gemini":
            phase = .finished
            for call in message["toolCalls"].array { apply(call: call) }
        default: break
        }
    }

    private mutating func apply(call: JSON) {
        let state = call["status"].string
        switch state {
        // Tool results go back to the model, unless the user cancelled them.
        case "success", "error": if phase == .finished { phase = .thinking }
        case "cancelled": break
        default:
            let name = call["name"].string
            let detail = call["args"].text(["description", "file_path", "pattern", "url", "dir_path", "command", "prompt", "agent_name"])
            tool = Activity.line(tool: name, detail: detail)
            phase = name == "ask_user" || name == "exit_plan_mode" ? .asking : state == "awaiting_approval" ? .approval : .tool
        }
    }

    mutating func session(path: String, now: Int, pid: Int32) -> Session {
        let quiet = modified + Self.quietAfter < now
        let (next, activity): (Status, String) = switch phase {
        case .empty: (.idle, "")
        case .thinking: quiet ? (.done, "") : (.working, "Thinking")
        case .tool: (.working, tool)
        case .asking: (.needsYou, "Waiting for your answer")
        case .approval: (.needsYou, Activity.cut("Needs permission: \(tool)"))
        case .finished: (.done, "")
        case .failed: (.failed, "")
        }
        if since == 0 || next != status { since = modified }
        status = next
        return Session(provider: .gemini, sessionID: id.isEmpty ? path : id,
                       title: title.isEmpty ? sessionTitle("", cwd: cwd) : title,
                       cwd: cwd, status: next, activity: activity, since: since, pid: pid)
    }
}
