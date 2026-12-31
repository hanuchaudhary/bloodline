# Notch

Shows what your coding agents (Claude Code, Codex, OpenCode, Copilot CLI, Gemini CLI) are doing, in the MacBook notch.
It only reads the agents' own files. It also shows and controls Nothing and CMF earbuds, tested with CMF Buds 2.
Two versions of the same app; `blood-notch` is the main one:

| Folder | Built with | Needs | Build and test |
|---|---|---|---|
| `blood-notch` | [Blood](https://blood-lang.org) 0.0.28 | macOS 15, Blood, Command Line Tools | `sh tools/bundle.sh`, `blood test` |
| `mac-notch` | Swift and SwiftUI | macOS 26, Command Line Tools | `sh tools/bundle.sh`, `swift test` |

Run one at a time: both sit on the notch.
