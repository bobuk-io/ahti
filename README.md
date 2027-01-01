# Ahti

**A disk cleaner that knows what a developer keeps.** Ordinary cleaners see "a 40 GB folder". Ahti sees
DerivedData of a project you left in spring, a `target` that will build again, three old toolchains, an Android
emulator nobody starts, models you tried once, half a year of conversations with Codex, and a git worktree with
two commits that exist nowhere else.

It puts everything big on one map, size against time without use, says in words what each thing is and what
happens if it goes, and moves what you choose to the Trash.

**macOS 14 or later · Apple silicon and Intel · 0BSD.** In English, Russian and Ukrainian.

## Install

```sh
brew install --cask bobuk-io/tap/ahti
```

If Homebrew asks you to trust the cask, run `brew trust --cask bobuk-io/tap/ahti` and repeat. Or download the ZIP
from [Releases](https://github.com/bobuk-io/ahti/releases/latest), unzip it and move Ahti.app to `/Applications`.
The app is signed with a Developer ID and notarized; each release has a SHA-256 checksum.

Update with `brew upgrade --cask bobuk-io/tap/ahti`, or replace the app. Ahti does not look for updates itself.

macOS asks for access to Desktop, Documents and Downloads. To see the whole home folder, turn Ahti on in System
Settings › Privacy & Security › **Full Disk Access**; without it Ahti says how many folders stayed closed.

## What it knows

Double-click a folder and it opens into parts with names, not into files:

| | Goes to the Trash | Removed by its own program | Only to look |
|---|---|---|---|
| Node | npx programs, Bun and Yarn caches, versions (nvm, fnm, Volta) | npm cache (`npm cache clean KEY`) | `node_modules`, pnpm store |
| Rust | crates, git crates, toolchains, parts of `target` | | |
| Swift, Xcode | parts of `.build`, SwiftPM cache, toolchains and SDKs, DerivedData, archives, previews | | |
| Go | modules by name, installed versions | | build cache |
| Python | conda environments, versions (pyenv, uv) | uv cache, uv tools | pip cache, pipx programs |
| Java and others | Maven, Gradle, SDKMAN, asdf, mise, rbenv, CocoaPods, Dart, Homebrew downloads, Vagrant boxes, Playwright browsers | | |
| Emulators | Android emulators (each with its `.ini`) | simulators and their iOS systems (`simctl`), Android SDK packages (`sdkmanager`) | Lima, Colima |
| Docker | | build cache (`docker builder prune`) | the disk with images, containers and volumes |
| AI agents | conversations by project or month, pictures and plans from them, copies for undo, caches, logs, add-ons, old versions of the agent, worktrees | | |
| Models | LM Studio, Hugging Face | Ollama; Hugging Face with a shared store (`hf cache rm`) | parts of one model |
| Not for work | Steam games, Minecraft worlds and files, renders in Final Cut and iMovie libraries, Lightroom previews, Adobe, Resolve and Spotify caches, iPhone firmware, CrossOver bottles | | Telegram, WhatsApp, device backups |


- **AI agents**: Claude Code (a second `CLAUDE_CONFIG_DIR` like `.claude-work` too), Codex, Gemini CLI and
  Antigravity, pi, omp, OpenCode, MiMo Code, Copilot CLI, Cursor, Windsurf, Grok, Kimi, Qwen Code, Droid,
  Command Code, Kiro, Vibe, Amp, Goose, OpenHands, OpenClaw, Continue, Zed, and Cline, Roo Code and Kilo Code in the
  editors. Settings, logins, memory, skills and databases are not listed and cannot be removed in parts.
  What a program holds open, a conversation changed within the last hour and the version in use stay.
- **Git**: beside a project or worktree Ahti says what would be lost: changes that are not committed, commits that
  were never pushed, stashes, `.env` files that git does not keep.
- **Builds that are more than builds**: `target`, `.build`, `node_modules`, DerivedData and the like come back, but not
  everything in them has to. Ahti looks for files that git keeps in such a folder, for repositories with work that is
  nowhere else, and for program keys (`*-keypair.json`), and says what it has found. Copies of packages that SwiftPM and
  Xcode clone for themselves count as downloads, unless someone has committed in them.
- **What removed apps have left**: a folder in `~/Library/Containers` says "App removed" when the note that macOS keeps in
  it names the app, and that app is neither on this Mac nor running. A name of a folder alone, a note that cannot be read, a
  folder shared by several apps or a check without an answer proves nothing, and then Ahti says nothing.
- **Clones**: uv and other tools fill the disk with APFS clones that look full-sized but share their blocks.
  Ahti shows both numbers, the size and what the removal really frees.

## How to use it

1. Open Ahti. The map comes after the first reading of the disk; what is slow to learn follows.
2. Drag the amber corner, or pick a size and an age above the map. Everything beyond it goes into the list.
3. Look at what is marked, look inside folders, press **Move to Trash**. Cmd-Z brings things back.

Beside the button stands what it will do: how many things are marked, how much space comes free and when. While Ahti
still looks for clones it says "at most"; when clones hold a noticeable part, it also says how big the things look. The
line below names the strongest risk among the marked things: work that git has nowhere else, then personal things, unclear
things, programs, and at last what comes back by itself. Where a program deletes its own parts, the line always says that
they go past the Trash and that it cannot be undone.

On the map a name stands beside its dot, or a little away with a thin slanted line that leads to it. An upright line with
a foot is something else: it goes down to what the removal really frees. A crowded map hides the names of less important
things first, those outside the corner; zoom in to see them, or point at a dot to read its card with the full name.

| Keys | |
| --- | --- |
| Wheel, pinch, Cmd-= Cmd-- | Zoom the map around the pointer; Cmd-0 shows all of it |
| Double-click or Cmd-Down, Cmd-Up | Into a folder and back |
| Up, Down | The previous or the next thing in the list, also shown on the map; marks stay as they are |
| Space | Mark or unmark |
| Cmd-Delete, Cmd-Z | Move to the Trash, bring back |
| Cmd-J | Sort things out with an agent |
| Cmd-R, Cmd-Shift-R | Read the disk again, show in Finder |
| Cmd-G | What has grown between two scans |
| Cmd-1, Cmd-D, Cmd-U, Cmd-P | The map, files with the same contents, apps, CPU and memory |

Every file or folder of 200 MB or more is on the map. The four colours say what a removal costs: green comes back by
itself, blue is a program, orange is personal, grey is unclear.

## What grew

Ahti saves every finished scan. **What Grew** (Cmd-G, or the button above the list) compares two of them: the two latest,
or any pair you pick by date. After the very first scan there is nothing to compare yet, and the window says so. A scan
that was stopped is not saved.

The largest increase comes first, then smaller ones, then what has shrunk or gone, each with the size before, the size
after and the difference. These are sizes on the disk; what a removal would free is another number and stays on the map.
Ahti says "new" or "no longer there" only when that scan has really looked:

- A folder that was closed in one of the scans, or lay outside of what it looks at, stands under "Cannot be compared",
  without a difference. So does a thing with a part that only one of the scans could read.
- A thing that crossed the 200 MB of the map shows both sizes. When the scan where it was small did not note it by name,
  you see "under 40 MB" and "at least +1.3 GB" instead of a made-up zero.
- Files with several names (hard links) are counted where they are met first, so a difference that they alone can
  explain is not called growth.
- Differences under 1 MB are left out. So are the Docker build cache and the systems of the simulators: their sizes come
  from other programs and not from the scan.

The history stays on this Mac, in `~/Library/Application Support/Ahti/history`: names, folders, sizes and dates, and which
folders were closed. Ahti keeps up to 20 scans and 50 MB; when there is more, the oldest go. A record that alone is too
big is not saved, and Ahti says so. One scan or all of them can be deleted in the same window; the folders they tell of
are not touched. Agents and Jev never get the history, and the sandbox of the agent keeps it closed.

## Applications

**Applications** (Cmd-U, or the button at the top) removes an app and, when you choose so, the files it keeps in your Library.
It has nothing to do with the map: every app is in the list, big or small, used yesterday or never.

**Which apps.** Those in `/Applications` and `~/Applications` and in the folders right inside these two. Apps that lie deeper,
elsewhere or inside another app are not listed, and neither are links, Apple's own apps and Ahti. Two apps with one name are two
lines, each with its folder. Beside each app stand its size, whether it is running and how it goes. What Ahti could not find out is
called unknown, and a folder that could not be read is named under the list. Search by name; sort by name, size or folder.

**Which files.** Ahti looks in six places of `~/Library`: Preferences, Caches, Logs, Application Support, Containers and Saved
Application State. It offers only what bears exactly the identifier of this app, or of a part of it, and only when no other app
it can find uses the same one. Containers that apps share, files of another copy and similar names stay, with the reason under
"Not offered". When not all apps could be looked at, the files are not offered either. **This does not find every trace of an
app**: files under other names, in other places, login items, helpers and drivers stay where they are.

**What goes is your choice.** The files stand in three groups, settings, caches with logs, and data, and none is chosen in advance.
Data can hold documents, projects and history that are nowhere else. Before anything moves you see each path, its size when it is
known and what you lose; Return and Esc both mean Cancel.

- **To the Trash**: most apps. The app goes first, then the files you chose, and right before each move Ahti checks again that it is
  the same thing, that it still belongs to this app and that the app is not running. What has changed or is refused stays, and you
  see what moved and what did not. Cmd-Z or **Put Back** returns everything until you empty the Trash, and never over something that has
  taken the place since.
- **A running app** stays. Ahti does not close it: close it yourself and press **Try Again**.
- **By Homebrew**: when the records of Homebrew show clearly that a cask installed this very app. This is another action with a
  question of its own, and **it cannot be undone**: `brew uninstall --cask NAME` deletes the app past the Trash, with what the
  cask itself names. Ahti shows the exact command, runs the brew that owns the app and adds no `sudo` and no `--zap`. Your
  settings, caches and data cannot be chosen there. Afterwards Ahti looks whether the app is gone and says so; when brew fails or
  is stopped, Ahti deletes nothing in its place.
- **Way unknown**: when several casks claim the app, a record cannot be read or brew is missing, Ahti says why and does not
  remove the app at all, not even to the Trash.

macOS may refuse to move an app that belongs to another user or to the system, as apps from the App Store do. Then nothing
changes, and Finder can move it with your password.

## Duplicates

**Duplicates** (Cmd-D, or the button at the top) finds files with exactly the same contents and lets you move the
copies you do not need to the Trash. It is a search of its own and starts only when you press **Find Duplicates**.

It looks at files of 10 MB or more. Write another size to change that; 0 looks at every file, empty ones too. The 200 MB of
the map do not matter here. Files of one size are told apart by short samples, and those that are still alike are compared
byte by byte to the end. While it works you see the stage, how much is checked and how much was read. **Stop** ends it at
once, and then nothing is shown.

**This is the one place where Ahti reads what is inside your files.** The scan for the map goes by names, sizes and dates and
never opens them for this. The search reads whole files, only on this Mac, and keeps nothing of them: contents, samples and
results go to no log, no history, no agent and not to Jev.

- **Where it looks**: your own folders in the home folder, on the same disk. Programs and their data, builds, caches,
  folders of AI agents, folders that open as one document (a Photos library, an app), hidden and private places, links
  and other disks stay out.
- **iCloud and other clouds**: a file that is not on this Mac is left out and never downloaded.
- **Git**: a file that a repository or a worktree keeps is never offered. When git gives no answer, its files stay out too.
- What was left out, changed meanwhile or could not be read is counted under "Not compared", with the reason.

Groups that can free the most come first. Nothing is marked in advance. Mark files by hand, or let a group or all groups keep
the oldest file, the newest one or those in a folder you pick; a group with no file in that folder stays as it was. One
file of every group always stays, and Ahti does not let you mark the last one.

"Frees" is a careful estimate of what comes free once the Trash is empty. Two names of one file (hard links) are one file here
and go together. Blocks shared with a clone, or with a name outside the search, are not counted as free, and where the
disk gives no answer it says "not known". The free space may grow by less, or later, because of snapshots.

Before each file moves, Ahti checks it and every file that stays once more: same place, same file, not kept by git. Then it
compares the whole contents again with one of those that stay. What has changed stays where it is, with the reason beside it. Cmd-Z puts the files back and never
over a file that has taken the place since. Between this check and the move a very short moment remains in which another
program could still change a file; the Trash keeps what was moved.

Similar photos, whole folders and replacing copies with clones are not a part of it.

## CPU and Memory

**CPU and Memory** (Cmd-P, or the button at the top) shows what the running processes take right now: name, PID, CPU and resident
memory (RSS). Search by name; press **CPU** or **RSS** above a column to put the highest first. It is only to look at: Ahti ends
no process and frees no memory. It works while the disk is still being read.

- **CPU** is the processor time a process has used between two measurements, divided by the time that has really passed. **100% is
  one core that is busy all the time**, so a process with several threads can show more, up to 100% for every core of the Mac. One
  measurement says nothing about now: a process that has just been seen for the first time says "Measuring…" until the next one.
- **RSS** is the part of a process that lies in memory at this moment, in the decimal units of Finder. Processes share libraries and
  other pages, and each of them counts the shared part as its own; compressed and swapped memory is not in it. So the numbers
  **do not add up to the memory in use**, and Ahti shows no sum. Activity Monitor shows another measure by default.
- **Not available** is not zero. macOS tells an ordinary app the numbers only of your own processes; those of the system and of
  other users are in the list by name, and the line under the table says how many they are.
- **When it measures**: about every two seconds, only while this mode is open and the window can be seen. In another mode, or with
  the window closed, minimized, hidden or wholly covered, it stops at once and forgets the numbers, and then begins anew. The time of
  the measurement stands above the table. When macOS gives no answer, the old numbers go and Ahti says so. A PID that macOS has
  given to another process counts as a new process.

## What it does not do

- **It deletes nothing by itself.** Things go to the Trash, and only when you press the button. A few parts can only be
  removed by their own program (`simctl`, `sdkmanager`, uv, npm, Ollama, `docker`, and `brew` for its apps); that has no way back, so Ahti asks first.
- **It marks in advance only what comes back.** Caches and builds untouched for 7 days and programs with a known last
  launch. Personal and unclear things, models, simulators and toolchains are never marked, and inside a folder nothing is.
  A build is marked only after a look at what is in it. When a part of it cannot be read, or it lies in a repository and
  git gives no answer, it stays unmarked and Ahti says why. What a removed app has left is never marked, not even its cache:
  you choose it yourself, and it goes to the Trash like the rest.
- Mail, messages, passwords, iCloud files, `.ssh`, `.config` and other private places are never listed.
- Before a move every thing is checked again: same file, no links on the way, allowed place, and git and the insides of
  builds once more. If something has come into it meanwhile, Ahti asks first, and nothing moves until you answer.
- **Of Docker it removes only the build cache, and only on this Mac.** The estimate comes from Docker and stands on the map
  apart from Docker's disk, when it is 200 MB or more. After your yes, `docker builder prune` deletes all build cache that is
  not in use, past the Trash and with no way back, and the next builds take longer. Images, containers and volumes stay. The
  space comes free on Docker's disk; the Mac gets it when that disk shrinks.
  Ahti first works out which Docker the context and `DOCKER_HOST` mean, and does it again right before the removal. It
  uses only the sockets of Docker Desktop, OrbStack, Colima, Lima and Rancher Desktop in their usual places. Any other
  connection, such as a server or Docker Offload, is not contacted, not even to measure. With Docker missing or stopped,
  everything else works as before.
- Steam, Final Cut and a running Android emulator must be closed first.
- A folder that does not look as expected is shown as it is; for uv, npm, Ollama, simulators and the Android SDK it can
  then only be looked at.

"Frees" is an estimate: local snapshots of Time Machine may hold removed files for about a day, and a changed clone may
hold a part of an old one.

## Sorting out with an agent

Cmd-J opens a chat with an agent you already have: Codex by default, or Claude, Gemini, Kimi and the others that speak
ACP. It starts with a small model (Luna, Haiku, Flash) and low effort.

- Tell it what should go ("remove the builds of X together with the project"): it adds these things to the list and
  marks them, or takes marks away. The chat says what was marked, what of it is personal and what was refused.
  **The removal itself is always your click.**
- It gets names, folders, sizes, dates and the state in git, and up to twelve names inside unclear folders of programs.
  The home folder is sent as `~`. No file content is sent.
- It runs in a sandbox: it writes only to its own and temporary folders, cannot read your documents, projects, keys,
  mail and browsers, and cannot start other programs.

Separately, [Jev](https://docs.typesafe.ai) can name unclear folders of programs, only when you ask. It gets the folder
name, the name of the folder above and up to twelve names inside. The key is set in Settings.

## Privacy

Ahti has no account, no analytics and no server. By itself it sends nothing. The saved scans never leave the Mac, and neither do the contents that the search for
duplicates reads. In Applications Ahti reads the descriptions of the apps (`Info.plist`), the marks that macOS puts on containers,
the records of Homebrew and the list of running programs, never your documents. That list goes to no agent, no history and not to
Jev. `brew` starts only after your yes, without its analytics and its update of itself; what the cask of an app does when it
is uninstalled is up to that cask.

CPU and Memory reads the names, PIDs, processor time and resident memory of the running processes, and never what is in them or
how they were started. The last two measurements are in memory only while the table is on the screen. They are not saved, not in the
scan history and in no log, and they go to no agent, not to Jev and to no service.

The network is used only on your click: the chat
agent through your account with it, Jev, and "Check with the git Server" (`git ls-remote`). The Jev key is kept in
Keychain. See [SECURITY.md](SECURITY.md).

## Remove Ahti

`brew uninstall --cask bobuk-io/tap/ahti`, or delete the app. With `--zap` its settings and the saved scans go too. The Jev key stays in
Keychain (`io.bobuk.ahti`) until you delete it in Settings or in Keychain Access.

## Build

```sh
swift build
swift test
Scripts/package_app.sh && open build/Ahti.app
Scripts/check.sh --locked    # everything: the app, the pinned BobukKit and the shared scripts
```

`APP_IDENTITY="…" Scripts/package_app.sh` signs with a certificate, so Full Disk Access survives rebuilds.

A new kind of folder is one entry in `Shelf.swift` (Trash) or `Tool.swift` (its own program); an AI agent is one entry
in the table of `Agents.swift`. An agent or a tool you use is missing? Open an issue with its name and the layout of its
folder, without personal names.

The disk is read in two steps. The first walk asks only for names, sizes and dates, so the map comes quickly. Then, in
the background, the app learns the last launches, the systems of the simulators and the clones inside the things on
the map, whether the builds are only builds, and whose containers have lost their app. The first walk has already
noted repositories and keys on its way, so no folder is walked again for that, and git gets two short questions per
repository, however many builds lie in it. Until all of it is known the app marks nothing by itself.

`AHTI_HOME` and `AHTI_APPS` point the app at another tree, where Docker is off until `AHTI_DOCKER` names a program
and Homebrew is looked for only in `AHTI_BREW`, or in `homebrew` inside that home folder. With
them and `BOBUKKIT_PREVIEW_DIR=DIR`, `swift test --filter Preview` draws the window. `AHTI_UV_SAMPLE=CACHE` runs the real uv on a copy. `AHTI_REAL_HOME=DIR`
lets the real npm, uv, simctl and sdkmanager remove one thing each from a prepared home folder. `AHTI_REAL_TRASH=1`
moves made-up folders to the real Trash and back.

Windows, themes and controls come from [BobukKit](https://github.com/bobuk-io/BobukKit), pinned in `Package.resolved`.

## License

0BSD, see [LICENSE](LICENSE). The adapted release scripts keep their MIT license; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
