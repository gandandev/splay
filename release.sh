#!/usr/bin/env bash
# Publishes the version in build.sh as a GitHub release. Every running Splay installs it within hours.
set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(awk '/CFBundleShortVersionString/ { getline; gsub(/[^0-9.]/, ""); print; exit }' build.sh)
NOTES=$(awk -v heading="## ${VERSION}" '$0 == heading { on = 1; next } /^## / { on = 0 } on' CHANGELOG.md)

[[ -n "$NOTES" ]] || { echo "CHANGELOG.md has no section for ${VERSION}."; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first."; exit 1; }
git fetch --quiet origin main
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "Push to main first."; exit 1; }
if gh release view "v${VERSION}" >/dev/null 2>&1; then echo "v${VERSION} is already out. Raise the version in build.sh."; exit 1; fi

./build.sh --release
gh release create "v${VERSION}" build/Splay.zip --target "$(git rev-parse HEAD)" --title "Splay ${VERSION}" --notes "$NOTES"
