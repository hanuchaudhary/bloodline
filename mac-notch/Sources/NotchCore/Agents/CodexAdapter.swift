import Foundation

/// Codex sessions, read from the rollout files under `~/.codex/sessions`.
///
/// A running Codex holds `thread-writer-locks/<id>.lock` (or the rollout itself) open, which ties each thread to its
/// process. Codex does not write approval prompts to disk, so a call that asks for escalated permissions counts as
/// waiting until its process starts a new child.
public struct CodexAdapter: AgentAdapter {
    /// One thread some Codex process has open.
    struct Owner: Equatable {
        var id: String
        /// Rollout path, empty when only the lock is open.
        var path = ""
        var pid: Int32
    }

    /// A `codex` process in a terminal that owns no thread itself, because the shared daemon does.
    struct Window: Equatable {
        var pid: Int32
        var cwd: String
        var started: Int
    }

    var owners: [Owner] = []
    var windows: [Window] = []
    /// Asking for the open threads is the costly part of a poll, so this list is trusted for a second.
    private var ownersRead: Int?
    private var threads: [String: CodexThread] = [:]
    private var titlesRead: Int?
    private var titlesStamp: [Int]?

    public init() {}

    public mutating func scan(home: String, now: Int, processes: [ProcessRow]) -> [Session] {
        if ownersRead.map({ now >= $0 + 1000 || now < $0 }) ?? true {
            ownersRead = now
            findOwners(processes)
        }
        return collect(home: home, now: now, processes: processes)
    }

    private mutating func findOwners(_ processes: [ProcessRow]) {
        owners = []
        let codex = processes.filter { leaf($0.command).hasPrefix("codex") }
        for p in codex where leaf(p.command) == "codex" || leaf(p.command).hasPrefix("codex-") {
            for owner in Peek.openFiles(p.pid, containing: "/.codex/").compactMap({ Self.owner(of: $0, pid: p.pid) }) {
                if let i = owners.firstIndex(where: { $0.id == owner.id }) {
                    if owners[i].path.isEmpty { owners[i].path = owner.path }
                } else {
                    owners.append(owner)
                }
            }
        }
        windows = codex.filter { p in
            !p.tty.isEmpty && leaf(p.command) == "codex" && !owners.contains { $0.pid == p.pid }
        }.map { Window(pid: $0.pid, cwd: Peek.workingDirectory($0.pid), started: Peek.started($0.pid)) }
    }

    /// The thread an open file belongs to.
    static func owner(of path: String, pid: Int32) -> Owner? {
        let name = leaf(path)
        if path.contains("/thread-writer-locks/") {
            guard name.utf8.count == 41, name.hasSuffix(".lock") else { return nil }
            return Owner(id: String(name.dropLast(5)), pid: pid)
        }
        guard path.contains("/sessions/"), name.hasPrefix("rollout-"), name.hasSuffix(".jsonl"), name.utf8.count >= 50 else { return nil }
        return Owner(id: String(name.dropLast(6).suffix(36)), path: path, pid: pid)
    }

    /// The sessions of `owners`.
    mutating func collect(home: String, now: Int, processes: [ProcessRow]) -> [Session] {
        let live = Set(owners.map(\.id))
        if threads.contains(where: { !live.contains($0.key) }) { threads = threads.filter { live.contains($0.key) } }
        for owner in owners {
            if threads[owner.id] == nil { titlesStamp = nil }
            threads[owner.id, default: CodexThread()].follow(owner, home: home, now: now)
        }
        readTitles(home: home, now: now)
        return owners.compactMap { owner in
            guard let t = threads[owner.id], t.headRead, !t.hidden, t.tail.modified + 86_400_000 >= now else { return nil }
            let blocked = threads[owner.id]!.isBlocked(pid: owner.pid, now: now, processes: processes)
            let view = t.turn.view(phase: t.phase, blocked: blocked)
            let hasTerminal = processes.contains { $0.pid == owner.pid && !$0.tty.isEmpty }
            let window = hasTerminal ? nil : Self.window(windows, thread: owner.id, cwd: t.cwd)
            return Session(
                provider: .codex, sessionID: owner.id, title: sessionTitle(t.name.isEmpty ? t.firstMessage : t.name, cwd: t.cwd),
                cwd: t.cwd, status: view.status, activity: view.activity,
                since: view.since == 0 ? t.tail.modified : view.since, pid: window ?? owner.pid)
        }
    }

    /// The window showing `thread`: the last one opened in its folder before the thread began. A resumed thread is
    /// older than its window, so then the newest window in the folder counts.
    static func window(_ windows: [Window], thread: String, cwd: String) -> Int32? {
        let born = created(thread) + 2000
        let here = windows.filter { $0.cwd == cwd }
        let best = here.filter { $0.started <= born }.max { $0.started < $1.started } ?? here.max { $0.started < $1.started }
        return best?.pid ?? (windows.count == 1 ? windows[0].pid : nil)
    }

    /// Creation time in a version 7 UUID, 0 for anything else.
    private static func created(_ id: String) -> Int {
        guard let uuid = UUID(uuidString: id)?.uuid, uuid.6 >> 4 == 7 else { return 0 }
        return [uuid.0, uuid.1, uuid.2, uuid.3, uuid.4, uuid.5].reduce(0) { $0 << 8 | Int($1) }
    }

