#!/bin/sh
# Build OpenSkydive.app and FixtureApp.app into app/build/.
#
#   scripts/bundle.sh                          release build (auto-uses "OpenSkydive Dev" cert if present, else ad-hoc)
#   OPENSKYDIVE_CONFIG=debug scripts/bundle.sh debug build (faster, smaller disk use)
#   OPENSKYDIVE_SIGN_ID="OpenSkydive Dev" scripts/bundle.sh
#                                              sign with persistent self-signed cert (no --timestamp)
#   OPENSKYDIVE_SIGN_ID="Developer ID Application: Name (TEAMID)" scripts/bundle.sh
#                                              Developer ID signature with hardened runtime
#                                              and a secure timestamp (ready to notarize)
#   OPENSKYDIVE_SIGN_ID="-" scripts/bundle.sh  force ad-hoc signature
#
# Notarization is a separate, manual step (xcrun notarytool); this script never
# uploads anything.
set -eu
cd "$(dirname "$0")/.."

# macOS 27.2 Command Line Tools ship a SwiftUI SDK that references SwiftUIMacros
# (@State) without shipping the SwiftUIMacros compiler plugin. Fall back to
# MacOSX26.5.sdk when the active toolchain lacks SwiftUIMacros.
if [ -z "${SDKROOT:-}" ]; then
  ACTIVE_SDK="$(xcrun --show-sdk-path 2>/dev/null || true)"
  DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
  if [ -n "$ACTIVE_SDK" ] \
    && [ ! -e "$DEV_DIR/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib" ] \
    && [ ! -e "$DEV_DIR/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/SwiftUIMacros" ] \
    && grep -q 'StateMacro' "$ACTIVE_SDK/System/Library/Frameworks/SwiftUICore.framework/Versions/A/Modules/SwiftUICore.swiftmodule/"*.swiftinterface 2>/dev/null \
    && [ -d /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk ]; then
    export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
    echo "==> Using SDKROOT=$SDKROOT (active CLT SDK lacks SwiftUIMacros)"
  fi
fi

CONFIG="${OPENSKYDIVE_CONFIG:-${FREEFALL_CONFIG:-release}}"
SIGN_ID="${OPENSKYDIVE_SIGN_ID:-${FREEFALL_SIGN_ID:-}}"
OUT="build"

# Auto-pick persistent local dev cert when present so TCC permissions survive rebuilds.
if [ -z "$SIGN_ID" ]; then
  if security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"OpenSkydive Dev"'; then
    SIGN_ID="OpenSkydive Dev"
  fi
fi

use_timestamp() {
  if [ "${OPENSKYDIVE_TIMESTAMP:-}" = "1" ]; then
    return 0
  fi
  case "$1" in
    "Developer ID "*|"Apple Development"*|"Apple Distribution"*) return 0 ;;
    *) return 1 ;;
  esac
}

sign_item() {
  target="$1"
  ents="${2:-}"
  if [ -n "$SIGN_ID" ] && [ "$SIGN_ID" != "-" ]; then
    if use_timestamp "$SIGN_ID"; then
      if [ -n "$ents" ]; then
        codesign --force --options runtime --timestamp --entitlements "$ents" --sign "$SIGN_ID" "$target"
      else
        codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$target"
      fi
    else
      if [ -n "$ents" ]; then
        codesign --force --options runtime --entitlements "$ents" --sign "$SIGN_ID" "$target"
      else
        codesign --force --options runtime --sign "$SIGN_ID" "$target"
      fi
    fi
  else
    if [ -n "$ents" ]; then
      codesign --force --options runtime --entitlements "$ents" --sign - "$target"
    else
      codesign --force --options runtime --sign - "$target"
    fi
  fi
}

echo "==> swift build -c $CONFIG (FreefallApp, FixtureApp, freefall-client)"
swift build -c "$CONFIG" --product FreefallApp
swift build -c "$CONFIG" --product FixtureApp
swift build -c "$CONFIG" --product freefall-client
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

make_app() {
  name="$1"; exe="$2"; plist="$3"; ents="$4"; icon="${5:-}"
  app="$OUT/$name.app"
  rm -rf "$app"
  mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
  cp "$BIN/$exe" "$app/Contents/MacOS/$name"
  cp "$plist" "$app/Contents/Info.plist"
  printf 'APPL????' > "$app/Contents/PkgInfo"
  if [ -n "$icon" ]; then cp "$icon" "$app/Contents/Resources/AppIcon.icns"; fi
  sign_item "$app" "$ents"
  codesign --verify --strict "$app"
  echo "    built $app ($(codesign -dv "$app" 2>&1 | grep -E '^(Identifier|Signature|Authority)' | tr '\n' ' '))"
}

mkdir -p "$OUT"
make_app "OpenSkydive" FreefallApp Resources/OpenSkydive-Info.plist Resources/OpenSkydive.entitlements Resources/AppIcon.icns
make_app "FixtureApp" FixtureApp Resources/FixtureApp-Info.plist Resources/FixtureApp.entitlements
# Headless client next to the apps, same signature.
cp "$BIN/freefall-client" "$OUT/freefall-client"
sign_item "$OUT/freefall-client"

plutil -lint "$OUT/OpenSkydive.app/Contents/Info.plist" "$OUT/FixtureApp.app/Contents/Info.plist" >/dev/null
echo "==> done: $OUT/OpenSkydive.app $OUT/FixtureApp.app $OUT/freefall-client"
if [ -z "$SIGN_ID" ] || [ "$SIGN_ID" = "-" ]; then
  echo "    ad-hoc signed; run 'make sign-cert' for a persistent local cert or set OPENSKYDIVE_SIGN_ID"
fi
