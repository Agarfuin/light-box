# Light Box

A lightweight macOS menu bar organizer. It puts other apps' menu bar icons into one **box** icon. Click the box and a panel drops down under it with those icons; click one there and its menu opens.

> Status: experimental. Built and tested on macOS 27.3, where a system process (MenuBarAgent) draws the
> whole menu bar. See "How it works" for what that changes.

## Build and run

```sh
scripts/run.sh            # debug build → build/LightBox.app, quits the old copy, opens the new one
scripts/build-app.sh      # release build only
swift test                # unit tests (geometry and layout logic)
swift scripts/make-icon.swift   # redraw the app icon (Resources/AppIcon.icns)
build/LightBox.app/Contents/MacOS/LightBox --scan   # print what the icon scan sees, then exit
```

The SwiftUI macros come with Xcode, not the Command Line Tools. The scripts set `DEVELOPER_DIR` to `/Applications/Xcode.app` automatically. When you run `swift build` or `swift test` by hand, export `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` first.

### Permissions

- **Accessibility** (required): finds the icons and clicks them.
- **Screen Recording** (optional): shows real icon pictures in the panel. Without it you see app icons.

macOS ties these permissions to the app's signature. An ad-hoc signed build gets a new signature every time, so the permissions have to be granted again after each rebuild. To avoid that, run `scripts/create-dev-cert.sh` once. It creates a local "LightBox Dev" signing identity in your login keychain, which `build-app.sh` then picks up.

## Using it

| Action | What happens |
| --- | --- |
| Click the box | Opens the panel with the icons in the box |
| ⌥-click the box, or click the thin separator | Shows or hides the icons in the box in the menu bar |
| Right-click the box | Options: rearrange, permissions, launch at login, diagnostics, quit |
| ⌘-drag an icon left of the separator | Puts it in the box (macOS's own ⌘-drag reordering) |
| Right-click → Separator Width | Automatic (default), or a fixed width if automatic hides too much or too little |

## How it works

- **Separator:** a second status item sits left of the box. Collapsing it widens it:
  - **macOS 26+:** MenuBarAgent drops an item that is far too wide, so the huge width that Hidden Bar and Ice use hides nothing. Instead, the separator gets slightly wider than the free room left of the box: the area from the notch, or the end of the frontmost app's menus, up to the box. MenuBarAgent then moves the separator and every icon left of it into its own overflow, and only macOS's `«` chevron stays visible. On a 14" MacBook Pro the free room was about 283 pt; widths of 250–400 pt hid cleanly, 150 pt left a visible gap, and 450 pt or more hid nothing. The width is recalculated whenever the frontmost app, the active display or the display setup changes (`MenuBarGeometry.collapsedSeparatorLength`), then checked against what the bar actually did (see Self-check).
  - **Several displays:** each display has its own menu bar, and MenuBarAgent lays each one out separately, but a status item has one width on all of them. So the width is worked out for the display the box is on. macOS moves status items to the active menu bar, so that is the display you are working on. A display also has one copy of its bar per Space, each laid out for that Space's app menus, and the width has to hide the icons in all of them. On a 1920 pt external display with the box at 1397 pt, only 910–930 pt did: 880 pt pushed the icons behind a `«` far to the left and left an empty gap, and 945 pt or more hid nothing. The first guess starts the status area a quarter of the way across a display without a notch and stays under half the display's width (`MenuBarGeometry.statusAreaMinX`, `maxSeparatorLength`).
  - **Self-check:** after setting the width, Light Box reads every copy of the active display's bar. If the chevron isn't next to the box, the separator is still showing, so it tries wider: straight to the widest width the display is expected to keep (half its width less 30 pt), then in small steps. If the separator is gone, MenuBarAgent dropped it, so it tries narrower (`MenuBarGeometry.SeparatorWidthSearch`). The width that worked is remembered per display and box position, but only if the box stayed there for the whole check: with AutoRaise, the active display can change mid-check, and a reading from one display must not be filed under the other. A remembered width that stops working is forgotten. If no width hides every copy, the widest one MenuBarAgent kept is used, and that display isn't searched again for 10 minutes, so the icons don't keep moving. The check runs again when the frontmost app, the Space or the display changes; when nothing needs changing, it is a single read.
  - **Order check:** before collapsing, Light Box checks the separator is left of the box. On a full bar macOS stacks both under its chevron, so the order is read from the first copy of the bar, active display first, where they sit side by side.
  - **One width for every display:** a status item has the same width on every display, so the display that isn't active shows the icons whenever its working width differs, and AutoRaise changes the active display each time the pointer crosses over. After the self-check, Light Box looks at every display's copies of the bar: the icons in the box are the apps' icons MenuBarAgent lists before the separator (each copy lists its icons in the bar's left-to-right order, even where they are stacked under the chevron), and a display hides them when each one is under its chevron and the separator isn't showing as a gap (`MenuBarGeometry.boxIconsHidden`). If a display still shows them, Light Box tries the other display's working width; if that hides the icons everywhere, it becomes the width for both, so switching displays moves nothing. This works when one bar is full: on a full built-in bar, MenuBarAgent drops a 930 pt separator but keeps the icons in its overflow anyway.
  - **Older macOS:** a 10,000 pt width pushes the icons off screen.