    /// Refreshes names from the state database, or from the name index when it cannot be read.
    private mutating func readTitles(home: String, now: Int) {
        guard !threads.isEmpty else { return }
        let wait = threads.values.contains { $0.name.isEmpty } ? 1000 : 5000
        if let titlesRead, now >= titlesRead, now < titlesRead + wait { return }
        titlesRead = now
        let root = home + "/.codex"
        let files = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        let database = files.filter { $0.hasPrefix("state_") && $0.hasSuffix(".sqlite") }
            .max { $0.compare($1, options: .numeric) == .orderedAscending }.map { "\(root)/\($0)" }
        let index = root + "/session_index.jsonl"
        let stamp = [database ?? "", (database ?? "") + "-wal", index].flatMap(Self.stamp)
        if stamp == titlesStamp { return }
        titlesStamp = stamp
        let ids = threads.keys.filter { $0.utf8.allSatisfy { isWord($0) || $0 == UInt8(ascii: "-") } }.map { "'\($0)'" }
        let sql = """
            select json_object('id', id, 'name', coalesce(nullif(name, ''), substr(title, 1, 400))) \
            from threads where id in (\(ids.joined(separator: ",")))
            """
        if let rows = database.flatMap({ Peek.rows($0, sql) }) {
            for row in rows { rename(JSON(Data(row.utf8)), key: "name") }
        } else if let data = FileManager.default.contents(atPath: index) {
            for line in data.split(separator: UInt8(ascii: "\n")) { rename(JSON(line), key: "thread_name") }
        }
    }

    private mutating func rename(_ row: JSON, key: String) {
        let name = row[key].string
        if !name.isEmpty { threads[row["id"].string]?.name = name }
    }

    /// Changes whenever the file does.
    private static func stamp(_ path: String) -> [Int] {
        var st = stat()
        return stat(path, &st) == 0 ? [st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec, Int(st.st_size)] : [0]
    }
}

/// What the rollout of one thread has said so far.
private struct CodexThread {
    var path = ""
    var searched: Int?
    var tail = LineTail()
    var headRead = false
    /// A subagent or internal thread.
    var hidden = false
    var cwd = ""
    var name = ""
    var firstMessage = ""
    var turn = Turn()
    var phase = "Thinking"
    var errored = false
    /// Escalations go to the user, not to a reviewer model.
    var userApproves = true
    /// Children the process had while no call was pending, such as MCP servers.
    var children: Set<Int32> = []

    /// Whether a pending escalated call still waits for the user.
    mutating func isBlocked(pid: Int32, now: Int, processes: [ProcessRow]) -> Bool {
        let current = Set(processes.lazy.filter { $0.parent == pid }.map(\.pid))
        guard let last = turn.calls.last else {
            children = current
            return false
        }
        return userApproves && current.isSubset(of: children) && last.at + 1000 < now
    }

    /// Reads what the rollout gained since the last poll.
    mutating func follow(_ owner: CodexAdapter.Owner, home: String, now: Int) {
        if path.isEmpty { path = owner.path }
        if path.isEmpty, searched.map({ now >= $0 + 2000 }) ?? true {
            // An old rollout is found by the first full search; later ones only wait for a new file.
            path = Self.find(owner.id, home: home, days: searched == nil ? .max : 2)
            searched = now
        }
        if path.isEmpty { return }
        if !headRead { readHead() }
        guard !hidden, let (reset, lines) = tail.read(path) else { return }
        if reset { turn = Turn() }
        for line in lines { read(JSON(line)) }
    }

