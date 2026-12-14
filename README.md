<p align="center"><img src="Design/AppIcon.svg" width="160" alt="MenuHide icon"></p>

# MenuHide

A small Mac app that hides menu bar icons behind a chevron. Built for **macOS 27 Golden Gate**, where classic tools like Ice or older Bartender versions no longer work.

```
 [Always Hidden]  ⦙  [Hidden]  ‹  [Visible]   Battery Wi-Fi Clock
               divider      chevron
```

## Features

- **Three sections:** Visible, Hidden, Always Hidden
- **Drag & drop:** hold ⌘ in the menu bar, drag icons between the dividers (the ⦙ divider only shows up while arranging), release
- **Expand on hover** when the pointer rests on the right side of the menu bar
- **Auto-collapse** after a configurable delay (Off / 2 / 3 / 5 / 10 / 30 s), but not while a hidden app has a menu open
- Assign sections from the right-click menu as well
- Launch at login
- **English and German**, follows the system language or can be switched in the menu

| Section | Collapsed | Expanded | ⌘ held |
|---|---|---|---|
| Visible | ✓ | ✓ | ✓ |
| Hidden | – | ✓ | ✓ |
| Always Hidden | – | – | ✓ |

## Installation

1. Download `MenuHide-x.y.dmg` from [Releases](../../releases), open it and drag `MenuHide.app` to **Applications**. The app must live there, otherwise macOS hides its own icons.
2. The app is not notarized. On first launch: right-click → **Open**, or click "Open Anyway" in *System Settings → Privacy & Security*.
3. Allow MenuHide in *Privacy & Security → Accessibility*. This is how it sees where you dragged the icons.

## Usage

| Action | Result |
|---|---|
| Click ‹ | Expand / collapse |
| Hold ⌘ in the menu bar | Show all icons, drag them between sections |
| Click ⦙ (only shown while arranging) | Finish arranging |
| Right-click | Menu: sections, automation, language, launch at login, diagnostics |

## Building

Open `MenuHide.xcodeproj` in Xcode and press ⌘R. On first launch the app offers to copy itself to Applications.

The app is only ad-hoc signed, so after every new build you have to remove and re-add it under Accessibility.

## How it works

macOS 27 draws the whole menu bar as a single window, so the old trick of pushing icons off screen no longer works. Instead, MenuHide uses the private feature behind Assessment Mode (`MBAssessmentModeAssertion` from `MenuBarClientCore.framework`): the app passes a list of allowed apps and macOS hides all others. Icon positions are read through the Accessibility API (`AXExtrasMenuBar`).

## Limitations

- Uses a **private Apple API**. A macOS update may change it; MenuHide then reports the problem instead of crashing.
- Hiding works per **app**, not per icon. If an app has several icons, the leftmost one decides.
- While anything is hidden, clicking the clock does not open Notification Center, and Now Playing as well as the microphone/camera indicators are hidden.
- Icons of processes without a bundle ID are always hidden while a restriction is active.
- Apple's own items (clock, Wi-Fi, battery …) always stay visible. Hide those in *System Settings → Menu Bar*.

## License

MIT