- **Scan** (`MenuBarItemScanner`):
  - macOS 26+: reads MenuBarAgent's windows through Accessibility. Each icon is a top-level group. Its child is a remote element of the owning app, so `AXUIElementGetPid` names the owner. MenuBarAgent keeps a few copies of the bar for each display. Positions come only from the copies on the display the box is on.
  - Older macOS: reads each app's `AXExtrasMenuBar`.
- **Panel:** lists icons that are left of the separator, or stacked under macOS's own "Show Hidden Menu Bar Items" chevron. That includes icons macOS hid by itself because the bar was full.
- **Click:** shows the hidden section, then presses the icon through Accessibility (`AXPress`, `AXShowMenu`, or a synthesized click as the last resort). It hides the section again once the icon's menu closes.
- **Diagnostics:** every scan writes `~/Library/Logs/LightBox/last-scan.txt` and appends to `scan-history.txt` in the same folder. A terminal can drive the separator with a distributed notification named `dev.local.LightBox.debug` (`collapse <width|auto>`, `width <width>` to try a width and watch the self-check correct it, `expand`); see `AppDelegate.installDebugTrigger`. Logs: `log stream --predicate 'subsystem == "dev.local.LightBox"' --level debug`.

## Known limitations

- On macOS 26+, a full menu bar sends new icons, including the box itself, into macOS's own overflow. Make room by quitting a few menu bar apps.
- With several displays, one width hides the icons on both only when it happens to work on both (for example when one display's bar is full). Otherwise the icons are hidden on the active display only, and the other display shows them, with an empty gap where the separator is, until you work there.
- The automatic width relies on MenuBarAgent behaviour measured on one Mac (macOS 27.3) and one external display. If it hides too little or too much, choose a fixed width under right-click → Separator Width.
- The `«` chevron that macOS shows for its overflow stays visible next to the box. Clicking it would make macOS show the hidden icons at the far left with a wide gap (our separator), so Light Box notices the overflow opening (`OverflowWatcher`), shows the icons next to the box instead, and hides them again once the pointer has been out of the menu bar for 2 s and no menu is open. The icons may flash at the far left for a moment first.
- Moving icons out from under a resting pointer can leave an app thinking the pointer is still on its icon. An app with a custom hover card may then keep showing it and move it along with the mouse. Light Box waits for the pointer to leave an icon before hiding it, and nudges the pointer by 1 px after each layout change so the window server re-checks what is under it. macOS itself stacks hidden icons under its `«` chevron, so hovering the chevron can still trigger an icon's hover card.
- A clicked icon's menu opens at the icon's real place in the menu bar, not inside the panel.
- Some system items (Control Center, Clock) can't be moved past the separator.
