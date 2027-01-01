# Bloodline

Your coding agents, alive in the MacBook notch. Bloodline shows what Claude Code, Codex, OpenCode, Copilot CLI and Gemini CLI
are doing, tells you when one needs you or finishes, and jumps to its terminal or the Claude app with a click. It also shows
and controls Nothing and CMF earbuds, tested with CMF Buds 2.

<img src="docs/open.png" width="456" alt="The open notch listing four sessions: one needs approval, one failed, one is working and one is done">

It only reads the agents' own files, and never writes to them.

## Install

There is no download yet, so you build the app yourself. You need:

- a Mac with Apple silicon and macOS 15 or later
- the Command Line Tools: `xcode-select --install`
- [Blood](https://blood-lang.org) 0.0.28, in `~/.blood/bin`

```sh
git clone https://github.com/hanuchaudhary/bloodline.git
cd bloodline
sh tools/bundle.sh
ditto build/Bloodline.app /Applications/Bloodline.app
open /Applications/Bloodline.app
```

The build script puts the app in `build/Bloodline.app`, inside this folder. `ditto` copies it to Applications, where Finder and
Spotlight find it like any other app.

## Use

Bloodline has no Dock or menu bar icon: it lives in the notch, or in a small pill at the top of a screen without one.

- **Open it:** move the pointer to the notch.
- **Go to a session:** click it.
- **Settings:** the gear in the open notch. Choose the agents, the look and sounds, and turn on Open at login.
- **Quit:** the power button in the settings.
- **Update:** quit, run `git pull`, then build and copy it again.
- **Remove:** turn off Open at login, quit, and delete `/Applications/Bloodline.app` and
  `~/Library/Application Support/Bloodline`, which holds the settings.

When a session needs you, the notch grows by a row with its question. It does the same for one that finishes while others still
run. It stays quiet about a session whose terminal app or Claude chat is already in front.

## Develop

Written in Blood, with a little Objective-C for macOS.

```sh
export PATH="$HOME/.blood/bin:$PATH"
blood check && blood test
sh tools/bundle.sh && open build/Bloodline.app
```

| Folder | Holds |
|---|---|
| `src/app` | the window, timers and messages |
| `src/view` | everything drawn |
| `src/agents` | one reader for each agent, and the scanner thread |
| `src/buds` | the earbuds' protocol |
| `src/mac` | macOS: windows, Core Animation, Bluetooth, processes, terminal jump |
| `src/model` | shared types and settings |
| `tests` | tests |
| `tools` | build script, icon, and review pictures of every state |
| `assets`, `docs` | provider logos, pictures for this page |

## License

[MIT](LICENSE). The agents' names and logos belong to their owners.
