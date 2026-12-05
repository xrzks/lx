# lx

`lx` is a minimal, local-only launcher for macOS: open apps, look up words in
the system dictionary, and search clipboard history. It runs in the background
with no Dock or menu bar icon and shows a text-only panel set in Iosevka Term.

## Install

```sh
just install
```

This builds a release binary, wraps it in `~/Applications/lx.app` (ad-hoc
signed) and starts it. Requires Xcode 16 or newer and macOS 14 or newer. To use
⌘Space, turn off Spotlight's shortcut in System Settings → Keyboard → Keyboard
Shortcuts → Spotlight.

## Usage

| Key | Panel     | Action                                                      |
| --- | --------- | ----------------------------------------------------------- |
| ⌘␣  | launcher  | search apps and commands                                    |
| ↵   | launcher  | open the app or run the command                             |
| ⇥   | launcher  | on a mode command (`define`, `clipboard history`), enter it |
| ⎋   | launcher  | leave the mode, then close                                  |
| ⇧⌘V | clipboard | open clipboard history; the selection previews on the right |
| ⎋   | clipboard | close                                                       |
| ↵   | clipboard | copy the entry back to the clipboard and close              |
| ⌘P  | clipboard | pin or unpin (pinned entries never age out)                 |
| ⌘⌫  | clipboard | delete the entry                                            |
| ⌘K  | both      | actions for the selection; type to filter, ⎋ goes back      |
| ↑ ↓ | both      | move the selection (scroll the definition when defining)    |
| ↑   | launcher  | on an empty query, recall past queries; ↓ goes back         |
| ↑   | launcher  | on `=`, recall past calculations only                       |

Typing arithmetic in the launcher shows the result as the first row; ↵ copies
it. It handles `+ - * / % ^`, parentheses, `pi`, `e` and `sqrt abs round floor
ceil ln log sin cos tan`. A leading `=` forces it, e.g. `=pi`.

Typing a conversion like `5 km to mi`, `100f in c` or `1/2 cup as ml` shows the
converted amount; ↵ copies the number. The amount can be any arithmetic. It
knows length, area, volume, mass, temperature, time, speed, data (`MB`, `Mb`,
`MiB`), energy, pressure and angle units, by symbol or name.

Commands in the launcher:

- `define [word]`: shows the definition from the first matching dictionary
  enabled in Dictionary.app, updating as you type.
- `clipboard history [query]`: the same as ⇧⌘V, but ⎋ goes back to search.
- `quit lx`: quits lx.

To add a command, conform to `Command` (or `ModeCommand` for one with its own
prompt, like `define`) in `Sources/lx/Commands` and list it in
`builtInCommands`. A mode can show text, a list, or a list with a preview, and
offer per-row actions in ⌘K whose ⌘ shortcuts also work from the list, as
clipboard history does. For a result that appears while searching, like the
calculator, conform to `Inline` and list it in `builtInInlines`. Extensions
never touch the panel: they return an `Action` or `Output` and the launcher
renders it.

Clipboard history keeps text, rich text, images and copied files in
`~/Library/Application Support/lx`. A copy that is already in history moves to
the top. Search looks at the first 2000 characters of each entry. Entries marked
concealed or transient (password managers) are never recorded.

## Options

Settings live in `~/.config/lx/config.toml` (or `$XDG_CONFIG_HOME/lx`) and
reload within two seconds of saving. Problems show as the first launcher row.

| Key                | Default         | Description                                  |
| ------------------ | --------------- | -------------------------------------------- |
| `launcher_hotkey`  | `"cmd+space"`   | hotkey for the launcher                      |
| `clipboard_hotkey` | `"shift+cmd+v"` | hotkey for clipboard history                 |
| `history_size`     | `200`           | unpinned clipboard entries to keep           |
| `launch_at_login`  | `true`          | start lx when you log in                     |
| `icons`            | `true`          | show app icons in the launcher               |

Hotkeys combine `cmd`, `shift`, `opt` and `ctrl` with a letter, digit, `space`,
`return`, `tab`, `f1`–`f12` or punctuation.

## Examples

```toml
launcher_hotkey = "opt+space"
clipboard_hotkey = "opt+v"
history_size = 500
icons = false
```
