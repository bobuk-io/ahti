# Ahti

Finds what takes space on a Mac and has not been used for long, and moves it to the Trash.
Written in [Blood](https://github.com/anomalyco/blood) 0.0.25 (pre-alpha), macOS 15 or later.

```sh
./make_app.sh && open build/Ahti.app   # build and run
../.toolchain/bin/blood test             # tests
build/Ahti.app/Contents/MacOS/Ahti --list   # the scan as text
```

## How it decides

- A thing is a file or folder of 200 MB or more. Things never lie inside each other.
- **Comes back by itself** (caches, builds, packages) and **programs** with a known last launch are
  marked in advance, unless used within the last 7 days. **Personal** and **unclear** things are only listed; you mark them.
- "Not opened" is shown only when Spotlight knows it. Otherwise it is "not changed": macOS does not
  record repeated reading, so downloaded models, simulators and toolchains are never marked in advance.
- Mail, messages, passwords, iCloud files, `.ssh` and other system places are never listed.
- Before a move every thing is checked again: same file, not a link, allowed place.
  Nothing is deleted: `/usr/bin/trash` moves it, and "Вернуть из Корзины" (Cmd-Z) moves it back.

## Jev

On request, folders the rules do not know are named by [Jev](https://docs.typesafe.ai). It gets the
folder name, the name of the folder around it and up to twelve names inside. It gets no file contents
and nothing from Documents, Desktop, Downloads, Movies, Music and Pictures. What Jev names is never
marked in advance. The key is `TYPESAFE_API_KEY`, or for the app started from Finder:

```sh
security add-generic-password -s io.bobuk.ahti -a typesafe -w
```

## Checks without your own files

`AHTI_HOME`, `AHTI_APPS` and `AHTI_TRASH` point the program at another tree.
`--smoke --steps sweep,undo,ask,scan` drives the real window hidden; `--shot FILE.png` draws one frame.

## Known limits

- Hard links and APFS clones are counted in full each time, so freed space can be smaller than shown.
- The disk image of Docker and the simulators are one thing each.
