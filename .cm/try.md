# Try Ahti: remove an app, and look at CPU and memory

Ahti is a Mac app that shows what takes space and moves it to the Trash. This guide shows its
Applications mode on made-up apps, and its CPU and Memory mode. Your own apps, files and Homebrew are not used. CPU and Memory has no
made-up data: it shows the processes that really run on this Mac. It only reads them, and only on the screen.

`ran` means that the command was run while this guide was written. `not run` means that it was not.

## 1. Start and stop

You need macOS 14 or later and Xcode with Swift 6.2. Run all blocks in one terminal, in the folder of
the project. Keep that terminal open: the variables live there.

Build the app (`ran`):

```sh
swift build
```

Make a temporary home folder with four small apps and a fake Homebrew (`ran`):

```sh
D="$(cd "$(mktemp -d)" && pwd -P)"
L="$D/home/Library"; B="$D/homebrew"
mkdir -p "$D/home/Applications" "$D/apps/Suite" "$L/Preferences" "$L/Caches/demo.preview" \
  "$L/Application Support/demo.preview" "$B/bin"

echo 'int main(void) { for (;;) pause(); }' | cc -include unistd.h -x c -o "$D/wait" -

app() {  # app PATH IDENTIFIER
  mkdir -p "$1/Contents/MacOS"
  cp "$D/wait" "$1/Contents/MacOS/demo"
  printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<plist version="1.0"><dict>' \
    "<key>CFBundleIdentifier</key><string>$2</string>" \
    '<key>CFBundleShortVersionString</key><string>1.0</string>' \
    '<key>CFBundlePackageType</key><string>APPL</string>' '</dict></plist>' > "$1/Contents/Info.plist"
}
cask() {  # cask NAME PATH
  mkdir -p "$B/Caskroom/$1/1.0"
  ln -s "$2" "$B/Caskroom/$1/1.0/$(basename "$2")"
}
app "$D/apps/Uninstall Preview.app" demo.preview
app "$D/apps/Suite/Busy.app" demo.busy
app "$D/apps/From Homebrew.app" demo.brewed
app "$D/home/Applications/Two Owners.app" demo.twice

echo settings > "$L/Preferences/demo.preview.plist"
echo cache > "$L/Caches/demo.preview/cache"
echo work > "$L/Application Support/demo.preview/project"

cask from-homebrew "$D/apps/From Homebrew.app"
cask one "$D/home/Applications/Two Owners.app"
cask two "$D/home/Applications/Two Owners.app"
printf '%s\n' '#!/bin/sh' "echo \"\$*\" >> '$D/brew.log'" "rm -rf '$D/apps/From Homebrew.app'" > "$B/bin/brew"
chmod +x "$B/bin/brew"
```

Start one of the made-up apps, so that it is running (`ran`):

```sh
"$D/apps/Suite/Busy.app/Contents/MacOS/demo" & BUSY=$!
```

Start Ahti on this folder (`ran`). Set both `AHTI_HOME` and `AHTI_APPS`: without them Ahti looks at your
real home folder and your real apps.

```sh
AHTI_HOME="$D/home" AHTI_APPS="$D/apps" AHTI_BREW="$B" .build/debug/Ahti & AHTI=$!
```

Stop it: close the window, or (`ran`):

```sh
kill "$AHTI" "$BUSY"
```

Remove the made-up files (`ran`). If you moved a made-up app to the Trash and did not put it back, it is in
your real Trash under its made-up name; delete it there by hand.

```sh
rm -rf "$D"
```

## 2. What you can do

1. Press **Applications** at the top of the window, or Command-U. The list has four apps.
2. Type `pre` in the search field. Only "Uninstall Preview" stays. Clear the field.
3. Choose "Uninstall Preview". On the right you see its path, version, size, state and how it goes. Below are
   three groups: Settings, Caches and logs, Data. None is chosen.
4. Choose Settings and press **Move to Trash…**. Read the question, then press Return. Nothing changes.
5. Press **Move to Trash…** again and then **Move to Trash**. Press **Put Back**, or Command-Z.
6. Choose "Busy" and press **Move to Trash…**. Ahti asks you to close it. Run `kill "$BUSY"` (`ran`) in the
   terminal and press **Try Again**. Now the question comes. Press **Cancel**.
7. Choose "Two Owners". The button does not work, and the reason stands beside "How it goes".
8. Choose "From Homebrew" and press **Uninstall with Homebrew…**. Read the command, then press
   **Uninstall for Good**.
9. Read what the fake Homebrew was asked to do (`ran`, before the click the file is not there):

```sh
cat "$D/brew.log"
```

10. Press **CPU and Memory**, or Command-P. First every line of your own says "Measuring…"; about two seconds later it has a CPU number.
11. Make one core busy from the terminal (`ran`), and type `yes` in the search field:

```sh
yes > /dev/null & YES=$!
```

12. Press **RSS** above its column, then **CPU** again. End the busy process (`ran`): `kill "$YES"`. Its line goes with the next
    measurement.
13. Minimize the window and bring it back. The table begins anew with "Measuring…".
14. Press **Map** or Command-1 to go back to the map. It is empty: the made-up files are too small for it.

## 3. What to expect

- In step 5 the app and its settings go to the Trash. The cache and the data stay. **Put Back** returns both.
- In step 8 the app is deleted and is not in the Trash. The file `brew.log` has one line:
  `uninstall --cask from-homebrew`. There is no `--zap`.
- In step 7 nothing can be removed: two casks claim the app, and Ahti does not guess.
- In step 11 `yes` shows about 100%: that is one busy core. Processes of the system, such as `launchd`, say "Not available" and not zero;
  the line under the table counts them.
- While a question is on the screen, Return and Esc both mean Cancel.

Limits:

- Only `/Applications`, `~/Applications` and the folders right inside them are read. Apple's apps and Ahti
  are not listed.
- Ahti looks in six places of the Library and takes only names that are exactly the identifier of the app. It
  does not find every trace.
- macOS may not let Ahti move an app from the App Store. Then nothing changes.
- Theme and window position of this run are kept in the normal settings of your account.
