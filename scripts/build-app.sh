#!/bin/zsh
# Builds "Dynamic Island.app" (release) into ./dist.
#
#   scripts/build-app.sh             build dist/Dynamic Island.app
#   scripts/build-app.sh --install   ...and copy it to ~/Applications, then launch it
#
# Signing: ad-hoc by default. macOS ties Accessibility / Automation approval to
# the signature, and an ad-hoc signature changes on every build, so after a
# rebuild you may have to re-approve. To avoid that, run once
# scripts/make-signing-identity.sh (picked up automatically), or pass
# SIGN_IDENTITY="Your Certificate Name".
set -euo pipefail
cd "${0:A:h}/.."

APP_NAME="Dynamic Island"
EXEC="DynamicIsland"
VERSION="1.0.0"
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
IDENTITY="${SIGN_IDENTITY:--}"
KEYCHAIN_ARGS=()
# Stable local identity (scripts/make-signing-identity.sh) → approvals survive rebuilds.
LOCAL_KC="$HOME/Library/Keychains/dynamicisland-signing.keychain-db"
LOCAL_PW="$HOME/Library/Application Support/DynamicIslandSigning/pass"
if [[ "$IDENTITY" == "-" && -f "$LOCAL_KC" && -f "$LOCAL_PW" ]]; then
    security unlock-keychain -p "$(cat "$LOCAL_PW")" "$LOCAL_KC"
    IDENTITY="Dynamic Island Local Signing"
    KEYCHAIN_ARGS=(--keychain "$LOCAL_KC")
fi
DIST="dist"
APP="$DIST/$APP_NAME.app"

echo "› Building release binary"
swift build -c release --arch arm64      # set -e: a failed build stops here (never ships an old binary)
BIN=".build/arm64-apple-macosx/release/$EXEC"
[[ -x "$BIN" ]] || BIN=".build/release/$EXEC"
[[ -x "$BIN" ]] || { echo "Build failed"; exit 1; }

echo "› Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXEC"

# Info.plist: the embedded one plus what a bundle needs.
PL="$APP/Contents/Info.plist"
cp Support/Info.plist "$PL"
pb() { /usr/libexec/PlistBuddy -c "$1" "$PL" >/dev/null; }
pb "Add :CFBundleExecutable string $EXEC"
pb "Add :CFBundleDisplayName string $APP_NAME"
pb "Add :CFBundlePackageType string APPL"
pb "Add :CFBundleIconFile string AppIcon"
pb "Add :CFBundleShortVersionString string $VERSION"
pb "Add :CFBundleVersion string $BUILD"
pb "Add :LSMinimumSystemVersion string 14.0"
pb "Add :NSHighResolutionCapable bool true"
pb "Add :LSApplicationCategoryType string public.app-category.utilities"

# Icon
TMP=$(mktemp -d)
swift scripts/make-icon.swift "$TMP/AppIcon.iconset" >/dev/null
iconutil -c icns "$TMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$TMP"

# Now Playing helper (mediaremote-adapter, BSD-3) + notices
mkdir -p "$APP/Contents/Resources/MediaRemoteAdapter"
cp -R Vendor/MediaRemoteAdapter/MediaRemoteAdapter.framework Vendor/MediaRemoteAdapter/mediaremote-adapter.pl \
      Vendor/MediaRemoteAdapter/LICENSE "$APP/Contents/Resources/MediaRemoteAdapter/"
cp THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"

echo "› Signing ($([[ $IDENTITY == - ]] && echo ad-hoc || echo $IDENTITY))"
codesign --force "${KEYCHAIN_ARGS[@]}" --sign "$IDENTITY" "$APP/Contents/Resources/MediaRemoteAdapter/MediaRemoteAdapter.framework"
if [[ "$IDENTITY" == "-" ]]; then
    # Ad-hoc: by default macOS identifies the app by this build's hash, so every
    # rebuild loses Calendar / Accessibility approval. Pin the identity to the
    # bundle ID instead, so one approval survives rebuilds.
    codesign --force --sign - --identifier local.dynamicisland \
        -r='designated => identifier "local.dynamicisland"' "$APP"
else
    codesign --force "${KEYCHAIN_ARGS[@]}" --sign "$IDENTITY" --identifier local.dynamicisland "$APP"
fi
codesign --verify --strict "$APP"

echo "✓ $APP ($VERSION, build $BUILD)"

if [[ "${1:-}" == "--install" ]]; then
    # Launchable copy lives in the project, next to Sources/ and scripts/:
    #   Launchable/Dynamic Island.app   (double-click to start)
    DEST="$PWD/Launchable"
    mkdir -p "$DEST"
    # Quit a running copy first (it exits cleanly on SIGTERM).
    pkill -TERM -f "$APP_NAME.app/Contents/MacOS/$EXEC" 2>/dev/null && sleep 1 || true
    rm -rf "$DEST/$APP_NAME.app"
    cp -R "$APP" "$DEST/"
    # One copy only: drop the older ~/Applications install if it is ours.
    OLD="$HOME/Applications/$APP_NAME.app"
    if [[ -d "$OLD" ]] && [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$OLD/Contents/Info.plist" 2>/dev/null)" == "local.dynamicisland" ]]; then
        rm -rf "$OLD"
    fi
    echo "✓ Installed to $DEST/$APP_NAME.app"
    open "$DEST/$APP_NAME.app"
fi
