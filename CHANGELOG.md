# What's new

## 0.9.17

- New: "About this Mac", a window like the one in macOS, with a picture and a name of your own. Right-click it, drop a picture on it, or use Settings > About. It has no serial number and no date in it.
- The settings window can be see-through, with frosted glass behind it or without. It's under Wallpaper & style, at the bottom.
- Your own lyrics: write or paste the words, play the song, and press the space bar when each line starts. Times can also be typed, or moved by a tenth of a second. They stay on your Mac and win over lyrics that were found.
- Infinite desktop: Tessera Browser is a real window there too, like the terminal.

## 0.9.16

- New: Tessera Browser, a small browser of its own, built on the engine that Safari uses. Tabs, favorites, search, find, downloads and private windows.
- It can be see-through, the pages too: the half circle in its bar sets how much. Pages keep a hint of their own color, so they can still be read.
- It blocks common ads and trackers. Ads that YouTube puts into its videos stay.
- It asks before every download, before a site uses the camera or microphone, and before a link opens another app. It doesn't save passwords or a list of the sites you visit.
- It's an app of its own, so websites have nothing to do with the permissions Tessera has.

## 0.9.15

- Infinite desktop: pull an app's edge or corner to change its size. Its picture stretches while you pull, and the app itself takes the new size once, when you let go.
- Tessera Terminal is a real window there. Click it to come closer and type right away; at 100% you use it like everywhere else.
- Lyrics window: the words follow each other faster, more like people sing, and their speed can be changed.
- Two new buttons there. The hand holds the words for 3 seconds when they're ahead of the song; press it again to go on sooner. The arrow shows the next line now, for words that are late. Each song remembers it.
- Lyrics that were found once are kept on the Mac, so they're there at once the next time.

## 0.9.14

- Infinite desktop, made new: while you look around, you move pictures of your windows, and the real ones wait underneath. Moving and zooming no longer has to wait for any app, however many are open.
- The mouse wheel makes apps bigger or smaller, right where the pointer is. A pinch on the trackpad does too. Two fingers still move around.
- A double click on an empty place shows everything at once, and another one brings the real size back. From far away you see the apps' icons too.
- Clicking an app flies you into it. Settings > Desktop can give the wheel its old job back.
- The pictures need Screen Recording. Without it you see the apps' icons, and a button that asks for it.
- Fixed: Tessera stood still, and closed itself after 15 seconds, when the browser or a music app took long to say what's playing. It's asked by a small helper now, so nothing waits for it.
- If Tessera ever stops answering again, it writes down why in `~/.config/tessera/last-freeze.txt`, which stays on your Mac, and opens itself again.
- Lyrics window: the background and the words can be see-through.

## 0.9.13

- New in Dev Tools: the lyrics window. The words of the song that's playing, a few at a time and as big as the window allows, each lighting up when it's sung.
- Eight styles: Storm, Neon, Karaoke, Album cover, Glass, Old computer, Paper and Only words.
- Drag it anywhere, pull its corner to change the size, and choose how many words you see at a time. It remembers its place.
- A song whose words come too early or too late can be corrected in the right-click menu. That's kept per song.
- Lyrics follow the music again right away after a pause.
- Closing the quick settings no longer stops the dashboard from seeing what's playing.

## 0.9.12

- Infinite desktop: hold the right button anywhere and drag to move it, also over apps. A right click without moving still opens the menu.
- Holding an empty place and dragging moves it too, now also when you use your apps right there. The pointer turns into a hand where you can hold on.

## 0.9.11

- Task Manager, graphics: four small graphs at the top (all of it, render, geometry and the busiest app) and the memory graphs below. All of them are real readings.
- Graphs always show 60 seconds, also with the high update speed.
- Numbers and names stand closer together in straight columns, and long names stay on one line.
- Copy and Flex are only in the Task Manager's settings now.

## 0.9.10

- Task Manager, graphics: dedicated and shared GPU memory are two graphs with their own size, and the number above each one is where its line is. A Mac's own graphics only have shared memory.
- Task Manager, memory: in use, standby and free always add up to the whole amount. With the Windows look it uses Windows' words: committed, cached, non-paged pool and page file.
- Every part has its own color: blue for the CPU, purple for memory, green for disks, orange for networks and teal for graphics.
- Flex: a card or chip brings its own memory, cores and caches, so nothing contradicts its name.

## 0.9.9

