import Foundation

/// Where a session is in its current turn, shared by adapters that follow an event log.
struct Turn {
    /// A tool call without a result yet.
    struct Call {
        var id: String
        /// Activity line of the call.
        var line: String
        /// The call itself waits for the user, such as a question.
        var asks = false
        /// The call may first need the user's approval.
        var gated = false
        var at: Int
    }

    private(set) var status = Status.idle
    private(set) var since = 0
    private(set) var calls: [Call] = []

    /// The start time moves only when the status changes.
    mutating func enter(_ next: Status, at: Int) {
        if next != .working { calls = [] }
        if status != next || since == 0 {
            status = next
            since = at
        }
    }

    mutating func call(_ c: Call) {
        enter(.working, at: c.at)
        calls.append(c)
    }

    mutating func result(_ id: String, at: Int) {
        if calls.contains(where: { $0.id == id && ($0.asks || $0.gated) }) { since = at }
        calls.removeAll { $0.id == id }
    }

    /// `blocked` says whether a gated call still waits for approval; `phase` is the activity without a call.
    func view(phase: String, blocked: Bool) -> (status: Status, since: Int, activity: String) {
        guard status == .working else { return (status, since, "") }
        if let c = calls.first(where: { $0.asks || ($0.gated && blocked) }) { return (.needsYou, c.at, c.line) }
        return (.working, since, calls.last?.line ?? phase)
    }
}

/// The argument that says most about a tool call.
func callDetail(_ args: JSON) -> String {
    for key in ["description", "pattern", "query", "file_path", "filePath", "path", "cmd", "command", "url"] {
        let v = args[key].string
        if !v.isEmpty { return v }
    }
    // Codex's older shell tool passes ["bash", "-lc", "<command>"].
    return args["command"].array.last?.string ?? ""
}

/// The first line of `text` that is not markup, shortened; else the project folder.
func sessionTitle(_ text: String, cwd: String) -> String {
    for line in text.split(whereSeparator: \.isNewline) {
        let t = line.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty && !t.hasPrefix("<") { return Activity.cut(t) }
    }
    let p = (cwd as NSString).lastPathComponent
    return p.isEmpty ? "Untitled" : p
}
