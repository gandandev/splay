# Splay

A native macOS screenshot stack overlay built with AppKit, Liquid Glass, and Metal.

## What it does

- Watches macOS's configured screenshot folder (`~/Downloads` by default) and stacks new screenshots and recordings in the bottom-right corner instead of replacing the previous thumbnail.
- Click a stacked pile to fan it out into a Liquid Glass shelf, or click a shot to open Quick Look.
- Drag left or up to drop one shot or the entire pile into another app (automatically clears dropped items).
- Drag right with the mouse or swipe right with two fingers to dismiss.
- Hover a shot for Liquid Glass Copy, Show in Finder, and Move to Trash buttons. Move to Trash crumples the screenshot in 3D Metal and tosses it into the macOS Trash icon rising from below.
- Runs silently in the background with no menu bar icon.

## Requirements

- macOS 27 (Apple Silicon)
- Xcode / Swift 6 toolchain

## Build & Install

```bash
./build.sh
```

Compiles `Splay`, installs `/Applications/Splay.app`, signs with your local Apple Development certificate if available, and starts it via LaunchAgent.
