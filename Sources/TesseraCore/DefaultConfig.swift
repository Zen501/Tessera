/// Sections added after 0.1, for config files that were written before they existed.
let sectionsSince093 = #"""
# ---- Added by Tessera 0.9.4 ----
dev {
    enabled = false             # tools that aren't finished yet, such as a Windows-like Task Manager
}

bind = CTRL SHIFT, escape, taskmanager  # only does something while dev is on

"""#

let sectionsSince092 = #"""
# ---- Added by Tessera 0.9.3 ----
bind = ALT SHIFT, N, notes          # the dashboard on your notes, ready to type

"""#

let sectionsSince08 = #"""
# ---- Added by Tessera 0.9 ----
updates {
    check = true                # asks GitHub once a day whether there's a new version. Nothing is installed by itself
}

"""#

let sectionsSince07 = #"""
# ---- Added by Tessera 0.8 ----
media {
    lyrics = false              # looks up the words of the song that's playing on lrclib.net
}

bind = ALT, Z, toggledesktop

"""#

let sectionsSince06 = #"""
# ---- Added by Tessera 0.7 ----
infinite {
    fill = true                 # the endless desktop gets the whole screen: no frame, no bars, only the wallpaper
    bar = always                # its own bar with your apps: always, hover (touch the bottom edge), none
    glide = true                # the desktop keeps moving for a moment after you let go
    edge_scroll = true          # carrying a window to an edge with ALT moves the desktop along
}

visualizer {
    show = infinite             # bars that dance to whatever is playing: never, infinite, always
    bars = 64
    height = 130
}

effects {
    windows = true              # windows light up when they open and fall apart when they close
    ripple = true               # a ring where you click the desktop
    glow = 14                   # light around the focused window. 0 turns it off
}

bind = ALT, right, nextwallpaper
bind = ALT, left, previouswallpaper

"""#

let sectionsSince05 = #"""
# ---- Added by Tessera 0.6 ----
# An endless desktop instead of tiles: scroll on the desktop, or hold ALT and scroll anywhere.
# Turn it on with ALT I. ALT O brings you back to where it began.
bind = ALT, I, toggleinfinite
bind = ALT, O, home

"""#

let sectionsSince04 = #"""
# ---- Added by Tessera 0.5 ----
idle {
    dim = true                  # turn the brightness down when nobody touches anything
    dim_minutes = 3
    dim_level = 0.1             # 0 to 1
    lock = true
    lock_minutes = 5
    screen_off = true
    screen_off_minutes = 10
    wait_for_video = true       # videos, calls and games keep the screen awake
}

lock {
    style = tessera             # tessera, or mac for Apple's own lock screen
    grace = 4                   # seconds in which moving the mouse still cancels an automatic lock
    background = wallpaper      # wallpaper, solid
    touch_id = true
    media = true                # what's playing
    notifications = true        # Tessera's own messages
}

battery {
    dim = true                  # a darker screen on battery, back to normal on power
    dim_level = 0.75
    faster = true               # idle times are cut in half
    saver_below = 20            # percent. Moving wallpapers rest below this
}

weather {
    city =                      # shows the weather on the lock screen, from open-meteo.com. Empty turns it off
    fahrenheit = false
}

bind = ALT, P, wallpapers
bind = ALT, X, lock

"""#

let sectionsSince03 = #"""
# ---- Added by Tessera 0.4 ----
icons {
    enabled = true              # apps, files and folders on the desktop
    style = windows             # windows, mac, linux
    size = medium               # small, medium, large
    desktop_folder = false      # also show what's in your Mac's Desktop folder
}

dock {
    enabled = true              # Tessera's own dock: touch the bottom edge, or press ALT A
    show = hover                # hover, always
    icon_size = 46
    magnify = true
    pinned = com.apple.finder, com.apple.Safari, dev.tessera.terminal, com.apple.systempreferences
}

