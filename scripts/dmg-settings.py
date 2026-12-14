# How the disk image's window looks, read by dmgbuild in scripts/release.sh:
# a small window, large icons, Mudra on the left and Applications on the right.
# The picture behind them is one grey arrow on a clear ground (scripts/make-dmg-background.swift),
# so the window keeps Finder's own light or dark colour.
files = [defines["app"]]
symlinks = {"Applications": "/Applications"}
format = "UDZO"
background = "scripts/dmg-background.png"
default_view = "icon-view"
show_toolbar = False
show_status_bar = False
show_tab_view = False
show_pathbar = False
show_sidebar = False
window_rect = ((300, 300), (540, 330))
arrange_by = None
icon_size = 128
text_size = 13
icon_locations = {"Mudra.app": (140, 140), "Applications": (400, 140)}
