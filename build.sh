#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Splay"
APP_BUNDLE="/Applications/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS="${CONTENTS}/MacOS"
PLIST_PATH="$HOME/Library/LaunchAgents/com.supersquare.splay.plist"

echo "Compiling ${APP_NAME}..."
mkdir -p "${ROOT}/build"
xcrun swiftc \
  -O \
  -target arm64-apple-macosx27.0 \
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
mkdir -p "${MACOS}"
cp "${ROOT}/build/${APP_NAME}" "${MACOS}/${APP_NAME}"

cat > "${CONTENTS}/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>Splay</string>
  <key>CFBundleIdentifier</key>
  <string>com.supersquare.splay</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Splay</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>2.8</string>
  <key>CFBundleVersion</key>
  <string>10</string>
  <key>LSMinimumSystemVersion</key>
  <string>27.0</string>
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