launcher {
    style = drawer              # what ALT space opens: drawer (the dock with search), newdock (its Start menu), center
}

bind = ALT, A, dock
bind = ALT, W, showdesktop

"""#

let sectionsSince02 = #"""
# ---- Added by Tessera 0.3 ----
frame {
    thickness = 10              # the border around the screen
    rounding = 25               # its inner corners
    dashboard_hover = true      # touch the middle of the top edge to open the dashboard
}

bind = ALT, D, dashboard
bind = ALT, escape, session

"""#

let sectionsSince01 = #"""
# ---- Added by Tessera 0.2 ----
desktop {
    enabled = true              # cover the Mac desktop with Tessera's own
    hide_menu_bar = true        # it still slides in when you touch the top of the screen
    hide_dock = true            # both come back when you quit
}

wallpaper {
    kind = animated             # animated, picture, video, slideshow, mac
    motion = aurora             # aurora, waves, stars, tiles
    path =                      # a picture, a video, or a folder for slideshow
    fit = fill                  # fill, fit, stretch
    dim = 0                     # 0 to 0.9
    blur = 0                    # pictures only
    minutes = 10                # time between slideshow pictures
}

bind = ALT SHIFT, D, toggledesktop
bind = ALT SHIFT, W, nextwallpaper

"""#

public let defaultConfig = #"""
# Tessera config. The syntax is Hyprland's, and the file reloads every time you save it.
# ALT is the Option key. SUPER is the Command key.

$mainMod = ALT
$files = open ~
$browser = open -a Safari

general {
    language = auto             # auto, en, ar
    gaps_in = 5
    gaps_out = 10
    border_size = 2
    border_style = gradient     # gradient, solid, rainbow
    border_colors =             # your own, e.g. ##7C5CFF, ##33CCFF. Empty follows the theme
    layout = dwindle            # dwindle or master
    resize_on_border = true     # dragging a window's own edge resizes its neighbours
}

decoration {
    theme = auto                # auto takes its colours from the wallpaper. Or: tide, petal, ember, orchid, moss, paper, blossom, custom
    custom_background = ##FFF4F1  # your own colours, for theme = custom
    custom_accent = ##7A4A44
    custom_accent2 = ##C98A7D
    rounding = 12
    glass = false               # Liquid Glass panels (macOS 26 or later)
    border_spin = true
}

animations {
    enabled = true
    duration = 260              # milliseconds
    style = smooth              # smooth, snappy, bouncy
}

input {
    follow_mouse = false        # focus whatever is under the pointer
    tap_command = false         # only used when the taskbar is off; NewDock has its own setting
}

desktop {
    enabled = true              # cover the Mac desktop with Tessera's own
    infinite = false            # an endless desktop instead of tiles: scroll on the desktop to move around it
    keep_bars = false           # ALT Z shows the Mac's desktop: true keeps the bar, frame and docks there
    menu = tessera              # the right-click menu: tessera, mac
    protect_bars = true         # loose windows can't be dragged over the bar or the dock
    fullscreen_hides_bars = true  # full screen is the whole screen, for games and video
    native_fullscreen = true    # the green button works like on any Mac. false fills the space between the bars
    game_mode = true            # in a full-screen game, only workspace and full-screen shortcuts stay on
    hide_menu_bar = true        # it still slides in when you touch the top of the screen
    hide_dock = true            # both come back when you quit
}

wallpaper {
    kind = animated             # animated, picture, video, slideshow, mac
    motion = aurora             # aurora, waves, stars, tiles
    path =                      # a picture or a video in the folder below
    fit = fill                  # fill, fit, stretch
    dim = 0                     # 0 to 0.9
    blur = 0                    # pictures only
    minutes = 10                # time between slideshow pictures
    folder = ~/Pictures/Tessera Wallpapers  # the only place Tessera takes wallpapers from
    transition = grow           # grow, outer, wipe, wave, slide, fade, random, none
    transition_duration = 0.9   # seconds
    transition_angle = 30       # for wipe and wave
}

