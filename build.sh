#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"

APP="${APP:-FreeWheel.app}"
BUILD_DIR="build"
# Space separated, for example "arm64 x86_64". Defaults to this Mac's own.
ARCHS="${ARCHS:-$(uname -m)}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

mkdir -p "$BUILD_DIR"

echo "==> Generating icons"
swiftc -O -swift-version 5 generate_icon.swift -o "$BUILD_DIR/generate_icon"
"$BUILD_DIR/generate_icon" "$BUILD_DIR"

echo "==> Compiling FreeWheel ($ARCHS)"
pids=()
slices=()
for arch in $ARCHS; do
    swiftc -O -whole-module-optimization -swift-version 5 \
        -target "$arch-apple-macos13.0" \
        -Xlinker -dead_strip \
        -o "$BUILD_DIR/FreeWheel-$arch" \
        main.swift EventTapManager.swift TrackpadManager.swift AutoScrollManager.swift \
        SwipeRecognizer.swift Actions.swift WindowActions.swift AppSettings.swift SettingsWindow.swift &
    pids+=($!)
    slices+=("$BUILD_DIR/FreeWheel-$arch")
done
# Waiting on each in turn, so that a failed compile stops the build.
for pid in "${pids[@]}"; do wait "$pid"; done
lipo -create "${slices[@]}" -output "$BUILD_DIR/FreeWheel"
strip -x "$BUILD_DIR/FreeWheel"

echo "==> Packaging $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD_DIR/FreeWheel" "$APP/Contents/MacOS/FreeWheel"
cp Info.plist "$APP/Contents/Info.plist"
cp "$BUILD_DIR/AppIcon.icns" "$BUILD_DIR/MenuBarIcon.pdf" "$APP/Contents/Resources/"
# try.sh builds a copy under its own identity.
if [[ -n "${BUNDLE_ID:-}" ]]; then
    plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$APP/Contents/Info.plist"
    plutil -replace CFBundleName -string "$APP_NAME" "$APP/Contents/Info.plist"
    plutil -replace CFBundleDisplayName -string "$APP_NAME" "$APP/Contents/Info.plist"
fi
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> Signing"
# Stray extended attributes make codesign fail with "resource fork ... not allowed".
xattr -cr "$APP"
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --strict "$APP"

echo "==> Built $PWD/$APP ($(du -sh "$APP" | cut -f1), binary $(du -h "$APP/Contents/MacOS/FreeWheel" | cut -f1))"
