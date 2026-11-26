#!/bin/bash
#
# build.sh - Release-build MiniStats for arm64 and x86_64, assemble per-arch
# MiniStats_{arch}.app bundles and compressed
# MiniStats_{arch}_{version}.dmg disk images ready for distribution.
#
set -euo pipefail

cd "$(dirname "$0")"

# Target architectures; override with: ARCHS="arm64" ./build.sh
if [[ -n "${ARCHS:-}" ]]; then
    read -r -a TARGET_ARCHS <<< "$ARCHS"
else
    TARGET_ARCHS=(arm64 x86_64)
fi

# Version metadata stamped into every bundle's Info.plist; CI overrides both
# values from the release tag and workflow run number.
MARKETING_VERSION="${MARKETING_VERSION:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
echo "==> Version: $MARKETING_VERSION (build $BUILD_NUMBER)"

# Drop the legacy unsuffixed bundle and stale disk images so only the
# current per-arch products remain in build/.
rm -rf build/MiniStats.app
rm -f build/MiniStats_*.img build/MiniStats_*.dmg

# Regenerate the multi-size AppIcon.icns from the Swift renderer.
scripts/make_icon.sh

for ARCH in "${TARGET_ARCHS[@]}"; do
    echo "==> Building release binary for $ARCH"
    swift build -c release --arch "$ARCH"

    BIN_PATH="$(swift build -c release --arch "$ARCH" --show-bin-path)"
    APP_DIR="build/MiniStats_${ARCH}.app"
    DMG_PATH="build/MiniStats_${ARCH}_${MARKETING_VERSION}.dmg"
    STAGE_DIR="build/dmgstage_${ARCH}"

    rm -rf "$APP_DIR" "$DMG_PATH" "$STAGE_DIR"
    mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

    cp -f "$BIN_PATH/MiniStats" "$APP_DIR/Contents/MacOS/MiniStats"
    cp -f Resources/Info.plist "$APP_DIR/Contents/Info.plist"
    cp -f Resources/AppIcon.icns "$APP_DIR/Contents/Resources/AppIcon.icns"

    # Stamp the resolved version onto the bundle copy only; the source
    # Info.plist keeps its repository defaults untouched.
    plutil -replace CFBundleShortVersionString \
        -string "$MARKETING_VERSION" "$APP_DIR/Contents/Info.plist"
    plutil -replace CFBundleVersion \
        -string "$BUILD_NUMBER" "$APP_DIR/Contents/Info.plist"

    codesign --force --sign - "$APP_DIR" >/dev/null 2>&1 || true

    # Stage a drag-to-Applications layout, then wrap it in a compressed
    # disk image named after the architecture and marketing version.
    mkdir -p "$STAGE_DIR"
    cp -R "$APP_DIR" "$STAGE_DIR/"
    ln -s /Applications "$STAGE_DIR/Applications"

    hdiutil create -fs HFS+ -format UDZO \
        -volname "MiniStats $ARCH" \
        -srcfolder "$STAGE_DIR" \
        "$DMG_PATH" >/dev/null
    rm -rf "$STAGE_DIR"

    echo "Built: $APP_DIR"
    echo "Image: $DMG_PATH"
done

echo "Run with: open build/MiniStats_$(uname -m).app"
