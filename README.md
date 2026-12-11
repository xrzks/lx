# lx

`lx` is a keyboard launcher for macOS. Open apps, files and quicklinks, run
your scripts, dig through clipboard history, look up or translate words, grab
emoji, copy text off the screen, or ask an AI that can search the web.

It stays out of sight: no Dock icon, no menu bar icon unless a timer runs or
it keeps the Mac awake, just a text-only panel in Iosevka Term.

## Install

```sh
just install
```

This builds a release binary, wraps it in `~/Applications/lx.app` (ad-hoc
signed) and starts it. Requires Xcode 26 or newer and macOS 26 or newer. To use
⌘Space, turn off Spotlight's shortcut in System Settings → Keyboard → Keyboard
Shortcuts → Spotlight.

## Usage

| Key  | Action                                                   |
| ---- | -------------------------------------------------------- |
| ⌘␣   | open the launcher                                        |
| ↵    | open the app or run the command                          |
| ⇥    | on a mode command (`define`, `find`), enter it           |
| ⎋    | go back a step (an editor, a mode), then close           |
| ⌘K   | actions for the selection; type to filter, ⎋ goes back   |
| ⌘1–9 | select the nth row; holding ⌘ shows the numbers          |
| ↑ ↓  | move the selection; ↑ on an empty query recalls history  |

Commands: `define`, `find`, `ai`, `translate`, `clipboard history`, `emoji`,
`kill`, `timer`, `keep awake`, `ocr`, `lx settings`, `init config`, `quit lx`,
your quicklinks and scripts. It also calculates and converts units and
currencies. See [docs/behaviour.md](docs/behaviour.md) for details.

## Options

Settings live in `~/.config/lx/config.toml` (or `$XDG_CONFIG_HOME/lx`). Edit
them in the launcher with `lx settings`, which writes the file for you, or by
hand. Problems show as the first launcher row.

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
"ctrl+opt+g" = "gh swift"

[panel_hotkeys]
"cmd+," = "lx settings"

[aliases]
gt = "Ghostty"
d = "define"
```