frame {
    thickness = 10              # the border around the screen
    rounding = 25               # its inner corners
    dashboard_hover = true      # touch the middle of the top edge to open the dashboard
    levels_hover = true         # touch the middle of the free side for sound and brightness
    levels_on_change = true     # they also show up when you press the sound keys
}

icons {
    enabled = true              # apps, files and folders on the desktop
    style = windows             # windows, mac, linux
    size = medium               # small, medium, large
    desktop_folder = false      # also show what's in your Mac's Desktop folder
}

dock {
    enabled = true              # Tessera's own dock. ALT A opens it together with every app
    show = always               # always, hover (touch the bottom edge)
    open_first = true           # open apps on the left, the others on the right. NewDock does the same
    bring_windows = true        # clicking an app brings its window to this workspace. false goes to the window
    icon_size = 46
    magnify = true
    style = classic             # classic, glass, pill, water, tiles, line, clear
    attached = auto             # yes: grows out of the screen's edge, no: floats above it
    see_through = 0             # 0-100 percent
    blur = 60                   # 0-100
    pinned = com.apple.finder, com.apple.Safari, dev.tessera.terminal, com.apple.systempreferences
}

launcher {
    style = drawer              # what ALT space opens: drawer (the dock with search), newdock (its Start menu), center, mini
    place = middle              # mini: left, middle, right
    see_through = 30            # mini: 0-100 percent
    blur = 70                   # mini: 0-100
    icon_size = 40              # mini
    columns = 5                 # mini
    names = true                # mini
}

idle {
    dim = true                  # turn the brightness down when nobody touches anything
    dim_minutes = 3
    dim_level = 0.1             # 0 to 1
    lock = true
    lock_minutes = 5
    screen_off = true
    screen_off_minutes = 10
    wait_for_video = true       # videos, calls and games keep the screen awake
}

lock {
    style = tessera             # tessera, or mac for Apple's own lock screen
    grace = 4                   # seconds in which moving the mouse still cancels an automatic lock
    background = wallpaper      # wallpaper, solid
    typed = symbols             # what shows while you type the password: symbols, dots, hidden
    symbols = dot, heart, star, flower, diamond  # also square, triangle, drop, sun, clover
    touch_id = true
    media = true                # what's playing
    notifications = true        # Tessera's own messages
}

battery {
    dim = true                  # a darker screen on battery, back to normal on power
    dim_level = 0.75
    faster = true               # idle times are cut in half
    saver_below = 20            # percent. Moving wallpapers rest below this
}

weather {
    city =                      # shows the weather on the lock screen, from open-meteo.com. Empty turns it off
    place =                     # set by the search in the dashboard, so a city with a common name is the right one
    fahrenheit = false
}

updates {
    check = true                # asks GitHub once a day whether there's a new version. Nothing is installed by itself
}

media {
    lyrics = false              # looks up the words of the song that's playing on lrclib.net
}

infinite {
    fill = true                 # the endless desktop gets the whole screen: no frame, no bars, only the wallpaper
    click = enter               # clicking an app leaves the infinite desktop and goes into it. stay: use apps right there
    wheel = zoom                # the mouse wheel makes apps bigger or smaller. move: it moves around
    live_terminal = true        # Tessera Terminal and Tessera Browser are real windows there, not pictures
    extras = false              # icons and widgets on it as well
    bar = none                  # its own bar with your apps: always, hover (touch the bottom edge), none
    glide = true                # the desktop keeps moving for a moment after you let go
    edge_scroll = true          # carrying a window to an edge with ALT moves the desktop along
}

visualizer {
    show = infinite             # something alive on the desktop: never, infinite, always
    style = bars                # bars or water move to the music. Or: matrix, fetch
    bars = 64
    height = 130
}

effects {
    windows = true              # windows light up when they open and fall apart when they close
    ripple = true               # a ring where you click the desktop
    glow = 14                   # light around the focused window. 0 turns it off
}

