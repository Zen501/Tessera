# Tessera-shell


# Tessera

A full-screen desktop for the Mac that you open like an app. A rounded frame runs around the screen, with the bar and dock as part of it and drawers that grow out of it. Inside are its own wallpaper and widgets. Windows tile themselves like in Hyprland, and one text file controls everything. Quit it and your Mac is exactly as it was.

The look is inspired by [Caelestia](https://github.com/caelestia-dots/shell) for Hyprland. Tessera is written from scratch and shares no code with it.

The taskbar and Start menu are [NewDock](Sources/NewDockKit), built in. A terminal with kitty's settings comes with it.

Needs macOS 14 or later and Apple's command line tools. System Integrity Protection stays on.

## Install

Double-click `Install Tessera.command`. It builds Tessera and Tessera Terminal, puts both in `~/Applications` and opens Tessera.

| Permission | What it's for |
| --- | --- |
| Accessibility | Moving windows and global shortcuts. Required. |
| Automation, System Events | Hiding the Mac's menu bar, and log out, restart, shut down |
| Automation, browsers and players | NewDock's Now Playing |
| Bluetooth | NewDock's Bluetooth status |
| Desktop folder | Only if you turn on files from the Desktop folder |

Without an Apple developer certificate, macOS asks for Accessibility again after each rebuild.

If you use AeroSpace, yabai, Amethyst or Rectangle, quit it first. Two window managers will fight.

## The desktop

- **Wallpaper**: four moving designs that follow the theme, any picture, looping videos, a slideshow folder, or the same picture as the Mac. Moving ones stop when hidden and in Low Power Mode.
- **Right-click the desktop** for wallpaper, theme, widgets and settings.
- **Frame**: the bar can be on the left, right or top. Thickness, corners and width are in Settings > Desktop.
- **Dashboard**: touch the middle of the top edge, click the clock, or press `⌥D`. It has your music, calendar and system at a glance.
- **Colors**: the "From the wallpaper" theme reads them from your picture or video.
- **Window border**: follows the focused window on every screen refresh and glides to the next one. Pick a gradient, one color, rainbow or your own two colors.
- **Icons**: apps, files and folders on the desktop in the style of Windows, the Mac or Linux. Drag them in from Finder or a launcher, or right-click the desktop. They're links, so nothing is moved. Drag over several to select them, and drop files on an app to open them with it.
- **Whole look**: right-click the desktop to set icons, dock and bar together, like Windows, a Mac or Linux.
- **Protected bars**: loose windows can't be dragged over the bar or dock.
- **Widgets**: clock, system, calendar and a note. Drag them anywhere.
- **Docks**: turn each one on or off in Settings > Dock.
  - NewDock, with everything it had as an app. On first run it copies your pins, scripts, style and settings.
  - Tessera's dock: touch the bottom edge or press `⌥A`. Press `⌥Space` and the launcher grows out of it. It can also stay visible.
  - The Mac's own Dock.
- `⌥⇧D` shows or hides the whole desktop.

## Full screen, games and video

When something fills a display, the frame, bar, docks and widgets leave it, and they come back afterwards. That goes for `⌥F`, the green button, full-screen video and games that switch by themselves. The screen edges and the `⌘` tap stay quiet too.

Inside a game only the workspace, overview, settings, lock and full-screen shortcuts stay on, so `⌥C` can't close it by accident. `⌥⇧F` still fills just the space between the bars.

## Terminal

`⌥Q` opens Tessera Terminal. It's an app of its own, so Tessera tiles its windows like any other.

- Uses [fish](https://fishshell.com) when it's installed, otherwise your login shell. Shell > Set Up fish helps you install it.
- Tabs and split panes, a gliding cursor with a trail, smooth scrolling, search, clickable links, joined Arabic letters, and colors that follow Tessera's theme.
- New windows start with a short summary of your Mac. `greeting none` turns it off, and `greeting fastfetch` runs your own command instead.
- `~/.config/tessera/terminal.conf` is in kitty's language: fonts, colors, `map`, `include` and `env` work as they do there. If you already have a `kitty.conf`, it's included on first start. Options the terminal doesn't have are skipped.

| Keys | What they do |
| --- | --- |
| `⌘T`, `⌘N`, `⌘W` | New tab, new window, close |
| `⌘D`, `⌘⇧D` | Split right, split down |
| `⌥⌘` + arrows, `⌃⌘` + arrows | Go to another pane, resize this one |
| `⌘Return` | One pane fills the window, and back |
| `⌘1` to `⌘9` | Go to a tab |
| `⌘F`, `⌘K` | Find, clear |
| `⌘+`, `⌘-`, `⌘0` | Text size |
| `⌘` + click | Open a link |

It doesn't show images, and leaves out kitty's remote control, key sequences and keyboard protocol. Programs can write to the clipboard but never read it.

## Splitting windows

- **Drag the gap** between two windows to resize both. At a corner where gaps meet, it moves both ways.
- **Drag a window** by its title bar, or anywhere with `⌥`. A preview shows where it will land: the side of another window splits it, the middle swaps the two, and the edge of the screen takes that whole side.

## Shortcuts

`⌥` is the main key. Change it with `$mainMod` in the config file. Shortcuts follow key positions, so they also work with an Arabic layout.

| Keys | What they do |
| --- | --- |
| Tap `⌘` | Start menu (change the key in Settings > Dock) |
| `⌥Space` or `⌥R` | Launcher. It also does sums and runs Tessera commands |
| `⌥A` | Tessera's dock |
| `⌥W` | Show the desktop, and back |
| `⌥D`, `⌥Esc` | Dashboard, power menu |
| `⌥Q`, `⌥E`, `⌥B` | Terminal, files, browser |
| `⌥C` | Close window |
| `⌥H J K L` | Focus left, down, up, right |
| `⌥⇧H J K L` | Move window |
| `⌃⌥H J K L` | Resize window |
| `⌥V` | Float or tile |
| `⌥F`, `⌥⇧F` | Full screen, fill the space between the bars |
| `⌥T`, `⌥G`, `⌥=` | Turn split, switch dwindle/master, even out sizes |
| `⌥1` to `⌥0` | Go to workspace 1 to 10 |
| `⌥⇧1` to `⌥⇧0` | Move window to a workspace |
| `⌥S`, `⌥⇧S` | Show the special workspace, move a window there |
| `⌥Tab` | Overview of all workspaces |
| `⌥N`, `⌥,` | Quick settings, settings |
| `⌥⇧D`, `⌥⇧W` | Show or hide the desktop, next wallpaper |
| `⌥` + drag | Move a window, or resize it with the right button |
| `⌥` + scroll | Next or previous workspace |
| `⌥M` | Quit and put every window back |

## Config

`~/.config/tessera/tessera.conf` uses Hyprland's syntax and reloads when you save. The settings window edits the same file and keeps your comments.

```ini
$mainMod = ALT
bind = $mainMod, Q, exec, open -na Ghostty   # another terminal
windowrule = workspace 3, class:Spotify
windowrule = float, title:^Preferences$
exec-once = open -a Music
```

`class:` matches an app's bundle ID or name.

## Command line

```sh
tessera dispatch workspace 3
tessera dispatch togglefloating
tessera clients
tessera notify "Build finished" "No errors"
```

The installer links `tessera` into `~/.local/bin`.

## Limits

macOS doesn't let an app replace its window server, so some things differ from Hyprland:

- Other apps' windows can't be put inside Tessera's own window. They open on top of its desktop, which looks the same.
- Icons, NewDock and an always-shown dock are on the main display only.
- No blur or transparency behind other apps' windows, and no custom open and close effects.
- Workspaces are Tessera's own. A hidden window keeps one pixel in a screen corner, because macOS won't let it leave the screen completely. Use one macOS desktop (Space): Tessera pauses on the others.
- Apps with a minimum size can overlap their tile.
- A floating window can end up behind a tile you click, because macOS raises whatever has focus.
- Tessera shows its own notifications. macOS keeps other apps' notifications in Notification Center.
- Shortcuts stop while a password field has secure input on.

If Tessera ever crashes, open it again and the hidden windows come back.

## Code

- `Sources/TesseraCore`: tiling, workspaces, icon grid and config. No Mac frameworks, covered by `swift test`.
- `Sources/TerminalCore`, `Sources/TerminalPTY`: the terminal's screen, parser and settings, and the bit of C that starts the shell. Covered by tests too.
- `Sources/TesseraTerminal`: the terminal app. Programs it starts don't get Tessera's Accessibility permission, which is why it's separate.
- `Sources/NewDockKit`: NewDock. `NewDock.swift` replaces the standalone app's delegate; the other files are nearly unchanged.
- `Sources/Tessera`: the app. `WindowManager.swift` connects the core to real windows.

Three undocumented macOS functions are used, for window numbers and for the current Space. They're in `Accessibility.swift`. The terminal uses one more for its background blur. All are looked up at run time.

MIT licensed.