    /// The rollout of thread `id`, looking at the newest `days` day folders.
    private static func find(_ id: String, home: String, days: Int) -> String {
        func newest(_ folder: String) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted(by: >).map { "\(folder)/\($0)" }
        }
        let folders = newest(home + "/.codex/sessions").lazy.flatMap(newest).flatMap(newest).prefix(days)
        for folder in folders {
            if let file = newest(folder).first(where: { $0.hasSuffix("-\(id).jsonl") }) { return file }
        }
        return ""
    }

    /// The first line names the folder and says whether this is a thread the user started.
    private mutating func readHead() {
        let limit = 1 << 20
        guard let file = FileHandle(forReadingAtPath: path), let data = try? file.read(upToCount: limit) else { return }
        let end = data.firstIndex(of: UInt8(ascii: "\n"))
        if end == nil && data.count < limit { return }
        headRead = true
        let meta = JSON(data[..<(end ?? data.endIndex)])["payload"]
        if cwd.isEmpty { cwd = meta["cwd"].string }
        // A plain name such as "cli" is a user session; subagents store an object.
        hidden = (meta["source"].exists && meta["source"].string.isEmpty) || !["", "user"].contains(meta["thread_source"].string)
    }

    private mutating func read(_ line: JSON) {
        let payload = line["payload"]
        guard payload.exists else { return }
        switch line["type"].string {
        case "turn_context":
            if !payload["cwd"].string.isEmpty { cwd = payload["cwd"].string }
            userApproves = payload["approval_policy"].string != "never" && ["", "user"].contains(payload["approvals_reviewer"].string)
        case "event_msg": event(payload, at: line["timestamp"].time)
        case "response_item": item(payload, at: line["timestamp"].time)
        default: break
        }
    }

    private mutating func event(_ p: JSON, at: Int) {
        switch p["type"].string {
        case "task_started", "turn_started":
            let since = turn.status == .working ? turn.since : at
            turn = Turn()
            turn.enter(.working, at: since)
            phase = "Thinking"
            errored = false
        case "task_complete", "turn_complete":
            turn.enter(errored || p["error"].exists ? .failed : .done, at: at)
        case "turn_aborted":
            turn.enter(p["error"].exists || p["reason"].string == "budget_limited" ? .failed : .done, at: at)
        case "error": errored = true
        case "thread_name_updated":
            if !p["thread_name"].string.isEmpty { name = p["thread_name"].string }
        case "user_message": opened(with: p["message"].string)
        case "item_completed" where p["item"]["type"].string == "UserMessage":
            opened(with: p["item"]["content"].array.first?["text"].string ?? "")
        default: break
        }
    }

    private mutating func opened(with text: String) {
        if firstMessage.isEmpty && !tail.clipped { firstMessage = text }
    }

    private mutating func item(_ p: JSON, at: Int) {
        let type = p["type"].string
        if type.hasSuffix("_output") {
            turn.result(p["call_id"].string, at: at)
            phase = "Thinking"
            return
        }
        guard type == "reasoning" || type.hasSuffix("_call") || (type == "message" && p["role"].string == "assistant") else { return }
        // Without a start event in view, any model output means a turn is running.
        if turn.status == .idle { turn.enter(.working, at: at) }
        guard turn.status == .working else { return }
        errored = false
        switch type {
        case "message": phase = "Writing"
        case "reasoning": phase = "Thinking"
        case "web_search_call": phase = Activity.line(tool: "web_search", detail: "")
        case "function_call", "custom_tool_call", "local_shell_call": turn.call(Self.call(type, p, at: at))
        default: break
        }
    }

    private static func call(_ type: String, _ p: JSON, at: Int) -> Turn.Call {
        let id = p["call_id"].string, name = p["name"].string
        switch type {
        case "custom_tool_call":
            let input = p["input"].string
            let line = name == "exec" ? codexScript(input) : Activity.line(tool: name, detail: input)
            return Turn.Call(id: id, line: line, gated: input.contains("require_escalated"), at: at)
        case "local_shell_call":
            return Turn.Call(id: id, line: Activity.line(tool: "shell", detail: callDetail(p["action"])), at: at)
        default:
            let arguments = p["arguments"].string
            let line = Activity.line(tool: name == "wait" ? "write_stdin" : name, detail: callDetail(JSON(Data(arguments.utf8))))
            let asks = name == "request_user_input" || name == "request_permissions"
            return Turn.Call(id: id, line: line, asks: asks, gated: arguments.contains("require_escalated"), at: at)
        }
    }
}

/// Activity of a code-mode script such as `await tools.exec_command({cmd:"npm test"})`.
func codexScript(_ input: String) -> String {
    guard let start = input.range(of: "tools.")?.upperBound else { return "Running a script" }
    let tool = String(decoding: input[start...].utf8.prefix(while: isWord), as: UTF8.self)
    let rest = input[start...].dropFirst(tool.count)
    switch tool {
    case "apply_patch":
        for head in ["*** Update File: ", "*** Add File: ", "*** Delete File: "] {
            guard let hit = input.range(of: head) else { continue }
            let file = input[hit.upperBound...].prefix { !$0.isNewline && !"\\\"`".contains($0) }
            return Activity.line(tool: tool, detail: String(file))
        }
        return Activity.line(tool: tool, detail: "")
    case "web__run": return Activity.line(tool: "web_search", detail: "")
    case "view_image": return Activity.line(tool: tool, detail: quoted(after: "path", in: rest))
    default: return Activity.line(tool: tool, detail: quoted(after: "cmd", in: rest))
    }
}

/// The double-quoted value written after `key:` or `"key":`.
private func quoted(after key: String, in text: Substring) -> String {
    guard let hit = text.range(of: key) else { return "" }
    var rest = text[hit.upperBound...]
    if rest.first == "\"" { rest.removeFirst() }
    rest = rest.drop { $0 == ":" || $0 == " " }
    guard rest.first == "\"" else { return "" }
    var escaped = false
    let end = rest.dropFirst().firstIndex { c in
        defer { escaped = c == "\\" && !escaped }
        return c == "\"" && !escaped
    }
    return end.map { JSON(Data(rest[...$0].utf8)).string } ?? ""
}

private func isWord(_ byte: UInt8) -> Bool {
    switch byte {
    case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"): true
    default: false
    }
}

/// The last part of a path; `NSString` is too slow for the whole process table.
private func leaf(_ path: String) -> Substring {
    path.utf8.lastIndex(of: UInt8(ascii: "/")).map { path[path.utf8.index(after: $0)...] } ?? path[...]
}
