# Changelog

## 2.15

- Added a **Stay on Screen** setting (5s, 10s, 15s, 30s, 1m, Until Dismissed, or a custom duration in seconds) in the shelf gear menu, shot right-click menu, menu bar menu, and Dock menu. Changes apply immediately to any stack on screen.
- Clicking the menu bar icon now opens the menu directly with **Show Last Stack** / **Hide Stack**, all quick settings, **Settings…**, and **Quit Splay**.
- Added a native **Splay Settings** window (with a visual corner picker, live duration slider and seconds input, and Dock / menu bar toggles). Clicking the Dock icon opens it directly, and opening `Splay.app` with no stack to restore or choosing **Custom…** / **Settings…** opens it as well.

## 2.14

- Fixed screenshots being missed when macOS writes the `kMDItemIsScreenCapture` metadata slightly after the file finishes saving. The watcher now waits up to 5 seconds for that metadata while still skipping quarantined downloads and AirDrop files right away.

## 2.13

- Ignore downloaded and AirDropped files (such as `Screenshot ...` images or `Screen Recording ...` videos) when watching the screenshot folder. Images now require macOS's `kMDItemIsScreenCapture` metadata, checked once the file finishes writing, and quarantined files are skipped.
- Added localized screen recording prefixes for additional languages and support for a custom `com.apple.screencapture` `name` prefix on recordings.

## 2.12

- Added settings: a gear on the open shelf, and **Settings** in the right-click menu of any shot. Opening Splay with nothing to bring back also shows them.
- The stack can sit in any corner of the screen. A stack that is out moves there right away. On the left side it is dismissed to the left. The top right corner is by proledxdr.
- Splay can show an icon in the Dock or the menu bar. Clicking it brings back the last stack. Both are off by default. The Dock icon is by proledxdr.
- `build.sh` works with only the command line tools installed, without the full Xcode. By proledxdr.
- The handle at the top left of the open shelf is now a small pile of the actual shots instead of an icon. Pointing at it opens the pile and pulls every shot slightly toward it, to show that dragging it takes them all.
- Clicking that pile folds the shelf back into the corner.

## 2.11

- Splay now keeps itself up to date. It downloads new versions from GitHub Releases in the background and restarts as the new one while nobody is using the Mac and nothing is on screen. The last stack and any shot taken during the restart carry over.
- Only builds signed with Splay's own certificate are installed. Anything else is thrown away and the current version stays.
- Added `release.sh`, which publishes the version in `build.sh` as a universal build.

## 2.9

