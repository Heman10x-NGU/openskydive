#!/bin/sh
# Package app/build/OpenSkydive.app + /Applications symlink into app/build/OpenSkydive.dmg.
set -eu
cd "$(dirname "$0")/.."

OUT="build"
APP="$OUT/OpenSkydive.app"
DMG="$OUT/OpenSkydive.dmg"

if [ ! -d "$APP" ]; then
  echo "error: $APP not found. Build the app first (e.g. make app or app/scripts/bundle.sh)." >&2
  exit 1
fi

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/openskydive-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT INT TERM

echo "==> Staging OpenSkydive.app + /Applications symlink"
cp -R "$APP" "$STAGE/OpenSkydive.app"
ln -s /Applications "$STAGE/Applications"

rm -f "$DMG"
echo "==> Creating $DMG"
hdiutil create -volname "OpenSkydive" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
echo "==> done: app/$DMG ($(du -h "$DMG" | awk '{print $1}'))"