master {
    mfact = 0.55
}

bar {
    enabled = true
    height = 34
    style = frame               # frame, islands, floating, solid, or clear: everything in the middle of the top, without a background
    sound = true                # clear: what the Mac plays, hanging along the top edge
    see_through = 100           # clear: less than 100 gives it a background
    clear_workspaces = false    # clear: with the workspaces in it
    clear_apps = true           # clear: small icons of your apps, and a ^ for all of them
    clear_time = true           # clear: the time and the day, where there's room
    clear_rings = memory, cpu, gpu, disk  # clear: also battery and volume, in any order. none hides them
    clear_tools = picture, color, notes, shortcuts, levels, settings  # clear: also wallpapers, lock, terminal, browser, side, infinite, power
    clear_song = true
    clear_battery = true
    clear_weather = true
    position = left             # left, right, top
    width = 46                  # when it is on a side
    clock_24h = true
    icons = symbols             # what stands for the apps in a workspace: symbols, color, numbers
    previews = true             # a small picture of the window when you point at it
    workspaces = 5              # how many are always shown
}

taskbar {
    enabled = false             # NewDock, a Windows-like taskbar and Start menu. Its look, pins and scripts are in Settings > NewDock
}

dev {
    enabled = false             # tools that aren't finished yet, such as a Windows-like Task Manager
    task_page = processes       # processes, performance, history, startup, users, details, services
    task_speed = normal         # high, normal, low, paused
    task_top = false            # always on top
    task_look = windows         # windows, or tessera for the colors of your theme
}

dashboard {
    edge = top                  # top, or bottom to let it rise from below
}

side {                          # a menu as tall as the screen: a small terminal, your music, the lyrics
    enabled = false
    position = left             # left, right
    width = 300
    see_through = 30            # 0-100 percent
    blur = 60                   # 0-100, how frosted the glass is
    terminal = fetch            # fetch, command, none
    command =                   # with "command": what it runs, such as cal
    command_seconds = 30        # and how often
    name =                      # empty: your own user name
    media = true
    lyrics = true               # only there when the song has some
}

music {                         # the music window in Dev Tools
    see_through = 20            # 0-95 percent
    blur = 60                   # 0-100
}

settings {                      # the window with the settings
    see_through = 25            # 0-90 percent
    blur = true                 # frosted glass behind it
    color =                     # empty follows the theme. Or one of your own, e.g. ##5B6CFF
    name =                      # what it calls you. Empty: your name on this Mac
    stars = true                # falling stars on the home page
}

about {                         # the window "About this Mac"
    name =                      # empty: the Mac's real name
    drawing = false             # true: Tessera's drawing, even with a picture of your own
    see_through = 0             # 0-90 percent
}

lyrics {                        # the lyrics window in Dev Tools
    style = storm               # storm, neon, karaoke, cover, glass, retro, paper, clear
    words = auto                # how many at a time: auto, 1, 2, 3, 4, line
    capitals = auto             # auto, yes, no
    top = true                  # over all other windows
    speed = 100                 # how fast the words follow each other inside a line, 50 to 250
    see_through = 0             # the background, 0 to 100
    words_see_through = 0       # the words, 0 to 90
}

widgets {
    enabled = true
    clock = true
    system = true
    calendar = true
    note = false
    position = topright         # starting corner; drag a widget to put it anywhere: topleft, topright, bottomleft, bottomright
}

