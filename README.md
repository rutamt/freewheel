# FreeWheel

A lightweight macOS menu bar app that adds middle click to any Mac, plus Windows-style auto-scroll. It has no Dock icon, no main window and no external dependencies.

## Features

- **Key + click:** hold a key of your choice (fn, Control, Option, Command or Shift) and left click to middle click. Dragging works too, and keeps going if you let go of the key before the button, which suits CAD panning.
- **Three-finger click and tap:** middle click from the trackpad.
- **Auto-scroll:** hold the mouse wheel briefly, then move the cursor to scroll, while a quick wheel click stays a normal middle click. The further the cursor is from the marker, the faster the page scrolls. Choose which gestures start it, and set the hold time, direction and sensitivity.
- **Four-finger swipes:** left and right switch tabs, down minimizes all windows, up restores them. Set each direction to any keyboard shortcut or a common Mac action, and tune how readily swipes register.
- **Per-app controls:** turn FreeWheel off entirely in an app, or turn off only auto-scroll.
- **Hideable menu bar icon:** open the app again to bring the icon back.
- **Start at login**

## Requirements

- macOS 13 or later
- Accessibility permission, which FreeWheel needs to read and change mouse events
- Xcode Command Line Tools, to build it (`xcode-select --install`); Xcode itself isn't needed

## Install

Download `FreeWheel.dmg` from the [latest release](https://github.com/rutamt/freewheel/releases/latest), or build it yourself:

```bash
./make_dmg.sh
```

Open `FreeWheel.dmg` and drag FreeWheel to Applications. Launch it from there, then:

1. Click the FreeWheel icon in the menu bar.
2. Click **Accessibility Permission: Needs Access**.
3. Turn FreeWheel on in System Settings > Privacy & Security > Accessibility.

The menu row changes to **Granted** within a couple of seconds, with no restart.

The app is ad-hoc signed, not notarized. On a Mac other than the one that built it, approve the first launch under System Settings > Privacy & Security > Open Anyway.

## Usage

The menu has the quick switches: four-finger swipes, mouse wheel auto-scroll, turning things off in the frontmost app, **Settings…** and **Hide Menu Bar Icon**. Open FreeWheel again, or press fn + Control + Option + M, to bring a hidden icon back.

| Settings tab | What it sets |
| --- | --- |
| Swipes | The action for each direction, swipe distance and diagonal tolerance, with a live test area |
| Middle Click | The key for key + click (or off), three-finger click and three-finger tap |
| Auto-Scroll | What starts it, wheel hold time, direction and speed |
| General | Start at login, the menu bar icon, and the apps where FreeWheel or auto-scroll is off |

### Four-finger swipes

A swipe can press a shortcut you record (choose **Keyboard Shortcut…**) or run one of the built-in tab, window, system and media actions. The built-in shortcuts are the macOS defaults, so if you have remapped one, record your own instead.

Turn off macOS's own four-finger gestures under System Settings > Trackpad > More Gestures, and quit any other gesture app, or one swipe will do two things. A swipe fires as soon as the fingers have travelled far enough, once per touch. Scrolling is blocked once three fingers are down, so a swipe can't also send the browser back or forward. While the settings window is in front, swipes are reported there instead of performed, along with why one didn't register.

Restore brings back the windows that the swipe minimized. If there are none, for example after a relaunch, it restores every minimized window. Full-screen windows and hidden apps are left alone.

### Auto-scroll

- **Quick wheel click:** a normal middle click, so links open in new tabs as usual.
- **Hold past Hold Time (0.15 s by default), or press and drag, then release:** scrolling runs until the next click or key press.
- **Keep the wheel down and scroll for over a second:** scrolling stops when you release.

What's under the start point keeps scrolling wherever you move the mouse, even over other windows or the menu bar. The real pointer stays frozen during auto-scroll while a stand-in arrow follows your hand, and the pointer lands where the arrow ended up when you stop.

On a trackpad, a gesture set to start auto-scroll no longer middle clicks, but you can have a three-finger click start auto-scroll and keep a three-finger tap as a middle click. Key + click is always a real middle click.

## Build from source

```bash
./build.sh
open FreeWheel.app
```

To try a change without replacing the installed app, run `./try.sh`. It runs a separate "FreeWheel Test" copy with its own Accessibility permission, and reopens the installed app when you quit it.

This creates `FreeWheel.app` in the project folder. Each rebuild changes the ad-hoc signature, so macOS stops honoring the earlier Accessibility grant even though System Settings still shows it on. After rebuilding, reset it and grant it again:

```bash
tccutil reset Accessibility com.freewheel.FreeWheel
```

To skip this, create a self-signed code signing certificate in Keychain Access and build with `SIGN_IDENTITY="Your Certificate Name" ./build.sh`.

## Troubleshooting

| Problem | Fix |
| --- | --- |
| Menu says **Needs Access** but System Settings shows FreeWheel on | Run the `tccutil` command above, then grant access again |
| Three-finger gestures misbehave | Check for conflicts with "Tap with Three Fingers" under Trackpad > Point & Click, and "Three Finger Drag" under Accessibility > Pointer Control > Trackpad Options |
| fn + click does nothing | Another tool may be remapping fn, such as Karabiner. Choose a different key under **Settings > Middle Click** |
| Icon is hidden | Open FreeWheel again from Spotlight or Finder |

## Limitations

- FreeWheel can't tell two mice apart, so auto-scroll settings apply to every mouse.
- Three-finger features use `MultitouchSupport`, a private Apple framework. If a future macOS removes it, those options gray out and the rest of the app keeps working.

## Project layout

| File | Purpose |
| --- | --- |
| `main.swift` | App delegate, menu, permissions |
| `AppSettings.swift` | Saved settings and applying them |
| `SettingsWindow.swift` | Settings window and shortcut recorder |
| `EventTapManager.swift` | Event tap, click rewriting, ignore lists, keyboard shortcut |
| `AutoScrollManager.swift` | Auto-scroll engine and on-screen marker |
| `TrackpadManager.swift` | Multitouch bridge and tap recognition |
| `SwipeRecognizer.swift` | Four-finger swipe recognition and scroll blocking |
| `Actions.swift` | Swipe actions and shortcuts |
| `WindowActions.swift` | Presses keys, minimizes and restores windows |
| `generate_icon.swift` | Draws the app and menu bar icons |
| `build.sh` / `make_dmg.sh` | Build the app and the disk image |
