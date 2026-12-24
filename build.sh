#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="ShotStack"
APP_BUNDLE="/Applications/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS="${CONTENTS}/MacOS"
PLIST_PATH="$HOME/Library/LaunchAgents/com.gandan.shotstack.plist"

echo "Compiling ${APP_NAME}..."
mkdir -p "${ROOT}/build"
swiftc \
  -O \
  -framework AppKit \
  -framework QuartzCore \
  -framework AVFoundation \
  -framework CoreMedia \
  -framework ImageIO \
  "${ROOT}/Sources/ShotItem.swift" \
  "${ROOT}/Sources/DownloadsWatcher.swift" \
  "${ROOT}/Sources/ProgressRingView.swift" \
  "${ROOT}/Sources/ShotCardView.swift" \
  "${ROOT}/Sources/StackOverlayController.swift" \
  "${ROOT}/Sources/AppDelegate.swift" \
  "${ROOT}/Sources/main.swift" \
  -o "${ROOT}/build/${APP_NAME}"

echo "Packaging ${APP_BUNDLE}..."
pkill -x "${APP_NAME}" 2>/dev/null || true
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS}"
cp "${ROOT}/build/${APP_NAME}" "${MACOS}/${APP_NAME}"
chmod +x "${MACOS}/${APP_NAME}"

cat > "${CONTENTS}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>ShotStack</string>
  <key>CFBundleIdentifier</key>
  <string>com.gandan.shotstack</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>ShotStack</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

codesign --force --deep --sign - "${APP_BUNDLE}"

echo "Installing LaunchAgent..."
cat > "${PLIST_PATH}" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.gandan.shotstack</string>
  <key>ProgramArguments</key>
  <array>
    <string>${MACOS}/${APP_NAME}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>ProcessType</key>
  <string>Interactive</string>
</dict>
</plist>
EOF

UID_NUM=$(id -u)
launchctl bootout "gui/${UID_NUM}" "${PLIST_PATH}" 2>/dev/null || true
launchctl bootstrap "gui/${UID_NUM}" "${PLIST_PATH}"
echo "Built and started ${APP_NAME}!"
