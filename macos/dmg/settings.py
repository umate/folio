# Installer window for `make dmg` (dmgbuild settings). background.png is 660x400, with a @2x version for Retina;
# both are rendered from background.html.
files = ["build/Build/Products/Release/Folio.app"]
symlinks = {"Applications": "/Applications"}
icon = "build/Build/Products/Release/Folio.app/Contents/Resources/AppIcon.icns"
background = "macos/dmg/background.png"
format = "UDZO"
window_rect = ((200, 200), (660, 432))  # 32 for the title bar, or Finder adds scroll bars
icon_locations = {"Folio.app": (170, 189), "Applications": (490, 189)}
icon_size = 128
text_size = 13
