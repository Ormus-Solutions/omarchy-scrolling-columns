# Scrolling columns

Omarchy plugin for the Hyprland scrolling layout.

One tiled window fills the screen. Two split it in half. Three make equal columns. Another window stacks inside the focused column instead of shrinking the row. Closing a column walks back: thirds become halves, halves become one full column. A row that already has four or more columns is left alone. Dragging a window in from another monitor uses that same ladder, and the monitor it left walks back the same way.

Super+F on a split column fills that column first. A second press covers the monitor and leaves the other columns in place. A third press restores the split and the row. Going to another window while a column is filled also restores the split, in its old order, and leaves you on the window you went to. If the window was covering the monitor, the window you went to takes the full screen over, as Hyprland does with `misc:on_focus_under_fullscreen = 1`, and the split is back underneath it. A column that is not split covers the monitor, and the next press puts the other columns back.

Group tab keys no longer toast when the focused window is not in a group, or when Super+Alt+5 is past the last tab.

Requires Omarchy with Hyprland 0.56 or newer.

## Install

```bash
omarchy plugin add https://github.com/Ormus-Solutions/omarchy-scrolling-columns --enable
```

The shell plugin does not edit Hyprland config. Add this line to `~/.config/hypr/hyprland.lua`, above any trailing `hyprmoncfg` loader:

```lua
dofile((os.getenv("XDG_CONFIG_HOME") or os.getenv("HOME") .. "/.config") .. "/omarchy/plugins/ormus.scrolling-columns/hypr.lua")
```

Then reload:

```bash
hyprctl reload config-only
hyprctl configerrors
```

`scrolling:fullscreen_on_one_column` can stay on. The ladder sets column widths itself.

## Remove

Delete that `dofile` line, reload Hyprland, then:

```bash
omarchy plugin remove ormus.scrolling-columns
```

## Keys

| Key | Action |
| --- | --- |
| Super+Enter | Turn this workspace onto scrolling, then open a terminal |
| Super+F | Fill a split column, then cover the monitor without moving the other columns. The next press restores the row |
| Super+G | Ungroup the tabs, or regroup the same windows |
| Super+Alt+G | Pull the tab out, or join it to the neighbor |
| Super+Alt+Tab / Super+Ctrl+Left / Super+Ctrl+Right | Next or previous tab, and only when a group has two or more |

Super+Alt+1 through 4 are not rebound.

## Tests

`test/run.sh` runs the Super+F tests. Start it from a terminal inside Hyprland:

```bash
test/run.sh
```

It starts a second, hidden Hyprland with two virtual screens, opens test windows there, and presses Super+F through the plugin's own handler. Nothing shows on your monitors and your focus stays where it is. Each test compares the row before and after.

The tests are in `test/sequences.txt`, one per line. A full run takes about five minutes. It needs `foot` and `jq`. The options are listed at the top of `test/run.sh`.
