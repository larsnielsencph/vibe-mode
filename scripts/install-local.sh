#!/bin/sh
# Usage from the project root: ./scripts/install-local.sh
set -eu
ROOT="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DEST=/Applications/VibeMode.app
DATA="$ROOT/build/Install"

check_idle() {
  if /usr/bin/pgrep -x VibeMode >/dev/null; then
    echo "Vælg Normal i den kørende VibeMode, kontrollér dvale, og afslut appen før opdateringen." >&2
    exit 1
  elif [ "$?" -ne 1 ]; then
    echo "Kunne ikke kontrollere om VibeMode kører." >&2
    exit 1
  fi
  if [ -e /private/var/db/dk.lars.vibemode.active ]; then
    echo "Start den installerede VibeMode og gendan dvale før opdateringen." >&2
    exit 1
  fi
}

check_idle
xcodebuild -project VibeMode.xcodeproj -scheme VibeMode -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DATA" -quiet build
APP="$DATA/Build/Products/Release/VibeMode.app"
codesign --verify --strict "$APP"
test "$(lipo -archs "$APP/Contents/MacOS/VibeMode")" = arm64

# Keep the old bundle until the new copy is ready on the destination volume.
stage=$(mktemp -d /Applications/.vibemode.XXXXXXXX)
ditto "$APP" "$stage/VibeMode.app"
codesign --verify --strict "$stage/VibeMode.app"
check_idle
if [ -e "$DEST" ]; then
  test "$(plutil -extract CFBundleIdentifier raw "$DEST/Contents/Info.plist")" = dk.lars.vibemode
  mv "$DEST" "$stage/previous.app"
fi
if ! mv "$stage/VibeMode.app" "$DEST"; then
  if [ -d "$stage/previous.app" ]; then mv "$stage/previous.app" "$DEST"; fi
  exit 1
fi
if [ -d "$stage/previous.app" ]; then
  echo "Den forrige version ligger i $stage/previous.app"
else
  rmdir "$stage"
fi
open "$DEST"
echo "VibeMode er klar i menulinjen."
