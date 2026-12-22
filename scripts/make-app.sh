#!/bin/zsh
# Assembles and ad-hoc signs build/Keel.app with the compiled SwiftPM KeelApp binary,
# AppIcon.icns + light/dark icon assets from design/icon/, and all 7 .lproj localizations.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

mkdir -p "$REPO_ROOT/.build/module-cache"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$REPO_ROOT/.build/module-cache}"
export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-$REPO_ROOT/.build/module-cache}"

swift build --disable-sandbox --jobs 4 --product KeelApp
BIN_DIR="$(swift build --disable-sandbox --jobs 4 --show-bin-path)"

APP_DIR="$REPO_ROOT/build/Keel.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"

cp "$BIN_DIR/KeelApp" "$MACOS_DIR/KeelApp"
chmod +x "$MACOS_DIR/KeelApp"

if [ -d "$BIN_DIR/Keel_KeelCore.bundle" ]; then
  cp -R "$BIN_DIR/Keel_KeelCore.bundle" "$RES_DIR/Keel_KeelCore.bundle"
fi

# Bundle all 7 required .lproj localization folders (Rule 16)
for lang in en zh-Hans hi es fr ar bn; do
  mkdir -p "$RES_DIR/$lang.lproj"
  cp "$REPO_ROOT/Sources/KeelCore/Resources/$lang.lproj/Localizable.strings" \
     "$RES_DIR/$lang.lproj/Localizable.strings"
done

# Assemble AppIcon.icns and light/dark icon assets from design/icon/ cut-outs
ICON_512_DARK="$REPO_ROOT/design/icon/icon-dark-512.png"
ICON_512_LIGHT="$REPO_ROOT/design/icon/icon-light-512.png"
ICON_LAYERS_SVG="$REPO_ROOT/design/icon/icon-layers.svg"

cp "$ICON_512_DARK" "$RES_DIR/icon-dark-512.png"
cp "$ICON_512_LIGHT" "$RES_DIR/icon-light-512.png"
cp "$ICON_LAYERS_SVG" "$RES_DIR/icon-layers.svg"

python3 - "$ICON_512_DARK" "$ICON_512_LIGHT" "$RES_DIR/AppIcon.icns" "$RES_DIR/AppIconLight.icns" <<'PY'
import sys
from PIL import Image

dark_src, light_src, dark_icns, light_icns = sys.argv[1:5]
for src, dst in ((dark_src, dark_icns), (light_src, light_icns)):
    im = Image.open(src).convert("RGBA")
    if im.size != (1024, 1024):
        im = im.resize((1024, 1024), Image.Resampling.LANCZOS)
    im.save(dst, format="ICNS")
PY

printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

cat > "$CONTENTS_DIR/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>Keel</string>
    <key>CFBundleExecutable</key>
    <string>KeelApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.keel.trading</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh-Hans</string>
        <string>hi</string>
        <string>es</string>
        <string>fr</string>
        <string>ar</string>
        <string>bn</string>
    </array>
    <key>CFBundleName</key>
    <string>Keel</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>27.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

/usr/bin/xattr -cr "$APP_DIR" 2>/dev/null || true
/usr/bin/codesign --force --deep --sign - "$APP_DIR"
/usr/bin/codesign --verify --deep --strict "$APP_DIR"
echo "Assembled and signed $APP_DIR"
