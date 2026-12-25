<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Assets/logo-dark.png" />
    <img src="Assets/logo.png" width="112" height="112" alt="Splay icon" />
  </picture>
</p>

<h1 align="center">Splay</h1>

<p align="center">
  A native macOS screenshot stack built on top of macOS's default screenshots.<br/>
  AppKit, Liquid Glass, and Metal. Zero menu bar icons.
</p>

<p align="center">
  <img src="Assets/demo.gif" width="840" alt="Splay demo" />
</p>

<p align="center">
  <a href="Assets/demo.mp4">Watch full 1080p60 video</a>
</p>

---

Splay is not another screenshot app. Keep using macOS's built-in `⌘⇧3`, `⌘⇧4`, and `⌘⇧5` shortcuts as usual. Instead of replacing your previous floating thumbnail, Splay stacks new screenshots and screen recordings cleanly in the bottom-right corner.

- **Stack instead of overwrite:** New shots pop in and fan behind the front card with a clockwise countdown outline.
- **Click to fan out:** Click a pile to open a Liquid Glass shelf, or click a shot for Quick Look.
- **Hover actions:** Hover any shot for Liquid Glass **Copy**, **Show in Finder**, and **Move to Trash** buttons.
- **3D paper toss:** Hover Trash to peek the macOS Trash bin from the bottom edge; click to physically crumple the shot in Metal and toss it in.
- **Drag & swipe:** Drag left or up to drop files straight into any app (clears on drop). Drag right or two-finger swipe right to arc-dismiss while keeping files saved.
- **Invisible by default:** Runs silently in the background with no menu bar icon cluttering your menu bar. Reopening `Splay.app` restores the last dismissed stack.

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

## Uninstall

```bash
launchctl bootout "gui/$(id -u)/com.supersquare.splay" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/com.supersquare.splay.plist"
rm -rf /Applications/Splay.app
defaults write com.apple.screencapture show-thumbnail -bool true
killall SystemUIServer
```
