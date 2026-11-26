# Flow Control: developer notes

A macOS app for the Amkette XS Flow Plus: lighting, per-app colours, button mapping, macros, DPI and
performance settings.

- App: `~/Applications/Flow Control.app`. Runs in the background (no Dock icon, optional menu bar icon), starts at login and restarts if it stops (LaunchAgent `com.local.flowcontrol`).
- Source: `FlowControl/Sources`. Rebuild and reinstall on this Mac with `FlowControl/build.sh`. Build a shareable zip with `FlowControl/package.sh <version>` (universal, ad-hoc signed, into `FlowControl/dist`).
- Signed with the self-signed "Flow Control Local Signing" certificate in the login keychain, so
  Input Monitoring stays allowed across rebuilds. Without it the build is ad-hoc signed and needs
  `tccutil reset ListenEvent com.local.flowcontrol` plus a fresh approval after each rebuild.
- Icon: built from the cut-out product photo `FlowControl/Mouse.png` by `FlowControl/make-icon-photo.swift` (`swiftc make-icon-photo.swift -o build/make-icon-photo && build/make-icon-photo && iconutil -c icns AppIcon.iconset -o AppIcon.icns`). `Mouse.png` itself is cut out of `Mouse-source.webp` by `cutout.swift`.
- Settings: `~/.config/mouse-rgb/config.json`. Log: `~/Library/Logs/mouse-rgb.log` (also the Activity screen).
- Protocol notes: `PROTOCOL.md` (reverse-engineered from Amkette's web configurator).

## Lighting architecture

Base = Amkette's own model, stored on the mouse: one effect (off, steady, six built-in animations) with
brightness / speed / direction, plus eight DPI-level colours (Steady shows the active level's colour).

Flow Control adds layers; the highest active one wins:

1. Mouse lighting (the base)
2. App colour: a solid colour for the app in front, if it has one
3. Editing: the colour you're changing in the app, live

Code: `Sources/Lighting.swift` (`LightTarget`, `LightDriver`: remembers what the mouse was told and sends only
the difference) and the "Lighting layers" part of `Sources/Engine.swift` (`mouseLayer`, `appLayer`,
`resolveTarget`, `updateLight`).

## Things to know

- Individual LEDs can't be addressed. Custom colours only show in the Steady effect.
- macOS blocks access to the mouse's settings while a password field is focused (secure input); the app pauses and resumes by itself.
- Thumb wheel → up/down scrolling (Scrolling screen): `Sources/ScrollRemapper.swift`, an HID-level event tap that
  needs Accessibility permission. Automatic mode keeps sideways scrolling for listed apps and views with a horizontal scroll bar.
- Works over the USB-C cable or the 2.4G receiver (cable preferred when both are connected), not Bluetooth.
- The mouse can't report its button mapping, macros or DPI table. The Buttons and Performance screens
  show what Flow Control last wrote; nothing is sent until "Write to mouse".
- Every colour change is saved on the mouse and makes it blink once, so duplicates are skipped and fades aren't used.

## Uninstall

```bash
launchctl bootout gui/$(id -u)/com.local.flowcontrol
rm -rf ~/Applications/Flow\ Control.app ~/Desktop/Flow\ Control ~/Library/LaunchAgents/com.local.flowcontrol.plist ~/.config/mouse-rgb
```

Then delete "Flow Control Local Signing" in Keychain Access.

