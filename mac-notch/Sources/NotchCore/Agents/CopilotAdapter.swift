import Foundation

/// Copilot CLI sessions, read from `~/.copilot/session-state/<id>`.
///
/// A running Copilot keeps an `inuse.<pid>.lock` file in its session folder. It never writes permission
/// prompts to disk, so those show as working; questions and plan reviews are tool calls and are seen.
public struct CopilotAdapter: AgentAdapter {
    private static let day = 86_400_000
    /// How long to trust the list of session folders and their locks.
    private static let listInterval = 1000

    private var listed: Int?
    private var tracks: [CopilotTrack] = []

    public init() {}

    public mutating func scan(home: String, now: Int, processes: [ProcessRow]) -> [Session] {
        let pids = Set(processes.filter { $0.name.hasPrefix("copilot") || $0.name == "node" }.map(\.pid))
        if pids.isEmpty { return [] }
        let root = home + "/.copilot/session-state"
        if listed.map({ now < $0 || now >= $0 + Self.listInterval }) ?? true {
            listed = now
            list(root)
        }
        var sessions: [Session] = []
        for i in tracks.indices {
            guard let pid = tracks[i].locks.first(where: pids.contains) else { continue }
            tracks[i].follow("\(root)/\(tracks[i].id)")
            let modified = tracks[i].tail.modified
            // A leftover lock may name a reused pid, so an old log is not live.
            if tracks[i].closed || (modified > 0 && modified + Self.day < now) { continue }
            sessions.append(tracks[i].session(pid: pid))
        }
        return sessions
    }

    private mutating func list(_ root: String) {
        let known = Dictionary(uniqueKeysWithValues: tracks.map { ($0.id, $0) })
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        tracks = names.sorted().compactMap { name in
            let folder = "\(root)/\(name)"
            guard let stamp = FileStamp(folder), stamp.isDirectory else { return nil }
            var track = known[name] ?? CopilotTrack(id: name)
            track.readLocks(folder, stamp: stamp)
            return track
        }
    }
}

/// What earlier polls learned about one session folder.
private struct CopilotTrack {
    let id: String
    /// Processes named by the folder's lock files.
    private(set) var locks: [Int32] = []
    private(set) var tail = LineTail()
    private(set) var closed = false
    private var folderStamp: FileStamp?
    private var infoStamp: FileStamp?
    private var cwd = ""
    private var summary = ""
    private var firstMessage = ""
    private var turn = Turn()
    /// The agent's own words for what it is doing.
    private var intent = ""
    /// The last message asked for tools, so the turn goes on after this step.
    private var more = false

    init(id: String) { self.id = id }

    /// Lists the folder again only when an entry came or went.
    mutating func readLocks(_ folder: String, stamp: FileStamp) {
        if stamp == folderStamp { return }
        folderStamp = stamp
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        locks = names.compactMap { name in
            guard name.hasPrefix("inuse."), name.hasSuffix(".lock") else { return nil }
            return Int32(name.dropFirst(6).dropLast(5))
        }
    }

    func session(pid: Int32) -> Session {
        let view = turn.view(phase: intent.isEmpty ? "Thinking" : intent, blocked: false)
        return Session(
            provider: .copilot, sessionID: id, title: sessionTitle(summary.isEmpty ? firstMessage : summary, cwd: cwd), cwd: cwd,
            status: view.status, activity: view.activity, since: view.since == 0 ? tail.modified : view.since, pid: pid)
    }

    mutating func follow(_ folder: String) {
        let info = folder + "/workspace.yaml"
        let stamp = FileStamp(info)
        if stamp != infoStamp {
            infoStamp = stamp
            let data = try? FileHandle(forReadingAtPath: info)?.read(upToCount: 65_536)
            readInfo(String(decoding: data ?? Data(), as: UTF8.self))
        }
        guard let (reset, lines) = tail.read(folder + "/events.jsonl") else { return }
        if reset {
            turn = Turn()
            closed = false
            more = false
        }
        for line in lines { apply(JSON(line)) }
    }

    /// The two fields used from `workspace.yaml`: plain, quoted or block text.
    private mutating func readInfo(_ text: String) {
        var inBlock = false
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if inBlock {
                if trimmed.isEmpty { continue }
                inBlock = false
                if line.hasPrefix(" ") && !trimmed.hasPrefix("<") {
                    summary = trimmed
                    continue
                }
            }
            if line.hasPrefix("cwd: ") { cwd = Self.scalar(line.dropFirst(5)) }
            if line.hasPrefix("summary: ") {
                summary = Self.scalar(line.dropFirst(9))
                inBlock = summary.hasPrefix("|") || summary.hasPrefix(">")
                if inBlock { summary = "" }
            }
        }
    }

    private static func scalar(_ raw: Substring) -> String {
        let text = raw.trimmingCharacters(in: .whitespaces)
        guard text.count >= 2 else { return text }
        let inner = String(text.dropFirst().dropLast())
        if text.hasPrefix("\"") { return JSON(Data(text.utf8)).value as? String ?? inner }
        if text.hasPrefix("'") && text.hasSuffix("'") { return inner.replacing("''", with: "'") }
        return text
    }

    private mutating func apply(_ event: JSON) {
        let data = event["data"]
        guard data.exists else { return }
        // Parsed only for the kinds that use it: most of a log is other events.
        var at: Int { event["timestamp"].time }
        switch event["type"].string {
        case "session.start", "session.resume":
            closed = false
            turn = Turn()
            turn.enter(.idle, at: at)
            intent = ""
            if cwd.isEmpty { cwd = data["context"]["cwd"].string }
        case "session.shutdown":
            closed = true
        case "user.message":
            if firstMessage.isEmpty && !tail.clipped { firstMessage = data["content"].string }
            if turn.status != .working { intent = "" }
            turn.enter(.working, at: at)
            more = false
        case "assistant.turn_start":
            turn.enter(.working, at: at)
        case "assistant.message":
            // Messages of a subagent do not end the session's own turn.
            if data["parentToolCallId"].string.isEmpty { more = !data["toolRequests"].array.isEmpty }
        case "assistant.turn_end":
            if !more && turn.calls.isEmpty { turn.enter(.done, at: at) }
        case "abort":
            turn.enter(.done, at: at)
        case "session.error":
            turn.enter(.failed, at: at)
        case "tool.execution_start":
            startTool(data, at: at)
        case "tool.execution_complete":
            turn.result(data["toolCallId"].string, at: at)
        default:
            break
        }
    }

    private mutating func startTool(_ data: JSON, at: Int) {
        let name = data["toolName"].string
        let arguments = data["arguments"]
        if name == "report_intent" && arguments.exists {
            intent = Activity.cut(arguments["intent"].string)
            return
        }
        // `apply_patch` passes its patch as plain text.
        let detail = arguments.value as? String ?? callDetail(arguments)
        turn.call(Turn.Call(
            id: data["toolCallId"].string, line: Activity.line(tool: name, detail: detail),
            asks: name == "ask_user" || name == "exit_plan_mode", at: at))
    }
}
