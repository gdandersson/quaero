#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."
swift build -c release "$@"
BIN_DIR=$(swift build -c release --show-bin-path "$@")
APP="${QUAERO_BUILD_OUTPUT:-$PWD/dist}/Quaero.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Quaero" "$APP/Contents/MacOS/Quaero"

# Build the standard and Retina sizes from the transparent master image.
ICON_WORK_DIR=$(mktemp -d -t quaero-icon)
trap 'rm -rf "$ICON_WORK_DIR"' EXIT
ICONSET="$ICON_WORK_DIR/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    retina_size=$((size * 2))
    sips -z "$retina_size" "$retina_size" Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil --convert icns --output "$APP/Contents/Resources/AppIcon.icns" "$ICONSET"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Quaero</string>
<key>CFBundleIdentifier</key><string>local.autocomplete.mac</string>
<key>CFBundleName</key><string>Quaero</string>
<key>CFBundleDisplayName</key><string>Quaero</string>
<key>CFBundleIconFile</key><string>AppIcon.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Use a persistent certificate when available. Ad-hoc signatures change identity per build.
SIGNING_IDENTITY="${AUTOCOMPLETE_SIGNING_IDENTITY:--}"
signing_options=(--force --sign "$SIGNING_IDENTITY")
if [[ "$SIGNING_IDENTITY" == "Developer ID Application: "* ]]; then
    signing_options+=(--options runtime --timestamp)
fi
codesign "${signing_options[@]}" "$APP"
codesign --verify --deep --strict "$APP"
if [[ "$SIGNING_IDENTITY" == "-" ]]; then
    print "Ad-hoc build: macOS permission entries may need removing and re-adding after this rebuild."
fi
print "Built $APP"
