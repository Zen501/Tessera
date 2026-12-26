#!/bin/zsh
# Removes Tessera and its terminal. Your config in ~/.config/tessera and your notes stay.
if pgrep -x Tessera >/dev/null; then
    pkill -TERM -x Tessera   # puts windows and the Dock back on its way out
    for _ in {1..20}; do pgrep -x Tessera >/dev/null || break; sleep 0.5; done
    # Taking the permission from a running copy could freeze the mouse and keyboard, so it has to be gone by then.
    pgrep -x Tessera >/dev/null && { pkill -KILL -x Tessera; sleep 1; }
fi
if defaults read dev.tessera.shell savedDockSettings >/dev/null 2>&1; then
    # Tessera didn't get to restore the Dock itself, so do it from the settings it saved.
    defaults export dev.tessera.shell /tmp/tessera-prefs.plist
    for key in autohide autohide-delay autohide-time-modifier no-bouncing; do
        old="$(/usr/libexec/PlistBuddy -c "Print :savedDockSettings:$key" /tmp/tessera-prefs.plist 2>/dev/null)"
        if [[ -z "$old" ]]; then defaults delete com.apple.dock $key 2>/dev/null
        elif [[ $key == autohide || $key == no-bouncing ]]; then defaults write com.apple.dock $key -bool $([[ "$old" == 1 ]] && echo true || echo false)
        else defaults write com.apple.dock $key -float "$old"; fi
    done
    rm -f /tmp/tessera-prefs.plist
    killall Dock
fi
if [[ "$(defaults read dev.tessera.shell savedMenuBarAutohide 2>/dev/null)" == "false" ]]; then
    osascript -e 'tell application "System Events" to set autohide menu bar of dock preferences to false' >/dev/null 2>&1
fi
tccutil reset Accessibility dev.tessera.shell >/dev/null 2>&1
defaults delete dev.tessera.shell 2>/dev/null
defaults delete dev.tessera.terminal 2>/dev/null
# What sites kept in the browser goes with it.
defaults delete dev.tessera.browser 2>/dev/null
rm -rf "$HOME/Library/WebKit/dev.tessera.browser" "$HOME/Library/HTTPStorages/dev.tessera.browser" "$HOME/Library/HTTPStorages/dev.tessera.browser.binarycookies" "$HOME/Library/Caches/dev.tessera.browser" "$HOME/Library/Cookies/dev.tessera.browser.binarycookies"
rm -rf "$HOME/Applications/Tessera.app" "$HOME/Applications/Tessera Terminal.app" "$HOME/Applications/Tessera Browser.app" "$HOME/Library/Caches/dev.tessera.shell"
[[ -L "$HOME/.local/bin/tessera" ]] && rm "$HOME/.local/bin/tessera"
[[ -L "$HOME/.local/bin/tesserafetch" ]] && rm "$HOME/.local/bin/tesserafetch"
echo "Tessera is removed. Your config is still in ~/.config/tessera, your notes in ~/Library/Application Support/Tessera, and the browser's favorites in ~/Library/Application Support/Tessera Browser."