- Fixed: switching Tessera off in Accessibility while it was running could freeze the mouse and keyboard of the whole Mac. Now it lets go of both at once and asks in a small window.
- A guard checks twice a second that Tessera is still allowed to listen and still answers. If not, keys and clicks go straight to your apps.
- If Tessera itself ever hangs for 15 seconds, it quits and gives you the Dock and menu bar back.
- Moving the pointer never waits for Tessera any more.
- Installing and uninstalling wait until a running copy is really gone before they touch its permission.

## 0.9.8

- cpufetch: switch between your photo and the drawing. The photo is never deleted by that.
- Task Manager: above the memory graph is what's really in use, not the amount of memory a second time.

## 0.9.7

- cpufetch keeps a picture of your own for every chip. Drop one on the drawing, and it comes back whenever that chip is shown.

## 0.9.6

- The Task Manager looks like the one in Windows: its greys and blue in light and dark, flat buttons, minimize, maximize and close in the corner, and a View menu. Settings has Tessera's own look too.
- Graphs stay inside their border.
- cpufetch shows a picture of your chip, with a tile for every core and colors for every generation from M1 to M5, Pro, Max and Ultra. You can also choose a picture of your own.
- Flex: give the Task Manager and cpufetch another amount of memory, CPU, GPU or SSD, with one click or your own words, and one button to get the real ones back. A small Flex sign shows while it's on.

## 0.9.5

- After a new version, Tessera asks for Accessibility in a small window instead of covering the whole screen on every desktop. Other apps, macOS's own questions and your desktops stay within reach.
- An old Accessibility entry that looks switched on but doesn't count is cleared when you click the button.
- The first launch has a way out at any time.

## 0.9.4

- Settings > Developer: tools that aren't finished yet. They're off until you turn them on, and nothing of them runs until you open one.
- Task Manager, laid out like the one in Windows: processes with their helpers below them, live graphs for the processor, memory, disks, network and graphics, app history, startup apps, users, details and services. ⌃⇧Esc opens it.
- cpufetch: what's inside your Mac's chip, with a picture that has a tile for every core. In the terminal: `tesserafetch --cpu`.

## 0.9.3

- Notes in the dashboard: to-dos you add with Return and tick with a click, and as many notes as you like next to them. ⌥⇧N opens them ready to type.
- To-dos and notes can be important and can have a day. The box with the day gets redder every day of the last week, and what's due comes first. Type "call Ahmed tomorrow" or "! rent 25/12" and both are filled in.
- What's due today shows as a red dot in the bar and once as a message.
- In a note, "- " makes a point and "[] " a box to tick, Return starts the next one, and links can be clicked. What you delete can be brought back.
- In the launcher, type + and a to-do to write it down, or some words to find a note.
- The note on the desktop shows the same to-dos and notes.
- Your own icon in the bar: right-click it, or Settings > Panels.

## 0.9.2

- Right-click menus in the launcher and docks always belong to the app you clicked. They show its name, and Quit says which app it quits.
- An app that quits leaves "Open now" in the launcher at once.
- Notifications grow out of the corner of the frame. They wait while the pointer is on them, show all of their text, and leave with a click or a push to the right.
- A dinosaur game on the lock screen, with the rules of the one browsers show without internet: cacti, birds, night, and it gets faster and faster. Click the dinosaur to play.
- The launcher, the dock and notifications pour out of the frame like the menus next to the bar do.

## 0.9.1

- Settings has a new layout: search at the top, an About page with everything about this Mac, and pages for services, language and region.

## 0.9.0

- Settings opens on a page for Tessera itself, with its state and version, macOS and the kernel.
- Settings > Update finds new versions on GitHub and installs them with one click.
- A new icon: a window made of tiles.
- One dock: Tessera's own, always in sight. NewDock is off unless you turn it on.
- The dashboard is easier to click. Tabs react when you press, cards open their page, buttons are bigger, and it no longer closes when the pointer slips off for a moment.
- Quitting fades Tessera out while the windows go back to their places. An app that doesn't quit comes to the front, in case it's asking something.
- The Mac's Dock stays away, also when something turns it back on.

## 0.8.0

- Apps in the bar's workspaces, with small pictures of their windows.
- Lyrics, an easier weather page, your own colors, and sound and brightness at the edge of the screen.
- The infinite desktop shows only your open apps. Click one to go into it.
- `⌥Z` switches between Tessera and the Mac's desktop.
