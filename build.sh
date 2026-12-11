#!/bin/bash
# Builds build/AntigravityBar.app (universal: Apple Silicon + Intel). Needs only Xcode Command Line Tools.
#   ./build.sh            universal build
#   ./build.sh --native   faster, this Mac's architecture only
set -euo pipefail
cd "$(dirname "$0")"
APP=build/AntigravityBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
mkdir -p "$APP/Contents/Resources/scripts" && cp scripts/hook.sh "$APP/Contents/Resources/scripts/"
SOURCES=$(find Sources -name '*.swift' | sort)
FRAMEWORKS="-framework AppKit -framework CoreAudio -framework AudioToolbox -framework IOKit -framework CoreWLAN -framework EventKit -framework SwiftUI"
ARCHS="arm64 x86_64"
[ "${1:-}" = "--native" ] && ARCHS="$(uname -m)"
BINS=()
for arch in $ARCHS; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos12.0" $FRAMEWORKS $SOURCES -o "build/obj/AntigravityBar-$arch"
  BINS+=("build/obj/AntigravityBar-$arch")
done
lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/AntigravityBar"
# Now-playing helper (runs inside /usr/bin/perl; see Helper/NowPlayingAdapter.m)
ADAPTER_ARCHS=""; for arch in $ARCHS; do ADAPTER_ARCHS="$ADAPTER_ARCHS -arch $arch"; done
clang -dynamiclib -fobjc-arc -O2 $ADAPTER_ARCHS -mmacosx-version-min=12.0 -framework Foundation \
  Helper/NowPlayingAdapter.m -o "$APP/Contents/Resources/NowPlayingAdapter.dylib"
cp Helper/nowplaying.pl "$APP/Contents/Resources/"
strip -x "$APP/Contents/MacOS/AntigravityBar" "$APP/Contents/Resources/NowPlayingAdapter.dylib" 2>/dev/null || true
codesign --force --sign - "$APP/Contents/Resources/NowPlayingAdapter.dylib" >/dev/null 2>&1 || true
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "Built $APP ($ARCHS)"
