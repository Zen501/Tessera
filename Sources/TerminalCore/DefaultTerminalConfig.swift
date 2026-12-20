public let defaultTerminalConfig = #"""
# Tessera Terminal. The language is kitty's, so options and color themes made for kitty work here.
# Saving this file applies it right away. Everything here is also in Settings (Command ,).

theme tessera                # tessera follows Tessera's colors. Or: night, forest, dusk, sand, none
shell .                      # . picks fish when it's installed, otherwise your login shell
greeting fetch               # fetch shows a short summary of your Mac. Or: none, or a command such as fastfetch

font_family monospace        # any installed font, e.g. JetBrainsMono Nerd Font
font_size 13
line_height 1.0

cursor_shape beam            # block, beam, underline
cursor_smooth yes            # the cursor glides instead of jumping
cursor_trail 1               # and leaves a short trail. 0 turns it off
cursor_blink_interval -1     # seconds. -1 follows the program, 0 never blinks

smooth_scroll yes
scrollback_lines 10000
window_padding_width 12
background_opacity 0.92
background_blur 30

tab_bar_edge top             # top, bottom
hide_window_decorations no   # yes hides the title bar, which looks best with tiling
macos_option_as_alt no       # yes, left, right
copy_on_select no
animations yes

# map cmd+g send_text all git status\n
# env EDITOR=nano
# include ~/.config/kitty/current-theme.conf
"""#
