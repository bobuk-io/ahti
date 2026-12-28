# Ahti for macOS

Finds what takes space on a Mac and has not been used for long, and moves it to the Trash.
SwiftUI with the windows, themes and controls of [BobukKit](https://github.com/bobuk-io/BobukKit),
macOS 14 or later. The interface is in Russian. The first version, in Blood, is in `blood/`.

```sh
Scripts/package_app.sh && open build/Ahti.app
swift test
Scripts/check.sh --locked    # everything: the app, the pinned BobukKit and the shared scripts
```

`APP_IDENTITY="…" Scripts/package_app.sh` signs with a certificate, so Full Disk Access survives rebuilds.

## How it works

- Every file or folder of 200 MB or more is a dot by size and time since last use. The corner sets
  the rule; everything beyond it goes into the list. Things never lie inside each other.
- Caches and builds untouched for 7 days and programs with a known last launch are marked in
  advance. Personal and unclear things, and anything named by Jev or an agent, are not.
- "Not opened" is shown only when Spotlight knows it. macOS does not record repeated reading, so
  models, simulators and toolchains are never marked in advance.
- Mail, messages, passwords, iCloud files, `.ssh`, `.config` and other private places are never listed.
- Before a move every thing is checked again: same file, no links on the way, allowed place.
  Things go to the Trash; Cmd-Z puts them back and never writes over anything.

## Zoom

The wheel zooms the map around the pointer, up to 40 times; so do a pinch and two fingers up and
down. Close up, a drag (or the wheel with Option, or sideways) moves the map, and the lines get finer.
Cmd-= and Cmd-- zoom too, Cmd-0 shows the whole map. A thing chosen in the list comes into view.

## Clones

APFS clones look full-sized but share their blocks: the environments of uv are usually clones of its
cache. Every thing therefore has two numbers, its size and what its removal frees. A stem on the map
leads from the first to the second. Clones and hard links that all lie inside one thing, or inside
the marked things together, count once. What would free nearly nothing is not marked in advance.

The disk is read in two steps. The first walk asks only for names, sizes and dates, so the map comes
quickly. Then, in the background, the app learns the last launches, the systems of the simulators and
the clones inside the things on the map; asking about clones everywhere made the walk two to three
times slower. Until all of it is known the app marks nothing by itself.

## Looking inside a folder

Double-click a folder (or Cmd-Down) to see its parts on the same map; Cmd-Up leads back. Both
scales fit the folder. Nothing inside is marked in advance.

Known folders are shown by what lies in them for a person, not by file names:

| | Goes to the Trash | Removed by its own program | Only to look |
|---|---|---|---|
| Node | npx programs, Bun and Yarn caches, versions (nvm, fnm, Volta) | npm cache (`npm cache clean KEY`) | `node_modules`, pnpm store |
| Rust | crates, git crates, toolchains, parts of `target` | | |
| Swift, Xcode | parts of `.build`, SwiftPM cache, toolchains and SDKs, DerivedData, archives, previews | | |
| Go | modules by name, installed versions | | build cache |
| Python | conda environments, versions (pyenv, uv) | uv cache, uv tools | pip cache, pipx programs |
| Java and others | Maven, Gradle, SDKMAN, asdf, mise, rbenv, CocoaPods, Dart, Homebrew downloads, Vagrant boxes, Playwright browsers | | |
| Emulators | Android emulators (each with its `.ini`) | simulators and their iOS systems (`simctl`), Android SDK packages (`sdkmanager`) | Lima, Colima, Docker |
| AI agents | conversations by project or month, pictures and plans from them, copies for undo, caches, logs, add-ons, old versions of the agent, worktrees | | |
| Models | LM Studio, Hugging Face | Ollama; Hugging Face with a shared store (`hf cache rm`) | parts of one model |
| Not for work | Steam games, Minecraft worlds and files, renders in Final Cut and iMovie libraries, Lightroom previews, Adobe, Resolve and Spotify caches, iPhone firmware, CrossOver bottles | | Telegram, WhatsApp, device backups |

- Removal by a program has no way back, so the window asks first. Afterwards it reads the folder again
  and reports what has really gone.
- A thing of several parts (a crate and its sources, a game and its manifest) goes as a whole or stays.
- Steam, Final Cut and a running Android emulator must be closed first.
- A folder that does not look as expected is shown as it is; for uv, npm, Ollama, simulators and the
  Android SDK it can then only be looked at.
- Folders of AI agents: Claude Code (a second `CLAUDE_CONFIG_DIR` like `.claude-work` too), Codex, Gemini CLI and
  Antigravity, pi, omp, OpenCode, MiMo Code, Copilot CLI, Cursor, Windsurf, Grok, Kimi, Qwen Code, Droid,
  Command Code, Kiro, Vibe, Amp, Goose, OpenHands, OpenClaw, Continue, Zed, and Cline, Roo Code and Kilo Code in the
  editors. Settings, logins, memory, skills and databases are not listed and cannot be removed in parts.
  What a program holds open, a conversation changed within the last hour and the version in use stay.
- Folders named by a bundle identifier get the name of their program when it is installed.

A new kind of folder is one entry in `Shelf.swift` (Trash) or `Tool.swift` (its own program); an AI agent
is one entry in the table of `Agents.swift`.

## Sorting out with an agent

Cmd-J opens a chat with an agent that speaks ACP: Codex by default, or Claude, Gemini, Kimi and the
others that BobukKit knows. It starts with a small model (Luna, Haiku, Flash) and low effort.

- The agent gets the names, folders, sizes, dates and the state in git of what is on the map, and up to twelve names
  inside unclear folders of programs. The home folder is sent as `~`. No file content is sent.
- Tell it what should go ("remove the builds of X together with the project") and it adds these
  things to the list and marks them, or takes marks away. The chat says what was marked, what of it
  is personal and what was refused. The removal itself is always your click.
- Things it has chosen stand in the list even outside the corner. A folder that is not on the map,
  such as a whole project, it names by path: the app checks and measures it, and it takes the place
  of its parts on the map. "Remove from the list" in the context menu undoes that.
- Its own advice only stands beside the things; "Mark the suggested" is a click of its own.
- The answer carries all this in a block that the app checks and takes out of the text.
- The agent runs in a sandbox (`Advisor.launch`): it writes only to its own and temporary folders,
  cannot read the visible folders of the home folder, keys, mail and browsers, and cannot start
  other programs through `open`, `osascript` or `launchctl`. What it asks permission for is refused.

## Git

Ahti asks git about every personal or unclear folder that is, holds or lies in a repository, and
shows the answer beside it. What would be lost depends on what it is:

- a worktree: only what is not committed, and commits without a branch; its branches stay in the main
  repository. After the Trash is emptied, `git worktree prune` there forgets it.
- a repository: also commits that were never pushed, stashes, all of the history when there is no
  remote, and the worktrees that live from it;
- a folder in a repository: nothing when it is committed, everything when git ignores it;
- anywhere: `.env` files and keys that git does not keep.

Right before a move git is asked again; if something would be lost, Ahti says what and asks. "Pushed"
means what the last push or fetch has left on this Mac. "Check with the git server" in the context
menu asks the server itself (`git ls-remote`), without passwords or questions.

## Jev

On request, [Jev](https://docs.typesafe.ai) names unclear folders of programs. It gets the folder
name, the name of the folder above and up to twelve names inside. The key is set in Settings (kept in
Keychain) or comes from `TYPESAFE_API_KEY`.

## Checks without your own files

`AHTI_HOME` and `AHTI_APPS` point the app at another tree. With them and `BOBUKKIT_PREVIEW_DIR=DIR`,
`swift test --filter Preview` draws the window. `AHTI_UV_SAMPLE=CACHE` runs the real uv on a copy. `AHTI_REAL_HOME=DIR`
lets the real npm, uv, simctl and sdkmanager remove one thing each from a prepared home folder. `AHTI_REAL_TRASH=1`
moves made-up folders to the real Trash and back.

## Known limits

"Frees" is an estimate: local snapshots of Time Machine may hold removed files for about a day, and a
changed clone may hold a part of an old one.