- Added a custom Liquid Glass app icon (`AppIcon.icns`) and README logo.
- Lowered the minimum deployment target from macOS 27.0 to macOS 26.0+ and built for the host architecture automatically, with a safe SF Symbol fallback for Finder on macOS 26.
- Fixed default screenshot folder detection: when macOS has no custom `com.apple.screencapture` location configured, Splay now watches `~/Desktop` (macOS's true default) instead of skipping it.
- Fixed hover button tint and confirmation state getting stuck after removing a single shot from an expanded shelf, and prevented the peeking Trash bin from jumping sideways between columns.
- Added a single-instance launch guard and reopened-app restore for the last dismissed stack (still with zero menu bar icon).
- Improved screen recording write-completion checks and added localized screenshot filename fallbacks across additional languages.

## 2.8

- Renamed the app from ShotStack to Splay.
- The Trash now rises smoothly directly beneath the shot (no overshoot) from below the bottom edge of the screen, stops above the Dock, and drops back down when it is done.
- Hovering the Trash action button peeks the Mac Trash icon up slightly from the bottom edge of the screen before you click.
- Trashed shots leave with a quicker flick and tumble end over end, showing both the picture and the white back.
- The Trash dips down cleanly once each time a shot lands in it without oscillating. Shots in a pile are spaced out, so each one gets its own catch dip.

## 2.7

- Move to Trash now tosses the crumpled shot into the screen. It gets smaller as it flies away and lands in the Mac's own Trash.
- The Trash pops up to the left of the stack, gives a little when it catches a shot, then leaves. The paper stays visible through its frosted front.
- A pile goes in one shot after another.
- Paper no longer falls past the Dock.

## 2.6

- Crumpled shots now end up at a steady size, a little over half of the original, whatever their shape. Corners tuck in, so nothing sticks out, and the picture stays readable.
- The crumple starts gently instead of buckling at once.
- White paper keeps soft, light shadows. Dark shots get a slight gloss and no longer show white cracks.
- Folded corners no longer have a thin dark line around them.
- A single shot falls straight down or a little to the left, away from the edge of the screen.

## 2.5

- Move to Trash now crumples the shot like real paper: it buckles into creases, corners curl to show the white back, and every toss is different. A pile fans out as it falls.
- Trashed paper falls past the Dock and off the real bottom of the screen. It used to be cut off above the Dock.
- A new shot no longer cuts off paper that is still falling.
- Removed all haptic feedback.

## 2.4

- Dragging right with the mouse now slides the stack away, like a two-finger swipe. The files stay where they are. Dragging in any other direction still takes them into other apps.
- The stack leaves along a slight arc, leaning a little, whether you drag it, swipe it or let it time out.
- Pulling left slows down smoothly, and letting go there springs the stack back.
- Dropping dragged shots onto another app now clears them from the stack automatically (fading out cleanly while keeping Show Last Stack available).
- Fixed icon jitter when the hover action pill or count chip scales in by using GPU layer scaling instead of per-frame subview resizing.
- Upgraded the hover actions to three individual Liquid Glass buttons (`NSGlassEffectContainerView`) with crisp scale-down press feedback and a faster, bouncier pop-in spring.
- Copy and Show in Finder now shrink the acted-on shot(s) smoothly to scale 0; Move to Trash folds and crumples the screenshot naturally along 3D paper creases before tossing it upward and off the bottom edge.
- Fixed the outline countdown rewinding from the previous progress before starting on a new screenshot, and added distinct post-click haptic confirmation for Copy, Finder and Trash.
- Removed the menu bar status icon so ShotStack runs silently in the background.

## 2.3

- Hovering a shot or pile now shows Copy, Show in Finder and Move to Trash above it, so the picture stays clear. On a pile they act on every shot, on the shelf only on the shot under the pointer.
- Removed the drop dock. The stack stays in place while you drag.

## 2.2

- Dragging shots now raises the stack and opens a dock under it. Drop on it to copy, show in Finder or move to Trash. It takes whatever you are dragging: one shot or the whole pile.
- Copying shows a checkmark and keeps the stack open. Showing in Finder closes the stack.
- Removed the buttons that appeared over a shot on hover. The same actions are still in the right-click menu.
- A bouncier pop when shots appear.
- A shot that arrives during a drag is no longer treated as part of it.

## 2.1

- New shots pop up from the bottom edge.
- The countdown is now the outline of the front shot, or of the shelf when it is open. It fills clockwise from the top center.
- Removed the countdown ring and its close button. Swipe right to dismiss.
- Swiping takes a shorter push, accepts a diagonal, and keeps going after the stack slides out from under the pointer.

## 2.0

- Rebuilt the stack with native Liquid Glass. Each shot keeps its own shape.
- Two or more shots form a pile with a count. Click it to open the shelf, or drag it to take every shot.
- Click a shot to see it in Quick Look. Hover for Copy, Open and Move to Trash.
- Swipe right with two fingers to dismiss.
- The countdown ring fills up, pauses while you hover or drag, and becomes a close button under the pointer.
- A stack that is leaving on its own can be caught with the pointer.
- Right-click for Copy, Open, Show in Finder and Move to Trash.
- Recent Shots shows thumbnails. Shots moved or deleted elsewhere leave the stack.
- Copy keeps the original PNG, and adds the file for apps that prefer one.
- Quit now stays quit. Before, the app started again right away.
- Requires macOS 27.

## 1.0

- First version.
