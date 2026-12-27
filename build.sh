#!/usr/bin/env bash
set -euo pipefail

# ./build.sh            builds for this Mac, installs to /Applications and starts it
# ./build.sh --release  only builds build/Splay.zip for every Mac, for release.sh
RELEASE=false
[[ "${1:-}" == "--release" ]] && RELEASE=true

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Splay"
INSTALLED="/Applications/${APP_NAME}.app"
APP_BUNDLE="${ROOT}/build/${APP_NAME}.app"
CONTENTS="${APP_BUNDLE}/Contents"
MACOS="${CONTENTS}/MacOS"
PLIST_PATH="$HOME/Library/LaunchAgents/com.supersquare.splay.plist"

ARCHS=("$(uname -m)")
$RELEASE && ARCHS=(arm64 x86_64)
echo "Compiling ${APP_NAME} (${ARCHS[*]}, macOS 26.0+)..."
mkdir -p "${ROOT}/build"
JOBS=()
for ARCH in "${ARCHS[@]}"; do
  xcrun swiftc \
    -O \
    -target "${ARCH}-apple-macosx26.0" \
    -swift-version 6 \
    -default-isolation MainActor \
    -warnings-as-errors \
    -module-name "${APP_NAME}" \
    "${ROOT}"/Sources/*.swift \
    -o "${ROOT}/build/${APP_NAME}-${ARCH}" &
  JOBS+=($!)
done
for JOB in "${JOBS[@]}"; do wait "$JOB"; done

echo "Packaging ${APP_NAME}.app..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS}" "${CONTENTS}/Resources"
lipo -create "${ARCHS[@]/#/${ROOT}/build/${APP_NAME}-}" -output "${MACOS}/${APP_NAME}"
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
  <string>2.14</string>
  <key>CFBundleVersion</key>
  <string>16</string>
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
# Releases need Splay's own certificate, because the updater accepts nothing else. Its keychain exists only on the
# maintainer's Mac and has to be backed up: without it, installed copies can never be updated again.
SIGNING_KEYCHAIN="$HOME/Library/Application Support/Splay Signing/splay.keychain-db"
if [[ -f "${SIGNING_KEYCHAIN}" ]]; then
  security unlock-keychain -p splay "${SIGNING_KEYCHAIN}"
  codesign --force --sign "Splay" --keychain "${SIGNING_KEYCHAIN}" "${APP_BUNDLE}"
elif $RELEASE; then
  echo "A release needs ${SIGNING_KEYCHAIN}."
  exit 1
else
  IDENTITY=$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')
  codesign --force --sign "${IDENTITY:--}" "${APP_BUNDLE}"
fi

if $RELEASE; then
  rm -f "${ROOT}/build/${APP_NAME}.zip"
  ditto -c -k --norsrc --keepParent "${APP_BUNDLE}" "${ROOT}/build/${APP_NAME}.zip"
  # A second copy lying around would show up in Spotlight.
  rm -rf "${APP_BUNDLE}"
  echo "Built build/${APP_NAME}.zip."
  exit 0
fi

echo "Installing ${INSTALLED}..."
UID_NUM=$(id -u)
launchctl bootout "gui/${UID_NUM}/com.supersquare.splay" 2>/dev/null || true
pkill -x "${APP_NAME}" 2>/dev/null || true
rm -rf "${INSTALLED}"
mv "${APP_BUNDLE}" "${INSTALLED}"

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
    <string>${INSTALLED}/Contents/MacOS/${APP_NAME}</string>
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
