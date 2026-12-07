# lx

`lx` is a minimal launcher for macOS: open apps, find files, run your own
scripts, open quicklinks, look up words in the system dictionary, search
clipboard history, pick emoji and symbols, and ask an AI that searches the web.
It runs in the background with no Dock icon, and no menu bar icon unless a
timer runs, and shows a text-only panel set in Iosevka Term.

## Install

```sh
just install
```

This builds a release binary, wraps it in `~/Applications/lx.app` (ad-hoc
signed) and starts it. Requires Xcode 26 or newer and macOS 14 or newer. To use
⌘Space, turn off Spotlight's shortcut in System Settings → Keyboard → Keyboard
Shortcuts → Spotlight.

The app icon is an Icon Composer file, `assets/AppIcon.icon`, so it follows the
system's tinted and clear icon styles.

## Usage

| Key  | Panel     | Action                                                      |
| ---- | --------- | ----------------------------------------------------------- |
| ⌘␣   | launcher  | search apps and commands                                    |
| ↵    | launcher  | open the app or run the command                             |
| ⇥    | launcher  | on a mode command (`define`, `find`), enter it              |
| ⎋    | launcher  | go back a step (an editor, a mode), then close              |
| ⇧⌘V  | clipboard | open clipboard history (once bound, see `init config`)      |
| ⎋    | clipboard | stop searching, then close                                  |
| ↵    | clipboard | paste the entry into the frontmost app and close            |
| ⌘↵   | clipboard | copy the entry to the clipboard and close                   |
| ⌘P   | clipboard | pin or unpin (pinned entries never age out)                 |
| ⌘⌫   | clipboard | delete the entry                                            |
| ⇧⌘⌫  | clipboard | clear history, keeping pinned entries                       |
| /    | clipboard | search; ⎋ or ⌫ on an empty search stops (settings too)      |
| ⌘R   | find      | show the file in Finder                                     |
| ⌘L   | find      | copy the file's path                                        |
| ↵    | emoji     | paste the emoji or symbol into the frontmost app and close  |
| ⌘↵   | emoji     | copy the emoji or symbol and close                          |
| ⌘L   | emoji     | copy the symbol's code point, like `U+2318`                 |
| ↵    | kill      | quit the app, or SIGTERM the process on a port              |
| ⌘↵   | kill      | force quit the app, or SIGKILL the process on a port        |
| ⌘⌫   | timer     | cancel the running timer                                    |
| ↵    | ai        | send the question, following up on the conversation         |
| ⌘↵   | ai        | copy the last answer and close                              |
| ⌘.   | ai        | stop the answer coming in                                   |
| ⌘N   | ai        | start a new conversation                                    |
| ⌘T   | ai        | think harder: low, high, max, then low again                |
| ⌘K   | both      | actions for the selection; type to filter, ⎋ goes back      |
| ⌘1–9 | both      | select the nth visible row; holding ⌘ shows the numbers     |
| ↑ ↓  | both      | move the selection (scroll the definition when defining)    |
| ↑    | launcher  | on an empty query, recall past queries; ↓ goes back         |
| ↑    | launcher  | on `=`, recall past calculations only                       |

Typing arithmetic in the launcher shows the result as the first row; ↵ copies
it. It handles `+ - * / % ^`, parentheses, `pi`, `e` and `sqrt abs round floor
ceil ln log sin cos tan`. A leading `=` forces it, e.g. `=pi`.

Typing a conversion like `5 km to mi`, `100f in c` or `1/2 cup as ml` shows the
converted amount; ↵ copies the number. The amount can be any arithmetic. It
knows length, area, volume, mass, temperature, time, speed, data (`MB`, `Mb`,
`MiB`), energy, pressure and angle units, by symbol or name.

When no app or command name starts with the query and it is no calculation or
conversion, rows follow that run it in modes like `define …` and
`find …`, and a "search the web for …" row; ↵ opens `search_url` with the
query in it.

