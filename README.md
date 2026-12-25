# Splay

A native macOS screenshot stack overlay built with AppKit, Liquid Glass, and Metal.

Screenshots and screen recordings stack in the bottom-right corner instead of replacing the previous thumbnail. Click a pile to fan it out, click a shot for Quick Look, drag left or up to drop into another app, drag right or swipe right to dismiss, or hover for Copy, Show in Finder, and 3D paper-toss Move to Trash. Runs silently in the background with no menu bar icon.

## Requirements

- macOS 27 (Apple Silicon)
- Xcode / Swift 6 command line tools (`xcrun swiftc`)

## Install with a coding agent

Copy and paste this prompt into Claude Code, Codex, Cursor, or any coding agent on your Mac:

```text
Install Splay from https://github.com/gandandev/splay on this Mac:
1. Verify this Mac is Apple Silicon running macOS 27+ with `xcrun swiftc` available.
2. Clone https://github.com/gandandev/splay into a local folder (e.g. ~/Applications/splay-src or ~/splay) and run `./build.sh` to build, sign, install /Applications/Splay.app, and start its LaunchAgent.
3. Read the current `com.apple.screencapture` save location (expanding any leading `~` to an absolute path, defaulting to `$HOME/Downloads` if unset), write that absolute path to `location`, `location-last`, `location-screenshot`, and `location-screenrecording`, set `show-thumbnail` to `false` so macOS does not show a duplicate floating thumbnail, and restart `SystemUIServer`.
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
SHOT_DIR="$HOME/Downloads"
defaults write com.apple.screencapture location "$SHOT_DIR"
defaults write com.apple.screencapture location-last "$SHOT_DIR"
defaults write com.apple.screencapture location-screenshot "$SHOT_DIR"
defaults write com.apple.screencapture location-screenrecording "$SHOT_DIR"
defaults write com.apple.screencapture show-thumbnail -bool false
killall SystemUIServer
```

Click **Allow** once when macOS asks Splay for folder access.

## Uninstall

```bash
launchctl bootout "gui/$(id -u)/com.supersquare.splay" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/com.supersquare.splay.plist"
rm -rf /Applications/Splay.app
defaults write com.apple.screencapture show-thumbnail -bool true
killall SystemUIServer
```
