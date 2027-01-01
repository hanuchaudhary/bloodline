# Bloodline

Your coding agents, alive in the MacBook notch. Bloodline shows what Claude Code, Codex, OpenCode, Copilot CLI and Gemini CLI
are doing, tells you when one needs you or finishes, and jumps to its terminal or the Claude app with a click. When a session
finishes or needs you, the closed notch grows by a row to say so, with a sound you can turn off. It also shows and controls Nothing and CMF
earbuds, tested with CMF Buds 2.

It only reads the agents' own files, and never writes to them.

Written in [Blood](https://blood-lang.org) 0.0.28, with a little Objective-C for macOS. It needs macOS 15 or later on Apple
silicon, and the Command Line Tools to build.

```sh
sh tools/bundle.sh          # builds build/Bloodline.app
open build/Bloodline.app
blood check && blood test
```

| Folder | Holds |
|---|---|
| `app` | the window, timers and messages |
| `view` | everything drawn |
| `agents` | one reader for each agent, and the scanner thread |
| `buds` | the earbuds' protocol |
| `mac` | macOS: windows, Core Animation, Bluetooth, processes, terminal jump |
| `model` | shared types and settings |
| `tests`, `tools`, `assets` | tests, build scripts and icon, provider logos |
