# Flow Control

A native macOS app for the **Amkette XS Flow Plus** mouse. It replaces Amkette's web configurator and adds
things the mouse can't do on its own: per-app lighting, per-app buttons and wheels, and extras for Claude and Figma.

> Not made by or affiliated with Amkette. It talks to the mouse using a protocol worked out from Amkette's
> web configurator ([PROTOCOL.md](PROTOCOL.md)).

## Features

**Lighting**
- All the mouse's effects (Steady, Breathing, Rainbow flow, Rainbow wave, Rainbow steady, Neon, Marquee), with brightness, speed and direction.
- **App colours**: the light changes colour for the app in front, or takes the colour of each app's icon.
- **Smart app lighting**: your own step animations that play when an app comes to the front.
- **DPI indicator**: each DPI level has its own colour, shown when you press the DPI button.

**Buttons and wheels**
- Remap all 10 buttons: clicks, double and triple click, keyboard shortcuts, macOS functions (Mission Control, app switcher, show Dock…), media keys, DPI, macros.
- **Flow Control actions**: open an app or website, run a Shortcut, type text, lock the screen and more.
- Macros recorded and stored on the mouse.
- **Per app**: thumb wheel up/down, sideways or zoom; main wheel speed and direction; side buttons as shortcuts; hold a button and move to pan.

**Premium** (free, it's just the name of the section)
- **Claude**: the light breathes while Claude Code is working and blinks when it needs you or finishes an answer.
- **Figma**: the light shows your current tool; Back/Forward undo and redo; the thumb wheel zooms; copy the colour under the pointer.
- **Focus timer**: work in rounds, and the light tells you when to take a break.

**Also**: DPI levels, polling rate and sleep timer, saved profiles you can export and share, and it runs quietly in the background with no Dock icon.

## Install

Needs **macOS 14 (Sonoma) or later** and an Amkette XS Flow Plus connected by its 2.4G receiver or USB-C cable (not Bluetooth).

1. Download `FlowControl-x.y.zip` from the [latest release](../../releases/latest) and unzip it.
2. Drag **Flow Control** into your **Applications** folder and open it.
3. macOS will say it can't check the app, because it isn't from an identified developer. Click **Done**, then go to
   **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to Flow Control.
4. Open Flow Control again and allow **Input Monitoring** (how it talks to the mouse). For the wheel and button
   features, also allow **Accessibility**.

Flow Control then starts by itself when you log in. Open it from Applications or Spotlight to see its window;
closing the window keeps everything working. To stop it: **General → Quit Flow Control**.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`).

```bash
git clone https://github.com/SabeelShaikh/flow-control.git
cd flow-control/FlowControl
./build.sh          # builds and installs to ~/Applications, starts at login
./package.sh 1.0    # or: builds a shareable zip in FlowControl/dist
```

Developer notes are in [DEVELOPMENT.md](DEVELOPMENT.md).

## Uninstall

1. In Flow Control: **General → Quit Flow Control**.
2. Delete Flow Control from Applications.
3. Delete `~/Library/LaunchAgents/com.local.flowcontrol.plist` and `~/.config/mouse-rgb`.

If you turned on the Claude features, switch them off first (it removes its hooks from `~/.claude/settings.json`).

## Licence

MIT. See [LICENSE](LICENSE).
