import Foundation

/// OpenCode sessions, read from `~/.local/share/opencode/opencode.db`.
///
/// OpenCode 2 keeps sessions in `session_v2` and `session_message`; version 1 used `session`, `message`
/// and `part`. Permission prompts live only in OpenCode's memory, so those show as working.
public struct OpenCodeAdapter: AgentAdapter {
    private struct Entry {
        var session: Session
        var updated: Int
    }

    private typealias View = (status: Status, since: Int, activity: String)

    private static let day = 86_400_000
    /// A version 1 turn that stopped writing this long ago was cut off.
    private static let stale = 1_800_000

    private var stamp: [FileStamp?] = []
    private var asked = 0
    private var entries: [Entry] = []

    public init() {}

    public mutating func scan(home: String, now: Int, processes: [ProcessRow]) -> [Session] {
        let hosts = processes.filter { $0.name.hasPrefix("opencode") }
            .map { (row: $0, cwd: Peek.workingDirectory($0.pid)) }
        if hosts.isEmpty { return [] }
        refresh(home: home, now: now)
        return entries.compactMap { entry in
            guard entry.updated + Self.day >= now || entry.session.status == .working else { return nil }
            var session = entry.session
            let here = hosts.filter { $0.cwd == session.cwd }
            session.pid = (here.first { !$0.row.tty.isEmpty } ?? here.last)?.row.pid ?? 0
            return session
        }
    }

    /// Asks the database again when it or its write-ahead log changed.
    private mutating func refresh(home: String, now: Int) {
        let database = home + "/.local/share/opencode/opencode.db"
        guard let main = FileStamp(database) else {
            stamp = []
            entries = []
            return
        }
        let current = [main, FileStamp(database + "-wal")]
        // The minute rule lets a version 1 turn go stale without a write.
        if current == stamp && now < asked + 60_000 { return }
        let since = max(0, now - Self.day)
        let v2 = Peek.rows(database, Self.v2(since: since))
        let v1 = Peek.rows(database, Self.v1(since: since))
        // Keep the old answer when the database is busy; the next poll asks again.
        if v2 == nil && v1 == nil { return }
        stamp = current
        asked = now
        entries = []
        // Sessions migrated from version 1 are in both tables.
        var seen: Set<String> = []
        for (rows, isV2) in [(v2 ?? [], true), (v1 ?? [], false)] {
            for row in rows {
                let entry = Self.entry(JSON(Data(row.utf8)), isV2: isV2, now: now)
                if !entry.session.sessionID.isEmpty && seen.insert(entry.session.sessionID).inserted { entries.append(entry) }
            }
        }
    }

    private static func entry(_ row: JSON, isV2: Bool, now: Int) -> Entry {
        let view = isV2 ? viewV2(row) : viewV1(row, now: now)
        let updated = max(row["updated"].int, row["idle"].int, row["last"]["updated"].int)
        let title = row["title"].string
        let cwd = row["dir"].string
        let session = Session(
            provider: .opencode, sessionID: row["id"].string,
            title: sessionTitle(title.hasPrefix("New session - ") ? "" : title, cwd: cwd), cwd: cwd,
            status: view.status, activity: view.activity, since: view.since == 0 ? updated : view.since)
        return Entry(session: session, updated: updated)
    }

    /// Version 2 claims a session for as long as a turn runs, then records how it ended.
    private static func viewV2(_ row: JSON) -> View {
        let claim = row["claim"].int
        if claim > 0 { return busy(row, since: claim) }
        let outcome = row["outcome"].string
        if !outcome.isEmpty { return (outcome == "failed" ? .failed : .done, row["idle"].int, "") }
        let last = row["last"]
        guard last.exists else { return (.idle, row["created"].int, "") }
        return (["", "aborted"].contains(last["error"].string) ? .done : .failed, last["updated"].int, "")
    }

    private static func viewV1(_ row: JSON, now: Int) -> View {
        let last = row["last"]
        guard last.exists else { return (.idle, row["created"].int, "") }
        let end = last["end"].int
        let error = last["error"].string
        if !error.isEmpty { return (error == "MessageAbortedError" ? .done : .failed, end, "") }
        if end > 0 && last["finish"].string != "tool-calls" { return (.done, end, "") }
        let view = busy(row, since: last["at"].int)
        let updated = row["updated"].int
        return view.status == .working && updated + stale < now ? (.done, updated, "") : view
    }

