# Security policy

## Reporting a vulnerability

Please report security issues privately by email to **bobuk@rubedo.cloud** with the subject
`Ahti security report`. Do not disclose them in public before we have had an opportunity to
investigate. Include the Ahti and macOS versions, reproduction steps and the expected impact.

This is a small community project. Reports are handled on a best-effort basis; there is no
guaranteed response or fix deadline. Fixes target the latest version.

## Security model

- Things go to the Trash and can be put back. Before each move the file is checked again: the same
  file, no links on the way, an allowed place. Parts that only their own program can remove (uv,
  npm, Ollama, simulators, Android SDK, the build cache of Docker) are deleted after a question.
- An app is removed only when it is the same app, not running and installed in a way that is known, all checked again right
  before. Its files go only when they bear its identifier and no other app uses it; an unclear answer means no. What the
  person did not choose stays.
- An app that Homebrew installed is removed only by the brew of the prefix that owns it, with `uninstall --cask` and the
  name from its own record, after a question that shows the command. There is no shell, `sudo` or `--zap`, and no other
  way is tried when it fails.
- The list of processes is only read, while its table is on the screen, and kept in memory only. It is not saved or logged and
  goes to no agent and no service. Ahti ends no process and asks for no higher rights to see more.
- Docker is asked only through a known socket of this Mac, which is worked out from files and variables before
  `docker` starts and again before a removal. A server is never contacted, and only `docker builder prune` runs.
- Mail, messages, passwords, iCloud files, `.ssh` and other private places are never listed.
- From the folders of AI agents only the parts named in a table can be removed; logins, settings, memory
  and databases are refused. No conversation is read: names, sizes and dates only. Before the move
  Ahti looks which files programs hold open.
- Git is asked about repositories without starting anything that their own settings name (hooks,
  file monitors, filters) and without changing them. The server is asked only on a click, over
  HTTPS or SSH.
- Nothing leaves the Mac by itself. Jev and the chat agent get names, sizes and dates only when the
  person asks them; no file content is sent. The Jev key is kept in Keychain.
- Finished scans are kept in `~/Library/Application Support/Ahti/history`, readable only by the person: names, folders,
  sizes and dates, no file content. They go to no agent and no service, and the sandbox of the agent cannot read them.
- The chat agent runs in a sandbox: it writes only to its own and temporary folders, cannot read the
  visible folders of the home folder, keys, mail and browsers, and cannot start programs outside
  it. Its answers are data: they can add things to the list and mark them, never
  remove them. A path it names must exist, lead through no link and be a place Ahti may touch.
