# mac-trap

Edge controls for your Mac trackpad. Click and slide along the edges to change volume and brightness, scrub videos, and give the top corners a job. The middle of the trackpad works exactly as before.

A tiny menu bar app (about 270 KB, ~10 MB RAM, 0% CPU when idle). No network, no dependencies, no Dock icon.

Fork of [joelgjojo/brim](https://github.com/joelgjojo/brim) (MIT). Mac only; the upstream project also has Windows and Linux ports.

## What it does

![Trackpad zones](docs/zones.svg)

| Zone | Gesture | Action |
| --- | --- | --- |
| Right edge | Click, slide up/down | System volume, with the native macOS HUD |
| Left edge | Click, slide up/down | Display brightness, with the native macOS HUD |
| Bottom edge | Click, slide left/right, release | Seek the video or music in the front app |
| Top left | 1 click | Screenshot toolbar (`⌘⇧5`) |
| Top left | 2 clicks | Toggle keyboard backlight off, and back to its previous level |
| Top right | 1 click | Mute |
| Top right | 2 clicks | Toggle screen brightness off, and back to its previous level |
| Bottom left | 1 click | Open the Downloads folder |
| Bottom left | 2 clicks | Open Terminal (click again while it's in front to hide it) |
| Bottom right | none by default | Configurable |

A gesture needs one finger that lands in a strip **and** a physical click. Palms, typing, scrolling and multi-finger gestures are ignored. Hold Shift+Option while sliding for quarter steps.

## Changes from upstream

- Top corners swapped and extended: mute on the right, screenshot on the left.
- Bottom corners are configurable (`bottomLeft`, `bottomRight`).
- New `brightnessOff` action: dims the display to zero, and restores the previous level on the next run.
- New `keyboardBacklightOff` action: same toggle for the keyboard backlight.
- Mac only: Windows and Linux ports and their CI were removed from this repo.

Both toggles use private macOS APIs (DisplayServices and CoreBrightness), so a macOS update could break them. If the API is missing, the action does nothing (brightness falls back to pressing brightness-down). The saved level is held in memory and is lost if you quit the app while dimmed.

## Requirements

- Apple silicon Mac, macOS 14 Sonoma or later
- Built-in Force Touch trackpad or a Magic Trackpad
- Accessibility permission (asked on first launch)
- Xcode command line tools to build (`xcode-select --install`)

## Build and install

```bash
git clone https://github.com/sbaig2020/mac-trap.git
cd mac-trap
./scripts/build-app.sh --install
```

This builds `build/Brim.app`, copies it to `/Applications` and opens it. Leave off `--install` to build only.

Then grant **Accessibility**: System Settings → Privacy & Security → Accessibility → Brim.

> **Rebuilt and gestures stopped working?** Each ad-hoc build has a new signature, so macOS silently drops the old permission. Reset it and relaunch:
>
> ```bash
> tccutil reset Accessibility com.vyqodsgn.brim
> ```
>
> Then approve again. To avoid this, sign with a stable identity: `SIGN_ID="Apple Development: you@example.com" ./scripts/build-app.sh --install`.

The app keeps the name Brim and bundle id `com.vyqodsgn.brim` from upstream.

## Settings

Menu bar icon → **Edit Settings…** opens `~/Library/Application Support/Brim/config.json`. Save it, then **Reload Settings**. The menu also has **Launch at Login**. If you can't see the icon, your menu bar may be full or the notch may be covering it.

```json
{
  "enabled": true,
  "edgeWidth": 0.10,
  "bottomHeight": 0.12,
  "cornerSize": 0.15,
  "stepDistance": 0.045,
  "scrubStepDistance": 0.035,
  "scrubSecondsPerStep": 5,
  "swapSides": false,
  "haptics": true,
  "corners": {
    "topLeft": {
      "1": { "type": "keys", "key": "5", "modifiers": ["cmd", "shift"] },
      "2": { "type": "keyboardBacklightOff" }
    },
    "topRight": {
      "1": { "type": "mute" },
      "2": { "type": "brightnessOff" }
    },
    "bottomLeft": {
      "1": { "type": "url", "value": "~/Downloads" },
      "2": { "type": "app", "value": "com.apple.Terminal" }
    }
  }
}
```

Sizes are fractions of the trackpad (0.10 = 10%). Missing keys fall back to defaults. A top corner with no actions stays a normal part of the trackpad. An unconfigured bottom corner stays part of the seek strip; a configured one stops seeking inside its square (`cornerSize`). Corners are `topLeft`, `topRight`, `bottomLeft` and `bottomRight`. A corner with several click counts waits about 0.3s after the first click to tell one click from two.

### Corner action types

| `type` | Fields | Example |
| --- | --- | --- |
| `mute` | none | `{ "type": "mute" }` |
| `brightnessOff` | none. Toggles; restores the previous level. | `{ "type": "brightnessOff" }` |
| `keyboardBacklightOff` | none. Toggles; restores the previous level. | `{ "type": "keyboardBacklightOff" }` |
| `playPause` | none | `{ "type": "playPause" }` |
| `app` | `value`: bundle id or `.app` path. Clicking again while it's in front hides it. | `{ "type": "app", "value": "com.apple.Notes" }` |
| `url` | `value`: URL, file or folder path. Optional `browser` bundle id. | `{ "type": "url", "value": "https://github.com" }` |
| `keys` | `key` + `modifiers` (`cmd`, `shift`, `option`, `ctrl`, `fn`) | `{ "type": "keys", "key": "up", "modifiers": ["ctrl"] }` (Mission Control) |
| `shortcut` | `value`: name of a shortcut in the Shortcuts app | `{ "type": "shortcut", "value": "Focus On" }` |

## How it works

```
MultitouchSupport (private framework, loaded with dlopen)
        │  raw finger positions
        ▼
  TouchTracker ── where each finger landed / is now
        │
CGEventTap (left mouse down/drag/up)  ──►  GestureEngine
        │                                     │ edge gesture or normal click?
        │ swallowed if it's a gesture         ├─ volume / brightness → media key events (native HUD)
        ▼                                     ├─ timeline → arrow keys to the front app on release
    your apps                                 └─ corners → ActionRunner
```

| File | Role |
| --- | --- |
| `Multitouch.swift` | Loads MultitouchSupport, tracks fingers per trackpad |
| `EventTap.swift` | Intercepts clicks so edge gestures never reach apps |
| `GestureEngine.swift` | Zones, slide to steps, corner multi-click |
| `SystemKeys.swift` | Media keys and key combos |
| `Actions.swift` | Corner actions, brightness and backlight toggles, haptics |
| `HUD.swift` | Scrub overlay |
| `Config.swift` | `config.json` model |
| `AppDelegate.swift` | Menu bar, permissions, lifecycle |

It uses Apple's private MultitouchSupport framework, which may change in future macOS releases.

## Uninstall

Quit Brim from the menu bar, then:

```bash
rm -rf /Applications/Brim.app "$HOME/Library/Application Support/Brim"
```

Also remove Brim under System Settings → General → Login Items & Extensions.

## Credits and license

Created by [Joel G Jojo](https://github.com/joelgjojo/brim). Modifications by sbaig2020. [MIT](LICENSE).
