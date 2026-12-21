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
- **Keyboard shortcut** to show or hide the Hidden section (default ⌃⌥ M, changeable in the menu)
- **Profiles:** save layouts ("Work", "Presentation") and switch between them; one can be used automatically while an external display or projector is connected
- **Behind the Notch:** lists icons covered by the MacBook notch and opens their menu when you pick one
- **Updates** from GitHub with one click (checksum verified)
- Launch at login
- **English and German**, follows the system language or can be switched in the menu

| Section | Collapsed | Expanded | ⌘ held |
|---|---|---|---|
| Visible | ✓ | ✓ | ✓ |
| Hidden | – | ✓ | ✓ |
| Always Hidden | – | – | ✓ |

## Installation

1. Download `MenuHide-x.y.dmg` from [Releases](../../releases), open it and drag `MenuHide.app` to **Applications**. The app must live there, otherwise macOS hides its own icons.
   Or with [Homebrew](https://brew.sh): `brew tap lucal2211/menuhide https://github.com/lucal2211/MenuHide && brew install --cask menuhide`
2. The app is not notarized. On first launch: right-click → **Open**, or click "Open Anyway" in *System Settings → Privacy & Security*.
3. Allow MenuHide in *Privacy & Security → Accessibility*. This is how it sees where you dragged the icons.

## Usage

| Action | Result |
|---|---|
| Click ‹ | Expand / collapse |
| Hold ⌘ in the menu bar | Show all icons, drag them between sections |
| Click ⦙ (only shown while arranging) | Finish arranging |
| ⌃⌥ M | Expand / collapse |
| Right-click | Menu: sections, profiles, icons behind the notch, automation, shortcut, language, launch at login, updates, diagnostics |

## Building

Open `MenuHide.xcodeproj` in Xcode and press ⌘R. On first launch the app offers to copy itself to Applications.

The app is only ad-hoc signed, so after every new build you have to remove and re-add it under Accessibility.

## How it works

macOS 27 draws the whole menu bar as a single window, so the old trick of pushing icons off screen no longer works. MenuHide has two ways to hide icons and picks the one that works on your Mac at launch:

| Method | macOS | How |
|---|---|---|
| **Direct** | 27.0–27.3 | The private feature behind Assessment Mode (`MBAssessmentModeAssertion` from `MenuBarClientCore.framework`): MenuHide passes a list of allowed apps and macOS hides all others. Instant. |
| **Menu Bar Settings** | 27.4 and later | macOS 27.4 refuses that request from apps without Apple's entitlement. MenuHide then switches apps off the way *System Settings → Menu Bar → Allow in the Menu Bar* does: it sets `isAllowed` in Control Center's list of tracked apps (`group.com.apple.controlcenter.plist`) and restarts `MenuBarAgent`, which reads the list at launch. The icons blink once. |

The Menu Bar Settings method needs access to that one file. macOS protects it, so on first launch MenuHide asks you to select it in an open panel; the choice is kept as a security-scoped bookmark. MenuHide only ever switches back on what it switched off itself, and switches everything back on when you quit it.

Icon positions are read through the Accessibility API (`AXExtrasMenuBar`).

## Limitations

- Uses **private Apple behavior**. A macOS update may change it; MenuHide then reports the problem instead of crashing.
- Hiding works per **app**, not per icon. If an app has several icons, the leftmost one decides.
- With the Menu Bar Settings method (macOS 27.4), every change restarts the menu bar's icons, so Hidden opens on click instead of hover and collapses after at least 10 seconds. Apps that System Settings doesn't list can't be hidden this way.
- With the Direct method, clicking the clock does not open Notification Center while anything is hidden, and Now Playing as well as the microphone/camera indicators are hidden.
- Apple's own items (clock, Wi-Fi, battery …) always stay visible. Hide those in *System Settings → Menu Bar*.

## License

MIT
