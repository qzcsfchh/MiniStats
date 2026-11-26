#!/bin/bash
#
# make_icon.sh - Render the master 1024-point icon, derive every iconset size
# with sips and compile Resources/AppIcon.icns via iconutil.
#
set -euo pipefail

cd "$(dirname "$0")/.."

MASTER_PNG="build/icon_1024.png"
ICONSET="build/AppIcon.iconset"
OUTPUT_ICNS="Resources/AppIcon.icns"

mkdir -p build

echo "==> Rendering master icon"
swift scripts/IconRenderer.swift "$MASTER_PNG"
# Remove ImageIO metadata (EXIF/XMP) so the asset carries only pixel data.
swift scripts/StripPngMetadata.swift "$MASTER_PNG"

rm -rf "$ICONSET"
mkdir -p "$ICONSET"

# Emit the exact pixel sizes required by a macOS .iconset bundle.
render_size() {
    local pixels="$1"
    local name="$2"
    sips -z "$pixels" "$pixels" "$MASTER_PNG" --out "$ICONSET/$name" >/dev/null
}

render_size 16   "icon_16x16.png"
render_size 32   "icon_16x16@2x.png"
render_size 32   "icon_32x32.png"
render_size 64   "icon_32x32@2x.png"
render_size 128  "icon_128x128.png"
render_size 256  "icon_128x128@2x.png"
render_size 256  "icon_256x256.png"
render_size 512  "icon_256x256@2x.png"
render_size 512  "icon_512x512.png"
render_size 1024 "icon_512x512@2x.png"

# sips reintroduces EXIF/XMP blocks when resizing; strip them from every size.
swift scripts/StripPngMetadata.swift "$ICONSET"/*.png

iconutil -c icns "$ICONSET" -o "$OUTPUT_ICNS"
# iconutil re-injects dimension-only eXIf blocks into each embedded PNG;
# strip the finished container so the shipped asset holds pixels only.
swift scripts/StripPngMetadata.swift "$OUTPUT_ICNS"
echo "Built: $OUTPUT_ICNS"
