# Ahti project rules

- Ahti finds what takes space on a Mac and has not been used for long, shows it on a map (size
  against time without use) and moves it to the Trash. Bundle identifier `io.bobuk.ahti`.
- Shared UI and infrastructure come from BobukKit, a SwiftPM package pinned in `Package.resolved`;
  read `README.md`, `AGENTS.md` and `COOKBOOK.md` in `.build/checkouts/BobukKit/` (read-only; there
  after `Scripts/update_bobukkit.sh --locked`) before adding windows, controls, processes or chat
  code here, and follow the Project rules (the root `AGENTS.md` of the bobuk-io workspace).
  `Scripts/release/` and the kit's entry points in `Scripts/` are managed copies of BobukKit's
  `ReleaseKit` at the same revision; never edit them here. A new kit comes in with
  `Scripts/check.sh`; repeat checks with `Scripts/check.sh --locked`.
- `AhtiCore` is pure logic: `Rules` (what a path is and what its removal costs), `Walker`, `Inside`,
  `Shelf` (parts that go to the Trash) and `Tool` (parts only their own program removes), `Scale`
  and `Lens` (the map), `Remover`, `Jev`, `Advisor`. No AppKit there.
- The first scan stays fast: `Walker(ties: false)`, no Spotlight, no Xcode. What is slow to learn goes
  to `Model.learn`, which gives way to every action; until it ends (`Level.settled`) nothing is
  proposed, and `Level.chosen` keeps what the person marked.
- The code speaks English: every text a person sees is `L("…")`, a number with its word is `L(n, "%@ file|%@ files")`,
  and ru and uk stand in `Sources/AhtiCore/Resources`. After a change of texts run `Scripts/release/localize.py`; the tests
  fail on a missing translation. `BOBUKKIT_LANGUAGE=ru` draws previews in one language. Text that a model reads stays English.
- A root view reads `theme` in its own `body`, never in a `rootView` closure: that one runs once and
  keeps the old colours.
- Only `Remover` changes the disk. Everything goes to the Trash after a new check of the same file;
  only a `Tool` deletes, after the person's yes. A new rule never marks personal or unclear things.
- A build (`Rule.build`) lies among a person's files. The app marks it only when `Git.check` has passed it
  (`Level.cleared`), from what the walk noted (`Finds`), with no second walk; before the move it is read again. A part
  that could not be read and a git that gives no answer are risks. New kinds of builds use `Rules.build`, never `regen`.
- `Docker` works out the connection from files and variables and starts `docker` only with the `--host` of a known socket of
  this Mac (`Docker.isKnown`), again right before a prune. The only command that changes anything there is `docker builder prune`.
  Tests use `FakeDocker`, never a real one.
- `Model.mode` says what the window shows, and every action looks at it first: what acts on the map does nothing while the map is
  hidden. A new mode is a case of `Model.Mode`, with its title in `ContentView` and its branch in `removeMarked`, `readAgain` and `shownItem`. `Model.canShow` says which one may be chosen now.
- `Applications` reads the apps and their files and changes nothing. What is unknown (running, other copies, Homebrew) is a no,
  never a guess. The app goes first, then each chosen file, and each is checked again. `Rules.mayRemoveWithApp` opens places only
  for the files of that app; `mayRemove` stays as strict as it is. An app of Homebrew goes only through `Tool.brew` and
  `Remover.uninstall`, never to the Trash. Tests use a fake `brew` and made-up running programs, never the real ones.
- CPU and Memory: `ProcessUsage.swift` counts and sorts, `ProcessMonitor` reads about every two seconds while `isChosen` (the mode) and
  `isSeen` (the window, from `AppDelegate`) are both true, and `MacProcesses` asks macOS. Each start and each failure begins with no
  baseline; a process is its PID with its start. What macOS does not say is nil and a word, never zero, and there is no sum of RSS.
  Nothing else may read, save or send the list, and nothing there ends a process. Tests use `FakeProcesses`, never the real list.
