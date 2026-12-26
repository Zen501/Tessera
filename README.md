<p align="center"><img src="docs/icon.png" width="160" alt="A window made of tiles"></p>

# Tessera Shell

A full-screen desktop for the Mac that you open like an app. A rounded frame runs around the screen, with the bar and dock as part of it and drawers that grow out of it. Inside are its own wallpaper and widgets. Windows tile themselves like in Hyprland, and one text file controls everything. Quit it and your Mac is exactly as it was.

<p align="center"><img src="docs/showcase.webp" width="960" alt="Tessera in use: windows tiling themselves, the dashboard, color themes, the launcher, changing the wallpaper and the lock screen"></p>

| | |
| --- | --- |
| ![Ten terminal windows tiled on the desktop](docs/tiling.webp) | ![The dashboard, open at the top edge](docs/dashboard.webp) |
| ![The launcher, growing out of the dock](docs/launcher.webp) | ![The lock screen with clock, weather and system use](docs/lock.webp) |

The look is inspired by [Caelestia](https://github.com/caelestia-dots/shell) for Hyprland. Tessera is written from scratch and shares no code with it.

[NewDock](Sources/NewDockKit), a taskbar with a Start menu, is built in for those who want it. A terminal with kitty's settings comes with it.

Needs macOS 14 or later and Apple's command line tools. System Integrity Protection stays on.

## Install

**Build it yourself.** This is the smoothest way, because macOS trusts what your own Mac built.

```sh
git clone https://github.com/Zen501/Tessera.git
cd Tessera
./"Install Tessera.command"
```

It builds Tessera and Tessera Terminal, puts both in `~/Applications` and opens Tessera.

**Or download it.** Take the zip from [Releases](https://github.com/Zen501/Tessera/releases) and put both apps in your Applications folder. The apps aren't notarized by Apple, so macOS stops them the first time. Open System Settings > Privacy & Security and choose Open Anyway.

**Updates** are in Settings > Updates. Tessera asks GitHub once a day and tells you about a new version. It installs one only when you click. `check = false` under `updates` turns the asking off.

**To remove it**, run `Uninstall Tessera.command`.

| Permission | What it's for |
| --- | --- |
| Accessibility | Moving windows and global shortcuts. Required. |
| Automation, System Events | Hiding the Mac's menu bar, and log out, restart, shut down |
| Automation, browsers and players | NewDock's Now Playing |
| Bluetooth | Connecting devices in Settings, and NewDock's Bluetooth status |
| Location | Only for the names of Wi-Fi networks, which macOS hides from apps without it |
| Screen recording | Only for the pictures of windows: next to the bar and on the infinite desktop. Tessera asks when you press the button for it. Nothing is kept or sent. |
| System audio recording | Only for the sound bars. The sound is measured in memory and never kept. Needs macOS 14.4. |
| Desktop folder | Only if you turn on files from the Desktop folder |

Without an Apple developer certificate, macOS asks for Accessibility again after each new version. If the switch is on but Tessera still waits, click its button again: that clears the old entry.

If you use AeroSpace, yabai, Amethyst or Rectangle, quit it first. Two window managers will fight.

The first start says hello and walks you through five short stages: language, look, the Mac's menu bar, privacy, and a check that every part of Tessera is running. It opens inside Tessera: the bar, frame and dock around it show each choice as you make it. You can see it again from Settings > Services.

## The desktop

- **Wallpaper**: four moving designs that follow the theme, and the pictures and looping videos in your wallpaper folder. Moving ones stop when hidden, in Low Power Mode and when the battery is low.
- **Right-click** the desktop, an icon, a widget or a dock for Tessera's own menu. The arrow keys and letters work in it. `menu = mac` under `desktop` brings back the Mac's. Other apps keep their own menus.
- **Frame**: the bar can be on the left, right or top. Thickness, corners and width are in Settings > Panels.
- **Dashboard**: touch the middle of the top edge, click the clock, or press `⌥D`. It has five pages: overview, media, performance, notes and a week of weather. For the weather, type your city or take the one it suggests. In Media, the speech bubble shows the words of the song.
- **Effects**: light runs around a new window, a closed one falls apart into tiles, and a ring spreads where you click the desktop. The focused window glows. Each has a switch in Settings > Wallpaper & style.
- **Something alive on the desktop**: sound bars, water, falling letters like cmatrix, or tesserafetch. Right-click the desktop > On the desktop. Bars and water move to whatever your Mac is playing.
- **Bar**: every workspace shows the apps in it. Click one to go to its window, or point at it for a small picture. `icons = color` or `numbers` under `bar` changes what stands for them.
- **Sound and brightness**: touch the middle of the free side, or press the keys. Displays macOS can't dim only get the sound.
- **Power menu**: `⌥Esc`. Click the little drop in the middle to put your own picture or GIF there.
- **Your own colors**: pick a background and two accents in Settings > Wallpaper & style.
- **Colors**: the "From the wallpaper" theme reads them from your picture or video.
- **Window border**: follows the focused window on every screen refresh and glides to the next one. Pick a gradient, one color, rainbow or your own two colors.
- **Icons**: apps, files and folders on the desktop in the style of Windows, the Mac or Linux. Drag them in from Finder or a launcher, or right-click the desktop. They're links, so nothing is moved. Drag over several to select them, and drop files on an app to open them with it.
- **Two main styles**: Tessera, with a frame around the screen, and Lagoon, with a clear bar on top, a side menu, and the dashboard from below. Right-click the desktop > Whole look. Going back restores what you had. It can also look like Windows or a Mac.
- **Side menu**: tesserafetch or a command of yours, the music or video that plays, and its lyrics when there are some. Left or right, as see-through as you like.
- **Small launcher**: the `^` in the clear bar. Left, middle or right.
- **Dock looks**: classic, glass, pill, water, tiles, line, or only icons. See-through and frosted as you like, connected to the edge or floating.
- **Password shapes**: on the lock screen each letter becomes a heart, a star, a flower and so on. You choose which, or hide them.
- **Protected bars**: loose windows can't be dragged over the bar or dock.
- **Notes**: press `⌥⇧N`, type a to-do and press Return. Click it when it's done. `! pay rent on friday` makes it important and gives it a day, and the box with the day gets redder as it comes closer. Notes sit next to the to-dos: `- ` makes a point, `[] ` a box to tick. In the launcher, `+ call Ahmed` writes a to-do down, and any words find the notes they're in. Everything stays in one file on your Mac, `~/Library/Application Support/Tessera/notes.json`.
- **Your own icon in the bar**: right-click it and pick any picture, or use Settings > Panels.
- **Widgets**: clock, system, calendar and your notes. Drag them anywhere.
- **Docks**: turn each one on or off in Settings > Panels.
  - Tessera's dock is always there. `show = hover` under `dock` hides it until you touch the bottom edge. `⌥A` or `⌥Space` opens the launcher in it. Open apps are on the left and the others on the right. Drop an app on it to keep it there, or drag one from the launcher to the desktop.
  - NewDock, with everything it had as an app. It's off at first. When you turn it on, it copies your pins, scripts, style and settings.
  - The Mac's own Dock stays hidden while Tessera runs and comes back when you quit. `hide_dock = false` under `desktop` leaves it alone.
- **Right-click an app** in a dock, a launcher or on the desktop to close its windows, quit it or force it to quit.
- **Clicking an app** whose window is on another workspace brings the window to you. `bring_windows = false` under `dock` goes to its workspace instead.
- `⌥Z` switches between Tessera and the Mac's own desktop. There's also a button back at the bottom of the Mac's. `⌥⇧D` does the same.

## Infinite desktop

`⌥I` swaps the tiles for a desktop without edges. Only your open apps lie on it, and the wallpaper fills the screen: no dock, no bars. Click an app to leave the infinite desktop and go into it. Drag an app to put it somewhere else. Drag an empty place to move the desktop, or use the right button to move it from anywhere, also over an app.

Turn the mouse wheel, pinch, or hold ⌘ and scroll to make apps bigger or smaller, right where the pointer is. Double-click an empty place to see everything, and again for the real size. What you move and zoom are pictures of your windows, renewed every moment, while the real ones stay where they are underneath. That's what keeps it smooth. They need Screen Recording; without it you see the apps' icons.

Pull an edge or a corner to give an app another size. Tessera Terminal and Tessera Browser aren't pictures but the real windows, because they belong to Tessera: click one to come closer, and use it. If they were open before an update, quit them once for this.

With `click = stay` under `infinite` you use the real windows right there instead, without zoom. `wheel = move` lets the mouse wheel move around. `extras = true` brings icons and widgets along, `bar = always` a small bar for your apps, and `fill = false` keeps the frame and bars.

- Scroll, hold `⌥` and scroll anywhere, or hold `⌥` and drag the desktop.
- It runs on a little after you let go, and moves along when you carry a window to the edge of the screen.
- `⌥Tab` zooms out to show everything at once. Click a window to go to it, or drag it somewhere else. It shows real pictures of the windows if Tessera is allowed to record the screen, and icons if not. Tessera doesn't ask for that.
- A small map shows where everything is. Click in it to go there. `⌥O` goes back to the start.
- A new window gets a free place next to the one you're in, and the view goes to it. `⌥H J K L` and `⌘Tab` also travel to windows out of sight.
- `⌥I` again puts everything back into tiles.

macOS doesn't let a title bar leave through the top of the screen. A window going that way waits at the top until most of it has passed.

## Wallpapers

Tessera reads wallpapers from one folder, `~/Pictures/Tessera Wallpapers`, and from nowhere else. Put files in it yourself, or pick them in Settings and Tessera copies them there. You can choose another folder.

`⌥→` and `⌥←` go to the next and previous wallpaper. That replaces jumping by word in text while Tessera runs. Delete the two `bind` lines in the config file to get it back.

`⌥P` opens a strip of every wallpaper: the moving ones and everything in the folder. The arrow keys change the wallpaper as you go, `R` picks one at random and `Return` closes it.

The new one grows out of the pointer. Other ways to change are outer, wipe, wave, slide, fade, random and none, with the same names as in [swww](https://github.com/LGFae/swww). From a script:

```sh
tessera wallpaper mountain.jpg
tessera wallpaper next          # also: previous, random, aurora, waves, stars, tiles
```

## Lock screen and power

When nobody touches the keyboard, mouse or trackpad, Tessera dims the screen after 3 minutes, locks after 5 and turns the screen off after 10. On battery it does so twice as fast and turns the brightness down. Videos, calls and games hold it off. Change or turn off each of these in Settings > Lock screen & power. `⌥X` locks at once.

The lock screen is a card in the middle of your blurred wallpaper. Processor, memory, disk and battery are glasses of water: the fuller, the higher, and the busier, the faster the waves.

Click the dinosaur for the game browsers show without internet, with a dinosaur of its own: Space or ↑ jumps, ↓ ducks, esc ends it. Any other key ends it too and goes to the password field.

Unlock with Touch ID or your Mac's password. macOS checks the password; Tessera doesn't keep it. Right after it locked by itself, moving the mouse is enough.

**Tessera's lock screen isn't as strong as Apple's.** It's a window over everything, with the keys for switching and quitting apps turned off. If Tessera stops while it's up, Apple's lock screen takes over. For a Mac with secrets on it, set `style = mac` under `lock`, and Tessera only runs the timer.

Weather is off until you enter a city, which is then sent to [Open-Meteo](https://open-meteo.com).

## Lyrics

Off until you press the speech bubble in the dashboard's Media page. Then the title and artist of the song go to [LRCLIB](https://lrclib.net), which needs no account. It works with Spotify, SoundCloud, Apple Music, YouTube Music and other music players. Anything else says "Not supported".

The words follow Spotify and Music by themselves. For a song in a browser tab, turn on "Allow JavaScript from Apple Events" in the browser's Developer menu.

**Your own words:** right-click the lyrics window, or go to Settings > Services, and choose *Add or change*. Paste the words, play the song, and press the space bar when each line starts. `⌫` takes the last one back. Files with times (`.lrc`) work too. They're kept in `~/Library/Application Support/Tessera/lyrics` and aren't sent anywhere.

## Full screen, games and video

When something fills a display, the frame, bar, docks and widgets leave it, and they come back afterwards. That goes for `⌥F`, the green button, full-screen video and games that switch by themselves. The screen edges and the `⌘` tap stay quiet too.

Inside a game only the workspace, overview, settings, lock and full-screen shortcuts stay on, so `⌥C` can't close it by accident. `⌥⇧F` still fills just the space between the bars.

## Terminal

`⌥Q` opens Tessera Terminal. It's an app of its own, so Tessera tiles its windows like any other.

- Uses [fish](https://fishshell.com) when it's installed, otherwise your login shell. Shell > Set Up fish helps you install it.
- Tabs and split panes, a gliding cursor with a trail, smooth scrolling, search, clickable links, joined Arabic letters, and colors that follow Tessera's theme.
- New windows start with a short summary of your Mac, with your own PNG, JPG or GIF next to it if you like: `tesserafetch --keep picture.gif`, or pick one in Settings > Services. `tesserafetch` shows it again, and `tesserafetch other.png` uses another picture once. `greeting none` turns it off, and `greeting fastfetch` runs your own command instead.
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

Programs can show pictures the way they do in iTerm2 and kitty. A program can send a picture but not name a file for the terminal to open. The terminal leaves out kitty's remote control, key sequences and keyboard protocol. Programs can write to the clipboard but never read it.

## Splitting windows

- **Drag the gap** between two windows to resize both. At a corner where gaps meet, it moves both ways.
- **Drag a window** by its title bar, or anywhere with `⌥`. A preview shows where it will land: the side of another window splits it, the middle swaps the two, and the edge of the screen takes that whole side.

## Shortcuts

`⌥` is the main key. Change it with `$mainMod` in the config file. Shortcuts follow key positions, so they also work with an Arabic layout.

| Keys | What they do |
| --- | --- |
| Tap `⌘` | Start menu, with NewDock on (change the key in Settings > NewDock) |
| `⌥Space` or `⌥R` | Launcher. It also does sums, runs Tessera commands and takes to-dos |
| `⌥⇧N` | Notes and to-dos, ready to type |
| `⌃⇧Esc` | Task Manager, once Settings > Developer is on |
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
| `⌥Tab` | Overview of all workspaces, or the whole infinite desktop |
| `⌥→`, `⌥←` | Next and previous wallpaper |
| `⌥P`, `⌥X` | Wallpapers, lock |
| `⌥I`, `⌥O` | Infinite desktop, back to its start |
| `⌥N`, `⌥,` | Quick settings, settings |
| `⌥Z` | Between Tessera and the Mac's desktop |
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

## Browser

Tessera Browser is a small browser for videos and music, on WebKit, the engine that Safari uses and that macOS updates keep safe. Open it from the launcher or from `~/Applications`.

- **See-through**: the half circle in the bar sets how much of what's behind it shows, with or without frosted glass, for the bar alone or for the pages too.
- **Asks first**: before a download, before a site uses the camera or microphone, and before a link opens another app. Programs get an extra warning. Nothing is opened by itself, and macOS checks downloaded files as usual.
- **Keeps little**: favorites, open tabs and what sites store themselves. No passwords and no history. A private window (`⇧⌘N`) keeps nothing.
- **Blocks** a list of well-known ad and tracking companies. Ads inside YouTube's videos stay.
- **Separate**: it's an app of its own without any of Tessera's permissions.

**Please don't use it for email, banks or anything important.** No browser is free of mistakes, and this one is young. For those, a browser with a whole team behind it is the better choice. Tessera Browser says so at the start, and warns before it opens such a site.

## Dev Tools

Settings > Developer turns on tools that are new and still change. They're off by default.

- **Task Manager** (`⌃⇧Esc`), laid out like the one in Windows. Right-click a program to end it, suspend it, give it less priority or find its file. End task asks an app to quit first, so it can still save.
- **cpufetch**: the chip in your Mac, its cores, clocks, caches and features. Also `tesserafetch --cpu` in the terminal. The picture of the chip is Tessera's own drawing. Drop your own on it to use that instead: it's kept in `~/.config/tessera` under the chip's name, such as `chip-m3-pro.png`.
- **Flex**: shows other hardware than you have in these two tools, for fun. A small Flex sign stays visible while it's on, and Reset brings back the real names and amounts.
- **Lyrics window**: the words of the song, big and in time with the music, in eight styles. Drag it anywhere, pull the corner to change its size, right-click it for the rest. Words ahead of the song? The hand holds them for 3 seconds. Words behind? The arrow shows the next line now. That's kept per song. Most songs only say when a line starts, so the time of each word in it is worked out. The words come from [LRCLIB](https://lrclib.net), as in the dashboard, and only once you allow it.

What macOS doesn't tell a normal app stays out: for programs that belong to the system there's only processor time and memory, and they can't be ended from here. Temperatures and fans aren't shown.

**Music** plays mp3 and mp4 files that you add, with names and covers of your own. It keeps copies in `~/Library/Application Support/Tessera/music` and never downloads anything.

## Languages

Tessera speaks English and Arabic, and follows the Mac's language unless you choose one. NewDock's own settings and the terminal are in English. To add a language, copy `Sources/TesseraCore/Arabic.swift`, translate the right side of each line, and add it in `Strings.swift` and to `general:language` in `Config.swift`.

## Command line

```sh
tessera dispatch workspace 3
tessera dispatch togglefloating
tessera clients
tessera notify "Build finished" "No errors"
tessera dispatch todo Call Ahmed
```

The installer links `tessera` into `~/.local/bin`.

## Limits

macOS doesn't let an app replace its window server, so some things differ from Hyprland:

- Other apps' windows can't be put inside Tessera's own window. They open on top of its desktop, which looks the same.
- Icons, NewDock and an always-shown dock are on the main display only.
- No blur or transparency behind other apps' windows. Effects are drawn over them, because the windows themselves can't be bent or faded.
- Workspaces are Tessera's own. A hidden window keeps one pixel in a screen corner, because macOS won't let it leave the screen completely. Use one macOS desktop (Space): Tessera pauses on the others.
- Apps with a minimum size can overlap their tile.
- A floating window can end up behind a tile you click, because macOS raises whatever has focus.
- Tessera shows its own notifications, also on the lock screen. macOS keeps other apps' notifications in Notification Center.
- Pairing a new Bluetooth device and joining a company Wi-Fi with a user name open System Settings.
- macOS can dim the screen on battery too, so the two can add up.
- Shortcuts stop while a password field has secure input on.

If Tessera ever crashes, open it again and the hidden windows come back.

## Code

- `Sources/TesseraCore`: tiling, workspaces, icon grid and config. No Mac frameworks, covered by `swift test`.
- `Sources/TerminalCore`, `Sources/TerminalPTY`: the terminal's screen, parser and settings, and the bit of C that starts the shell. Covered by tests too.
- `Sources/TesseraProbe`: the C that asks macOS what the Mac is doing, for the Dev Tools. Covered by tests.
- `Sources/TesseraLive`: lets the windows of the terminal and the browser come along on the infinite desktop.
- `Sources/TesseraTerminal`: the terminal app. Programs it starts don't get Tessera's Accessibility permission, which is why it's separate.
- `Sources/NewDockKit`: NewDock. `NewDock.swift` replaces the standalone app's delegate; the other files are nearly unchanged.
- `Sources/Tessera`: the app. `WindowManager.swift` connects the core to real windows.

Three undocumented macOS functions are used, for window numbers and for the current Space. They're in `Accessibility.swift`. The terminal uses one more for its background blur, the lock screen two to lock the Mac and to turn off system shortcuts, and brightness and the Bluetooth switch use the ones NewDock already had. The Task Manager uses one to find out which app a helper belongs to. All are looked up at run time.

Want to help? [CONTRIBUTING.md](CONTRIBUTING.md) has what you need. Found a security problem? See [SECURITY.md](SECURITY.md).

MIT licensed.
