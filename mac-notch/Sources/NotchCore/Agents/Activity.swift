import Foundation

/// Short present-tense lines for tool calls, shared by every provider.
enum Activity {
    static let maxCharacters = 60

    /// `detail` is the call's most useful argument: a path for file tools, a pattern for searches, a URL for fetches,
    /// a description for subagents. For shell tools pass the description when there is one, else the command; text that
    /// starts with a capital and has a space is taken as a description.
    static func line(tool: String, detail: String) -> String {
        let name = shortName(tool)
        let arg = firstLine(detail)
        let line = switch name.lowercased() {
        case "bash", "shell", "shell_command", "exec_command", "local_shell", "local_shell_call", "exec", "unified_exec",
             "powershell", "run_shell_command", "run_in_terminal", "container.exec": shell(arg)
        case "bashoutput", "write_stdin", "read_bash", "write_bash", "monitor", "taskoutput": "Watching a command"
        case "killshell", "killbash", "stop_bash", "taskstop": "Stopping a task"
        case "read", "read_file", "view", "view_image", "notebookread", "read_many_files": with("Reading", base(arg), "a file")
        case "edit", "multiedit", "notebookedit", "replace", "str_replace_editor", "str_replace", "patch", "apply_patch":
            with("Editing", base(patchPath(detail, arg)), "files")
        case "write", "write_file", "create", "create_file": with("Writing", base(arg), "a file")
        case "grep", "glob", "search", "rg", "grep_search", "grep_files", "search_file_content", "codesearch", "file_search":
            with("Searching", arg, "files")
        case "ls", "list", "list_dir", "list_directory": with("Listing", base(arg), "files")
        case "websearch", "web_search", "web_search_call", "google_web_search": "Searching the web"
        case "webfetch", "web_fetch", "fetch": with("Reading", host(arg), "a web page")
        case "agent", "task", "invoke_agent", "spawn_agent", "delegate_to_agent":
            arg.isEmpty ? "Running an agent" : "Running agent: \(arg)"
        case "askuserquestion", "ask_user", "question", "request_user_input": "Asking you a question"
        case "exitplanmode", "exit_plan_mode": "Presenting a plan"
        case "todowrite", "todoread", "write_todos", "update_plan", "update_todo", "taskcreate", "taskupdate": "Updating the plan"
        case "": "Working"
        default: "Using \(name)"
        }
        return cut(line)
    }

    /// Shortens text to 60 characters, ending in an ellipsis when something was cut.
    static func cut(_ text: String) -> String {
        guard text.count > maxCharacters else { return text }
        return text.prefix(maxCharacters - 1).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    /// `mcp__server__tool` is shown as `tool`.
    private static func shortName(_ tool: String) -> String {
        guard tool.hasPrefix("mcp__") else { return tool.trimmingCharacters(in: .whitespaces) }
        return tool.components(separatedBy: "__").last ?? ""
    }

    private static func firstLine(_ text: String) -> String {
        for line in text.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { return t }
        }
        return ""
    }

    private static func with(_ verb: String, _ what: String, _ fallback: String) -> String {
        "\(verb) \(what.isEmpty ? fallback : what)"
    }

    private static func base(_ path: String) -> String { (path as NSString).lastPathComponent }

    /// The first file named by a Codex-style patch, or `arg` when the detail is a plain path.
    private static func patchPath(_ detail: String, _ arg: String) -> String {
        guard arg.hasPrefix("*** ") else { return arg }
        for line in detail.split(whereSeparator: \.isNewline) {
            for head in ["*** Update File: ", "*** Add File: ", "*** Delete File: "] where line.hasPrefix(head) {
                return line.dropFirst(head.count).trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }

    /// Host of the first URL in `text`, without credentials.
    private static func host(_ text: String) -> String {
        guard let scheme = text.range(of: "://") else { return "" }
        let authority = text[scheme.upperBound...].prefix { !"/?# \"".contains($0) }
        return authority.split(separator: "@").last.map(String.init) ?? ""
    }

    private static func shell(_ arg: String) -> String {
        let words = arg.split(separator: " ")
        if words.count > 1, "A"..."Z" ~= arg.prefix(1), !words[0].contains("=") { return arg }
        let command = command(arg)
        return command.isEmpty ? "Running a command" : "Running \(command)"
    }

    /// The program and its subcommand, skipping `cd dir &&`, `VAR=x` and `bash -lc`.
    private static func command(_ line: String) -> String {
        let steps = line.components(separatedBy: "&&").map { $0.trimmingCharacters(in: .whitespaces) }
        let step = steps.first { !$0.hasPrefix("cd ") } ?? steps.last ?? ""
        let wrapped = step.contains(" -lc ") || step.contains(" -c ")
        var out: [String] = []
        for raw in step.split(separator: " ") {
            let word = raw.filter { $0 != "'" && $0 != "\"" }
            if word.isEmpty { continue }
            if out.isEmpty {
                if word.contains("=") || ["sudo", "env", "-lc", "-c"].contains(word) { continue }
                let program = base(word)
                if wrapped && ["bash", "zsh", "sh"].contains(program) { continue }
                out.append(program)
                continue
            }
            // Reads like a subcommand, not a flag, path or operator.
            guard word.wholeMatch(of: /[a-z][a-z0-9:_-]*/) != nil else { break }
            out.append(word)
            if out.count == 3 || word != "run" { break }
        }
        return out.joined(separator: " ")
    }
}

extension JSON {
    /// The first of `keys` that holds text.
    func text(_ keys: [String]) -> String {
        for key in keys {
            if let text = self[key].value as? String { return text }
        }
        return ""
    }
}