- What Grew: `Snapshot`, `Growth` and `ScanHistory` (`ScanHistory.swift`) keep finished scans and compare them; `WhatGrew` in the
  app holds the pair on the screen. A path has an exact size, is not there, is under a limit, was not read or was not looked
  at (`Growth.Size`), and only the first two make "new" or "gone": never turn a missing answer into zero. What the walk skips or
  cannot open goes to `Tally.gaps`. A change of the file format raises `Snapshot.format`. `ScanHistory` deletes only its own
  files. Nothing that goes to an agent, Jev or a service may read the history.
- `Agent.all` lists the folders of AI agents and is an allow list: a part that is not in the table is
  hidden and `Rules.mayRemove` refuses it, so a new file of an agent is safe until someone has read
  what it is. Conversations and everything made in them are personal, never recreatable. Take paths
  from the agent's documentation or source, not from a guess.
- `Git` only reads. A repository may come from a stranger: every call goes through `Git.run`, which
  switches off hooks, the file monitor and the filters of the repository. Only `Git.ask` uses the
  network, on a click and outside the repository. A new check that finds a loss goes to `risks`.
- Nothing a model says (Jev or a chat agent) removes a thing. A chat agent adds and marks only through
  its `ahti` block (`Advisor.read`, `Model.choose`, `Model.add`): numbers from the list it got, or
  paths that `Named.find` has checked with the rules and the disk. `Level.pinned` keeps them in the
  list outside the corner. The chat always says what was marked. Agents start only through
  `Advisor.launch`, in its sandbox; what they get is names, folders, sizes and dates.
- Tests and manual checks use a made-up home folder (`Home` in the tests, `AHTI_HOME`,
  `AHTI_APPS` and `AHTI_BREW` for the app), never the real one, and a fake agent, never a real account. Previews:
  `BOBUKKIT_PREVIEW_DIR=<dir> swift test --filter Preview` draws the windows on invented things.
- Design: `docs/design.md`.
- Version control is spruce (`.spruce/config.toml`): one branch is one task, `spruce commit` has no
  message, `spruce desc` sets the message on main. `main` is local; the Merge train of CM moves it and
  pushes it to `bobuk-io/ahti`.
- The Homebrew cask is `Scripts/homebrew_cask.rb`; the Deploy fills in the version and writes it to the tap.
  Its `zap` names only what this app makes: an older app with the same name kept its own files in
  `~/Library/Application Support/Ahti`.
- Plans and decisions the person should read go to a folio file: `folio new`, then `folio open`. It lands
  in `.folio/`, which git ignores; what was decided goes to lorebook with `lb add`.
- Releases use the shared kit (`Scripts/release/README.md`), like every bobuk-io app. Never run
  `Scripts/release_next.sh`, `Scripts/release.sh`, `Scripts/publish.sh` or `Scripts/install.sh` in a
  Ticket; `Scripts/release/doctor.sh` and the offline `Scripts/release/test_kit.sh` are safe checks.

<!-- lorebook:begin -->
## Project memory (lorebook)

This project keeps its memory (decisions, area specs, logic, maps, plans) in lorebook. Read and write it only with `lb`; never open files under .lorebook/.

- Before work: `lb context <files you will change>` (add `--query "<topic>"`). Before you change behaviour: `lb search <words>`, then `lb show <KEY>` or `lb show <KEY>#<n>` for one chunk.
- After a decision (a choice someone could later ask "why?" about): `lb add --area <area> --title "…" --text "…"`, with `--why`, `--ref <path>`, `--replaces <KEY>` when it changes an earlier one; then a bullet in the area spec with `lb edit spec-<area> --base <version> …`.
- Branches: `lb status`; after a pull, `lb renumber`. Before you finish: `lb check` must say "memory ok".
- The lorebook skill has the details; `lb --help` lists every command.
<!-- lorebook:end -->