# ---- Apps ----
bind = $mainMod, Q, terminal          # or: exec, open -na Ghostty
bind = $mainMod, E, exec, $files
bind = $mainMod, B, exec, $browser
bind = $mainMod, R, launcher
bind = $mainMod, space, launcher
bind = $mainMod, C, killactive
bind = $mainMod, M, exit
bind = $mainMod, comma, settings
bind = CTRL SHIFT, escape, taskmanager  # only does something while dev is on
bind = $mainMod, N, quicksettings
bind = $mainMod, tab, overview
bind = $mainMod, D, dashboard
bind = $mainMod SHIFT, N, notes        # the dashboard on your notes, ready to type
bind = $mainMod, A, dock
bind = $mainMod, W, showdesktop
bind = $mainMod, escape, session
bind = $mainMod SHIFT, D, toggledesktop
bind = $mainMod, Z, toggledesktop      # between Tessera and the Mac's desktop
bind = $mainMod SHIFT, W, nextwallpaper
bind = $mainMod, P, wallpapers
bind = $mainMod, right, nextwallpaper
bind = $mainMod, left, previouswallpaper
bind = $mainMod, X, lock
bind = $mainMod, I, toggleinfinite     # the endless desktop
bind = $mainMod, O, home               # back to where it began

# ---- Windows ----
bind = $mainMod, V, togglefloating
bind = $mainMod, F, fullscreen, 0      # the whole screen
bind = $mainMod SHIFT, F, fullscreen, 1  # between the bars
bind = $mainMod, T, togglesplit
bind = $mainMod, G, layout, toggle
bind = $mainMod SHIFT, C, centerwindow
bind = $mainMod, equal, equalize

# ALT with the left and right arrows changes the wallpaper. Remove those two binds if you use them to jump by word in text.
bind = $mainMod, H, movefocus, l
bind = $mainMod, J, movefocus, d
bind = $mainMod, K, movefocus, u
bind = $mainMod, L, movefocus, r
bind = $mainMod SHIFT, H, movewindow, l
bind = $mainMod SHIFT, J, movewindow, d
bind = $mainMod SHIFT, K, movewindow, u
bind = $mainMod SHIFT, L, movewindow, r
binde = $mainMod CTRL, H, resizeactive, -40 0
binde = $mainMod CTRL, J, resizeactive, 0 40
binde = $mainMod CTRL, K, resizeactive, 0 -40
binde = $mainMod CTRL, L, resizeactive, 40 0

# ---- Workspaces ----
bind = $mainMod, 1, workspace, 1
bind = $mainMod, 2, workspace, 2
bind = $mainMod, 3, workspace, 3
bind = $mainMod, 4, workspace, 4
bind = $mainMod, 5, workspace, 5
bind = $mainMod, 6, workspace, 6
bind = $mainMod, 7, workspace, 7
bind = $mainMod, 8, workspace, 8
bind = $mainMod, 9, workspace, 9
bind = $mainMod, 0, workspace, 10
bind = $mainMod SHIFT, 1, movetoworkspace, 1
bind = $mainMod SHIFT, 2, movetoworkspace, 2
bind = $mainMod SHIFT, 3, movetoworkspace, 3
bind = $mainMod SHIFT, 4, movetoworkspace, 4
bind = $mainMod SHIFT, 5, movetoworkspace, 5
bind = $mainMod SHIFT, 6, movetoworkspace, 6
bind = $mainMod SHIFT, 7, movetoworkspace, 7
bind = $mainMod SHIFT, 8, movetoworkspace, 8
bind = $mainMod SHIFT, 9, movetoworkspace, 9
bind = $mainMod SHIFT, 0, movetoworkspace, 10
bind = $mainMod, S, togglespecialworkspace
bind = $mainMod SHIFT, S, movetoworkspace, special
bind = $mainMod, grave, workspace, previous
bind = $mainMod, mouse_down, workspace, e+1
bind = $mainMod, mouse_up, workspace, e-1

# ---- Mouse ----
bindm = $mainMod, mouse:272, movewindow
bindm = $mainMod, mouse:273, resizewindow

# ---- Rules ----
windowrule = float, class:^com\.apple\.(systempreferences|calculator|ActivityMonitor|ScreenSharing|archiveutility)$
windowrule = float, title:^(Picture.in.Picture|Open|Save)$
# windowrule = workspace 3, class:Spotify

# exec-once = open -a Music
"""#
