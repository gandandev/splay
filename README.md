<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Assets/logo-dark.png" />
    <img src="Assets/logo.png" width="112" height="112" alt="Splay icon" />
  </picture>
</p>

<h1 align="center">Splay</h1>

<p align="center">
  Never miss the drag window or overwrite your last shot.<br/>
  A corner stack for macOS's built-in screenshots. Zero menu bar icons.
</p>

<p align="center">
  <img src="Assets/demo.gif" width="840" alt="Splay demo" />
</p>

<p align="center">
  <a href="Assets/demo.mp4">Watch full 1080p60 video</a>
</p>

---

Keep using macOS's built-in `⌘⇧3`, `⌘⇧4`, and `⌘⇧5` shortcuts. Splay stacks screenshots and screen recordings in a [corner](#settings) of your screen with a visible countdown.

- **Stack, don't overwrite:** New shots fan behind the front card with a countdown ring.
- **Click to fan out:** Open a Liquid Glass shelf, or click any shot for Quick Look.
- **Hover actions:** Copy, Show in Finder, or crumple and toss into the Trash in 3D Metal.
- **Drag & swipe:** Drag into any app (clears on drop), or drag/swipe right to dismiss and keep. On the shelf, drag the small pile to take every shot.
- **Zero menu bar icons:** Runs silently in the background, unless you turn on a [Dock or menu bar icon](#settings). Reopen `Splay.app` to bring back the last stack.
- **Updates itself:** New versions install quietly from GitHub Releases while you are away from the Mac.

## Requirements

- macOS 26 or later (macOS Tahoe / macOS 27)
- Xcode / Swift 6 command line tools (`xcrun swiftc`)

## Install with a coding agent

Copy and paste this prompt into Claude Code, Codex, Cursor, or any coding agent on your Mac:

```text
Install Splay from https://github.com/gandandev/splay on this Mac:
1. Verify this Mac is running macOS 26+ with `xcrun swiftc` available.
2. Clone https://github.com/gandandev/splay into a local folder (e.g. ~/Applications/splay-src or ~/splay) and run `./build.sh` to build, bundle the app icon, sign, install /Applications/Splay.app, and start its LaunchAgent.
3. Read the current `com.apple.screencapture` save location (expanding any leading `~` to an absolute path, defaulting to `$HOME/Desktop` if unset), write that absolute path to `location`, `location-last`, `location-screenshot`, and `location-screenrecording`, set `show-thumbnail` to `false` so macOS does not show a duplicate floating thumbnail, and restart `SystemUIServer`.
4. Confirm `Splay` is running and remind me to click Allow once if macOS asks for screenshot folder access.
```

## Manual install

```bash
git clone https://github.com/gandandev/splay.git
cd splay
./build.sh
```

Then turn off the built-in floating thumbnail so only Splay appears (use an absolute path for your screenshot folder so macOS saves there when `show-thumbnail` is off):

```bash
SHOT_DIR="$HOME/Desktop"
defaults write com.apple.screencapture location "$SHOT_DIR"
defaults write com.apple.screencapture location-last "$SHOT_DIR"
defaults write com.apple.screencapture location-screenshot "$SHOT_DIR"
defaults write com.apple.screencapture location-screenrecording "$SHOT_DIR"
defaults write com.apple.screencapture show-thumbnail -bool false
killall SystemUIServer
```

Change `SHOT_DIR` to `"$HOME/Downloads"` (or any folder) if you save screenshots elsewhere. Click **Allow** once when macOS asks Splay for folder access.

## Settings

Click the gear on the open shelf, right-click any shot and choose **Settings**, click the menu bar icon, or click the Dock icon to open the Settings window. With nothing on screen, opening `Splay.app` also opens Settings.

- **Position:** Any corner of the screen. On the left side, drag or swipe left to dismiss.
- **Stay on Screen:** Pick how long a stack stays visible (5s, 10s, 15s, 30s, 1m, **Until Dismissed**, or any custom duration in seconds).
- **Show in Dock:** Click the icon to open Settings, or right-click it for quick settings and **Show Last Stack**.
- **Show in Menu Bar:** Click the icon for **Show Last Stack** / **Hide Stack**, quick settings, **Settings…**, and **Quit Splay**.

## Uninstall

```bash
launchctl bootout "gui/$(id -u)/com.supersquare.splay" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/com.supersquare.splay.plist"
rm -rf /Applications/Splay.app
defaults write com.apple.screencapture show-thumbnail -bool true
killall SystemUIServer
```
