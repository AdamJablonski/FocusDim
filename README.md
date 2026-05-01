# FocusDim

A lightweight macOS utility that dims everything on screen **except** the currently focused window — helping you concentrate without distractions.

## Features

- **Live tracking** — updates at ~20fps as you switch windows
- **Smooth animation** — the cutout glides as you resize or move the focused window
- **Multi-monitor** — each screen gets its own overlay
- **Adjustable intensity** — 40 / 60 / 75 / 90% dimming via the menu bar
- **Toggle** — ⌘⇧D or the status bar icon
- **Zero dock presence** — lives quietly in your menu bar

---

## Requirements

- macOS 12 Monterey or later
- Xcode Command Line Tools (`xcode-select --install`)

---

## Build & Run

```bash
chmod +x build.sh
./build.sh
open build/FocusDim.app
```

**First launch:** macOS will prompt for Accessibility permission.  
Go to **System Settings → Privacy & Security → Accessibility** and toggle FocusDim on.

---

## How It Works

FocusDim creates borderless, click-through `NSWindow` overlays on every screen.  
Every 50 ms it uses the **Accessibility API** (`AXUIElement`) to read the position  
and size of the frontmost application's focused window, then draws an even-odd  
filled `CGPath` that punches a transparent hole exactly over that window.

---

## Keyboard Shortcut

FocusDim registers a **system-wide global hotkey** that works from any app — no need to switch focus.

| Action | Default shortcut |
|--------|------------------|
| Toggle on/off | ⌥ ⌘ D |

### Changing the shortcut

Run this command in Terminal (then relaunch FocusDim):

```bash
defaults write com.focusdim.app hotkey "opt+cmd+d"
```

**Format:** `modifier+modifier+key`  
Supported modifiers: `cmd`, `ctrl`, `shift`, `opt` (also accepted: `alt`, `option`)  
Key: any single letter or symbol (`a`–`z`, `0`–`9`, punctuation)

**Examples:**
```bash
defaults write com.focusdim.app hotkey "ctrl+cmd+d"
defaults write com.focusdim.app hotkey "cmd+shift+f"
defaults write com.focusdim.app hotkey "opt+cmd+x"
```

To reset to the default:
```bash
defaults delete com.focusdim.app hotkey
```

---

## Customizing Opacity

Click the menu bar icon → **Dim Intensity** to choose between Light (40%), Medium (60%), Strong (75%), and Max (90%).

---

## Uninstall

Drag `FocusDim.app` to the Trash, then remove it from  
**System Settings → Privacy & Security → Accessibility**.

---

## File Structure

```
FocusDim/
├── Sources/
│   ├── main.swift           # Entry point
│   ├── AppDelegate.swift    # App lifecycle, tracking, menu bar
│   └── OverlayWindow.swift  # Overlay window + dim drawing
├── Info.plist               # App bundle metadata
├── build.sh                 # Compile script
└── README.md
```

---

## License

This project has no license. It was entirely AI-generated and is released with no copyright. You are free to use, modify, and distribute it without restriction.