Commands in the launcher:

- `define [word]`: shows the definition from the first matching dictionary
  enabled in Dictionary.app, updating as you type.
- `find [name]`: files and folders whose name contains every word, from
  Spotlight, up to 50 with those in your home folder first. ↵ opens one.
- `ai [question]`: asks [tau](https://github.com/xrzks/tau) and shows its answer
  as it comes in, with Markdown and LaTeX rendered, following the end unless you
  scroll up. Clicking a link, or a bare address, opens it. tau runs with
  `--no-cwd --web --math`, so it can only search and read the web, through your
  login shell, so it finds `tau` and `DEEPSEEK_API_KEY` as a terminal does;
  without `tau` there, `ai` is hidden. ↵ in the mode asks a follow-up in the
  same conversation; `ai` alone shows the last one, and `ai question` starts a
  new one. ⌘T cycles how hard tau thinks (low, high, max), shown in the prompt;
  each new conversation starts at low.
- `clipboard history [query]`: search past clips; the selection previews on
  the right. Pasting asks once for Accessibility permission (System Settings →
  Privacy & Security → Accessibility); until it is granted, ↵ only copies.
- `emoji [name]`: emoji and symbols (arrows, math, currency, Greek, Mac key
  symbols like ⌘ and ⌥) whose name has a word starting with each word typed, in
  any order; recently picked ones come first. Typing the symbol itself or its
  code point, like `u+2192`, finds it too. Emoji names come from macOS; pasting
  needs Accessibility permission like clipboard history.
- `search the web for [query]`: opens `search_url` with the query.
- `lx settings`: every setting with its value, see Options.
- `init config`: writes a starter `config.toml` that binds ⇧⌘V to clipboard
  history, ⌘, in the panel to settings, and lists every other option commented
  out, then opens it. It never
  overwrites a file; lx writes none on its own.
- `kill [name]`: running apps, as in the Force Quit window. ↵ quits the
  selection, ⌘↵ force quits it, and the list stays open for the next one.
  `kill :3000` (or `kill 3000`) lists your processes listening on that TCP
  port instead; ↵ sends SIGTERM, ⌘↵ SIGKILL.
- `timer [duration] [label]`: like `timer 10m tea`, ↵ starts it and a
  notification with a sound comes when the time is up, even if lx has quit
  meanwhile. Durations look like `90s`, `10m`, `1h30m`, `1h 30` or `10 min`; a
  bare number is minutes. While timers run, the menu bar counts down to the
  soonest, and its menu cancels one. `timer` alone lists them ticking down; ⌘⌫
  cancels one. The first timer asks for notification permission.
- `quit lx`: quits lx.
- `<keyword> [query]`: each entry of `[quicklinks]` opens its URL with the
  query, percent-encoded, in place of `{query}`.

Each executable in `~/.config/lx/scripts` (beside `config.toml`) is a command
named after the file, without its extension; the folder is rescanned whenever
the launcher opens. ↵ runs it with the text typed after the name as `$1`. Its
output shows in the panel; with no output the panel closes, and on failure it
shows stderr. Scripts run through `/usr/bin/env`, so a shebang works, with
Homebrew's and `~/.local/bin` on `PATH`, and are stopped after 10 seconds.
Comments in the first ten lines (`#`, `//` or `--`) can set:

- `lx.name: <name>`: the name shown instead of the file name.
- `lx.mode: list`: make it a mode. It re-runs as you type with the query as
  `$1`, each line of output is a row, and ↵ copies the selected line.

To add a command, conform to `Command` (or `ModeCommand` for one with its own
prompt, like `define`) in `Sources/lx/Commands` and list it in
`builtInCommands`. A mode can show text, a list, or a list with a preview, under
a prompt or, for a list you browse like settings, a heading that `/` swaps for
the query line, and offer per-row
actions in ⌘K whose ⌘ shortcuts also work from the list, as clipboard history
does. For a result that appears while searching, like the calculator, conform to
`Inline` and list it in `builtInInlines`. Extensions never touch the panel: they
return an `Action` or `Output` and the launcher renders it.

Clipboard history keeps text, rich text, images and copied files in
`~/Library/Application Support/lx`. A copy that is already in history moves to
the top. Search looks at the first 2000 characters of each entry. Entries marked
concealed or transient (password managers) are never recorded, nor text over 1
MB or images over 20 MB; rich text or HTML over 1 MB is kept as plain text.

## Options

`lx settings` in the launcher lists every option below with its value and what
it does; `/` filters it, ⎋ stops filtering. ↵ toggles a switch or opens an
editor that checks the new value as you type, and ↵ again saves it; ⎋ goes back.
For a hotkey, press the keys (lx's own hotkeys pause meanwhile) or type them.
Quicklinks, hotkeys, panel hotkeys and aliases each have their own page, where
they are added in two steps, and the app or command of a hotkey or alias is
picked from matches. ⌘⌫ resets an option or removes an entry, ⌘O opens the file.
Saving rewrites only that line, keeping comments, and never writes a file lx
can't read.

Settings live in `~/.config/lx/config.toml` (or `$XDG_CONFIG_HOME/lx`) and
reload within two seconds of saving. Problems show as the first launcher row.

| Key                | Default         | Description                                 |
| ------------------ | --------------- | ------------------------------------------- |
| `launcher_hotkey`  | `"cmd+space"`   | hotkey for the launcher                     |
| `history_size`     | `200`           | unpinned clipboard entries to keep          |
| `launch_at_login`  | `true`          | start lx when you log in                    |
| `icons`            | `true`          | show app icons in the launcher              |
| `search_url`       | DuckDuckGo      | URL for "search the web", `""` turns it off |
| `[quicklinks]`     | none            | `keyword = "url"` entries, see Examples     |
| `[hotkeys]`        | none            | `"hotkey" = "app or command"` entries       |
| `[panel_hotkeys]`  | none            | the same, but only while the panel is open  |
| `[aliases]`        | none            | `keyword = "app or command"` entries        |

URLs put the query where `{query}` is; `search_url` defaults to
`"https://duckduckgo.com/?q={query}"`.

Hotkeys combine `cmd`, `shift`, `opt` and `ctrl` with a letter, digit, `space`,
`return`, `tab`, `f1`–`f12` or punctuation.

Each `[hotkeys]` entry runs what you would type in the launcher, from anywhere:
an app or command by its exact name, or a command followed by its argument. An
app opens without the panel; a mode like `define` opens the panel in it, and the
hotkey closes it again; a script runs in the background and the
panel only opens to show its output or error.

`[panel_hotkeys]` entries work the same, but only while the lx panel has focus,
so `"cmd+," = "lx settings"` leaves ⌘, to other apps. A mode opened this way
goes back to where you were on ⎋. They come before the panel's own shortcuts,
and a key can't be in both tables.

Each `[aliases]` entry is a word that stands for what you would type in the
launcher: typing it puts that app or command first, so `gt` opens Ghostty. Text
after it goes along, so with `d = "define"`, `d word` defines "word". Hotkeys
can name an alias too. An alias can't share a quicklink's keyword.

## Examples

```toml
launcher_hotkey = "opt+space"
history_size = 500
icons = false
search_url = "https://www.google.com/search?q={query}"

[quicklinks]
gh = "https://github.com/search?q={query}"
wiki = "https://en.wikipedia.org/wiki/Special:Search?search={query}"

[hotkeys]
"opt+v" = "clipboard history"
"ctrl+opt+e" = "emoji"
"opt+t" = "Ghostty"
"ctrl+opt+d" = "define"
"ctrl+opt+f" = "find"
"ctrl+opt+g" = "gh swift"

[panel_hotkeys]
"cmd+," = "lx settings"

[aliases]
gt = "Ghostty"
d = "define"
```
