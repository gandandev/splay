#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Splay"
APP_BUNDLE="/Applications/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS="${CONTENTS}/MacOS"
PLIST_PATH="$HOME/Library/LaunchAgents/com.supersquare.splay.plist"

ARCH="$(uname -m)"
echo "Compiling ${APP_NAME} (${ARCH}, macOS 26.0+)..."
mkdir -p "${ROOT}/build"
xcrun swiftc \
  -O \
  -target "${ARCH}-apple-macosx26.0" \
  -swift-version 6 \
  -default-isolation MainActor \
  -warnings-as-errors \
  -module-name "${APP_NAME}" \
  "${ROOT}"/Sources/*.swift \
  -o "${ROOT}/build/${APP_NAME}"

echo "Packaging ${APP_BUNDLE}..."
UID_NUM=$(id -u)
launchctl bootout "gui/${UID_NUM}/com.supersquare.splay" 2>/dev/null || true
pkill -x "${APP_NAME}" 2>/dev/null || true
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS}" "${CONTENTS}/Resources"
cp "${ROOT}/build/${APP_NAME}" "${MACOS}/${APP_NAME}"
if [[ -d "${ROOT}/Assets/AppIcon.icon" ]] && xcrun --find actool >/dev/null 2>&1; then
  ICON_TMP="$(mktemp -d)"
  xcrun actool "${ROOT}/Assets/AppIcon.icon" \
    --compile "${CONTENTS}/Resources" \
    --platform macosx \
    --target-device mac \
    --minimum-deployment-target 26.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "${ICON_TMP}/partial.plist" \
    --errors --warnings --output-format human-readable-text
  rm -rf "${ICON_TMP}"
elif [[ -f "${ROOT}/Assets/AppIcon.icns" ]]; then
  # actool only comes with the full Xcode, not with the command line tools.
  cp "${ROOT}/Assets/AppIcon.icns" "${CONTENTS}/Resources/AppIcon.icns"
fi
if [[ -d "${ROOT}/Assets/Sounds" ]]; then
  mkdir -p "${CONTENTS}/Resources/Sounds"
  cp "${ROOT}"/Assets/Sounds/*.caf "${CONTENTS}/Resources/Sounds/"
fi

cat > "${CONTENTS}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>Splay</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIconName</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.supersquare.splay</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Splay</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>2.10</string>
  <key>CFBundleVersion</key>
  <string>12</string>
  <key>LSMinimumSystemVersion</key>
  <string>26.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

# A real identity keeps the Downloads permission across rebuilds; ad hoc signing would reset it.
IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')
codesign --force --sign "${IDENTITY:--}" "${APP_BUNDLE}"

echo "Installing LaunchAgent..."
mkdir -p "$(dirname "${PLIST_PATH}")"
cat > "${PLIST_PATH}" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.supersquare.splay</string>
  <key>ProgramArguments</key>
  <array>
    <string>${MACOS}/${APP_NAME}</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <dict>
    <key>SuccessfulExit</key>
    <false/>
  </dict>
  <key>ProcessType</key>
  <string>Interactive</string>
</dict>
</plist>
EOF

# bootout finishes in the background, so the old job may linger for a moment.
for _ in {1..50}; do
  launchctl print "gui/${UID_NUM}/com.supersquare.splay" >/dev/null 2>&1 || break
  sleep 0.1
done
launchctl bootstrap "gui/${UID_NUM}" "${PLIST_PATH}"
echo "Built and started ${APP_NAME}."
