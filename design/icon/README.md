# The icon of the app

Four glass candlesticks rising in steps, the last one blue: the drawing the owner chose on 2026-12-21. It was redrawn on December 24, 2026, on the black (`#16161C`) and the white (`#F4F6F4`) of the owner's older program, both even; the drawing is the same.

`keel-icon.swift` draws the pair, `icon-layers.svg` has the candlesticks as flat shapes, and `scripts/build-icons.py` makes the icon of the app from the four pictures.

The white one is the default (the owner, 2026-12-24): it is the only one the app carries for macOS, so Notification Center, the Finder and the Dock while Keel is closed show it in light and in dark. The black one is for the Dock while Keel is open in the dark look, and for the About window there. In the tinted look macOS colours the black one itself.

Why the icon of a notice does not follow the setting of Keel (tried on December 24, 2026, macOS 27.3, with empty apps): Notification Center asks the icon service for the icon by the id of the app. `setAlternateIconName`, which iPhone apps have, answers "This platform does not support setting alternate application icons". A picture given to the file of the app (`NSWorkspace.setIcon`) reaches the Finder, not the icon by id; another picture inside the app reaches it neither, not even after 20 seconds and a new registration, and breaks the signature. `NSApplication.applicationIconImage` is for the Dock alone. With both pictures in the app the system would choose by its own setting "Icon & widget style", not by that of Keel.