    /// A running turn: the current tool, or a question for the user.
    private static func busy(_ row: JSON, since: Int) -> View {
        let tool = row["tool"]
        guard tool.exists else { return (.working, since, "Thinking") }
        let name = tool["name"].string
        let activity = Activity.line(tool: name, detail: tool["detail"].string)
        return name == "question" ? (.needsYou, tool["at"].int, activity) : (.working, since, activity)
    }

    /// The argument of a tool call worth showing.
    private static let detail = "substr(coalesce("
        + ["description", "pattern", "path", "filePath", "command", "url"]
            .map { "json_extract(c.value, '$.state.input.\($0)'), " }.joined()
        + "''), 1, 400)"

    private static func v2(since: Int) -> String {
        """
        select json_object('id', s.id, 'dir', s.directory, 'created', s.time_created, 'updated', s.time_updated,
          'title', coalesce(s.title, (select substr(json_extract(m.data, '$.text'), 1, 400) from session_message m
            where m.session_id = s.id and m.type = 'user' order by m.seq limit 1), ''),
          'claim', s.time_suspended, 'idle', s.time_idle, 'outcome', s.idle_outcome,
          'last', json((select json_object('updated', m.time_updated, 'error', json_extract(m.data, '$.error.type'))
            from session_message m where m.session_id = s.id and m.type in ('user', 'assistant', 'idle') order by m.seq desc limit 1)),
          'tool', json((select json_object('name', json_extract(c.value, '$.name'), 'at', json_extract(c.value, '$.time.created'), 'detail', \(detail))
            from json_each((select m.data from session_message m where m.session_id = s.id and m.type = 'assistant' order by m.seq desc limit 1), '$.content') c
            where json_extract(c.value, '$.type') = 'tool' and json_extract(c.value, '$.state.status') in ('streaming', 'running')
            order by json_extract(c.value, '$.name') = 'question' desc, c.key desc limit 1)))
        from session_v2 s where s.parent_id is null and s.time_archived is null
          and (max(s.time_updated, coalesce(s.time_idle, 0)) > \(since) or s.time_suspended is not null)
        order by s.time_updated desc limit 50
        """
    }

    private static func v1(since: Int) -> String {
        """
        select json_object('id', s.id, 'dir', s.directory, 'created', s.time_created, 'updated', s.time_updated, 'title', s.title,
          'last', json((select json_object('at', m.time_created, 'updated', m.time_updated,
              'end', json_extract(m.data, '$.time.completed'), 'error', json_extract(m.data, '$.error.name'), 'finish', json_extract(m.data, '$.finish'))
            from message m where m.session_id = s.id order by m.time_created desc, m.id desc limit 1)),
          'tool', json((select json_object('name', json_extract(c.value, '$.tool'), 'at', c.time_created, 'detail', \(detail))
            from (select p.data as value, p.time_created, p.id from part p where p.message_id =
              (select m.id from message m where m.session_id = s.id order by m.time_created desc, m.id desc limit 1)) c
            where json_extract(c.value, '$.type') = 'tool' and json_extract(c.value, '$.state.status') in ('pending', 'running')
            order by json_extract(c.value, '$.tool') = 'question' desc, c.id desc limit 1)))
        from session s where s.parent_id is null and s.time_archived is null and s.time_updated > \(since)
        order by s.time_updated desc limit 50
        """
    }
}

/// Changes whenever a file is written or a folder gains or loses an entry.
struct FileStamp: Equatable {
    let inode: UInt64
    let size: Int64
    let seconds: Int
    let nanoseconds: Int
    let isDirectory: Bool

    /// `nil` when nothing is at `path`.
    init?(_ path: String) {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        inode = st.st_ino
        size = st.st_size
        seconds = st.st_mtimespec.tv_sec
        nanoseconds = st.st_mtimespec.tv_nsec
        isDirectory = st.st_mode & S_IFMT == S_IFDIR
    }
}
