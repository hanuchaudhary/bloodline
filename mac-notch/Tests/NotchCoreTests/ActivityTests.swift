import Testing
@testable import NotchCore

struct ActivityTests {
    @Test(arguments: [
        ("Bash", "Run unit tests", "Run unit tests"),
        ("bash", "npm test -- --watch", "Running npm test"),
        ("exec_command", "cd /tmp/x && FOO=1 cargo build --release", "Running cargo build"),
        ("shell", "bash -lc 'git status --short'", "Running git status"),
        ("run_shell_command", "npm run lint", "Running npm run lint"),
        ("Bash", "/usr/bin/python3 -I x.py", "Running python3"),
        ("Bash", "", "Running a command"),
        ("Read", "/a/b/main.swift", "Reading main.swift"),
        ("view", "/a/b/notes.md", "Reading notes.md"),
        ("replace", "src/app.ts", "Editing app.ts"),
        ("write_file", "src/app.ts", "Writing app.ts"),
        ("apply_patch", "*** Begin Patch\n*** Update File: src/lib.rs\n@@", "Editing lib.rs"),
        ("Edit", "", "Editing files"),
        ("Grep", "fn main", "Searching fn main"),
        ("google_web_search", "anything", "Searching the web"),
        ("WebFetch", "https://me:pw@example.com/a?b", "Reading example.com"),
        ("web_fetch", "summarise https://example.org please", "Reading example.org"),
        ("Agent", "Survey the code", "Running agent: Survey the code"),
        ("Task", "", "Running an agent"),
        ("ask_user", "x", "Asking you a question"),
        ("mcp__browser__navigate", "", "Using navigate"),
        ("Frobnicate", "", "Using Frobnicate"),
        ("", "", "Working"),
    ])
    func line(tool: String, detail: String, want: String) {
        #expect(Activity.line(tool: tool, detail: detail) == want)
    }

    @Test func longLinesAreCut() {
        let got = Activity.line(tool: "Grep", detail: String(repeating: "é", count: 80))
        #expect(got.count == 60)
        #expect(got.hasSuffix("é…"))
        #expect(Activity.cut("short") == "short")
    }
}
