#!/bin/zsh
# Assembles and ad-hoc signs build/Keel.app with the compiled SwiftPM KeelApp binary,
# Sources/KeelApp/Resources/Info.plist, the icon in both looks from design/icon/ (scripts/build-icons.py and
# actool: Xcode has to be there), and the .lproj folders of both languages.
#
# Usage: zsh scripts/make-app.sh [--debug | --release] [--output <path/to/Keel.app>] [--bin-dir <prebuilt-bin-dir>] [--build <number>]
# --build gives the app a build number of its own, for the Keel a person uses: of several apps with one id macOS takes the one with the
# highest number, for the icon of a notice too. Copies made for a check keep the 1 of the Info.plist.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

APP_DIR="$REPO_ROOT/build/Keel.app"
PREBUILT_BIN_DIR=""
BUILD_NUMBER=""
BUILD_CONFIG="release"

while [ $# -gt 0 ]; do
  case "$1" in
    --debug)
      BUILD_CONFIG="debug"
      shift
      ;;
    --release)
      BUILD_CONFIG="release"
      shift
      ;;
    --output)
      if [ $# -lt 2 ]; then
        echo "Missing path after --output" >&2
        exit 2
      fi
      APP_DIR="$2"
      shift 2
      ;;
    --bin-dir)
      if [ $# -lt 2 ]; then
        echo "Missing path after --bin-dir" >&2
        exit 2
      fi
      PREBUILT_BIN_DIR="$2"
      shift 2
      ;;
    --build)
      case "${2:-}" in
        "" | *[!0-9]*)
          echo "--build wants a whole number" >&2
          exit 2
          ;;
      esac
      BUILD_NUMBER="$2"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if [ -n "$PREBUILT_BIN_DIR" ]; then
  BIN_DIR="$(cd "$PREBUILT_BIN_DIR" && pwd)"
else
  mkdir -p "$REPO_ROOT/.build/module-cache"
  export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$REPO_ROOT/.build/module-cache}"
  export SWIFTPM_MODULECACHE_OVERRIDE="${SWIFTPM_MODULECACHE_OVERRIDE:-$REPO_ROOT/.build/module-cache}"

  if [ "$BUILD_CONFIG" = "debug" ]; then
    swift build --disable-sandbox --jobs 4 -Xswiftc -warnings-as-errors --product KeelApp
    swift build --disable-sandbox --jobs 4 -Xswiftc -warnings-as-errors --product KeelPlacer
    BIN_DIR="$(swift build --disable-sandbox --jobs 4 -Xswiftc -warnings-as-errors --show-bin-path)"
  else
    swift build --disable-sandbox --jobs 4 -c "$BUILD_CONFIG" -Xswiftc -warnings-as-errors --product KeelApp
    swift build --disable-sandbox --jobs 4 -c "$BUILD_CONFIG" -Xswiftc -warnings-as-errors --product KeelPlacer
    BIN_DIR="$(swift build --disable-sandbox --jobs 4 -c "$BUILD_CONFIG" -Xswiftc -warnings-as-errors --show-bin-path)"
  fi
fi

if [ ! -x "$BIN_DIR/KeelApp" ]; then
  echo "Missing compiled KeelApp executable at $BIN_DIR/KeelApp" >&2
  exit 1
fi

CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RES_DIR"

cp "$BIN_DIR/KeelApp" "$MACOS_DIR/KeelApp"
chmod +x "$MACOS_DIR/KeelApp"
# A193: the helper that puts a new version in place while Keel is closed. It is signed with the app, by --deep below; a release signs it first.
if [ ! -x "$BIN_DIR/KeelPlacer" ]; then
  echo "Missing compiled KeelPlacer executable at $BIN_DIR/KeelPlacer" >&2
  exit 1
fi
cp "$BIN_DIR/KeelPlacer" "$MACOS_DIR/KeelPlacer"
chmod +x "$MACOS_DIR/KeelPlacer"

if [ ! -d "$BIN_DIR/Keel_KeelCore.bundle" ]; then
  echo "Missing SwiftPM resource bundle at $BIN_DIR/Keel_KeelCore.bundle" >&2
  exit 1
fi
cp -R "$BIN_DIR/Keel_KeelCore.bundle" "$RES_DIR/Keel_KeelCore.bundle"
# A61: the pages of the result cards
cp -R "$BIN_DIR/Keel_KeelApp.bundle" "$RES_DIR/Keel_KeelApp.bundle"
# An older build folder can still hold languages that are gone: only the two are shipped.
find "$RES_DIR/Keel_KeelCore.bundle" -type d -name '*.lproj' ! -iname 'en.lproj' ! -iname 'zh-Hans.lproj' -prune -exec rm -rf {} +

# The ten sounds of Keel (A63), as they stand in the sources, also when the given build is older than they are.
SOUNDS_DIR="$(find "$RES_DIR/Keel_KeelCore.bundle" -type d -name Sounds)"
if [ ! -d "$SOUNDS_DIR" ]; then
  echo "The build has no folder of sounds: build again" >&2
  exit 1
fi
find "$SOUNDS_DIR" -type f -delete
cp "$REPO_ROOT"/Sources/KeelCore/Sounds/*.caf "$SOUNDS_DIR/"
if [ "$(find "$SOUNDS_DIR" -name '*.caf' -size +1k | wc -l | tr -d ' ')" != "10" ]; then
  echo "The app does not have its ten sounds: $SOUNDS_DIR" >&2
  exit 1
fi

# Bundle the .lproj folders of both languages (Rule 16)
for lang in en zh-Hans; do
  mkdir -p "$RES_DIR/$lang.lproj"
  cp "$REPO_ROOT/Sources/KeelCore/Resources/$lang.lproj/Localizable.strings" \
     "$RES_DIR/$lang.lproj/Localizable.strings"
done

# The icon (A86): build-icons.py writes the .icns of both looks and a document of Icon Composer, and actool compiles that into
# Assets.car: the white one for light and dark alike. The .icns that actool makes besides has only few sizes: it is left out.
ICON_DIR="$(mktemp -d "${TMPDIR:-/tmp}/keel-icon.XXXXXX")"
trap '/bin/rm -rf "$ICON_DIR"' EXIT
python3 "$REPO_ROOT/scripts/build-icons.py" \
  --source-dir "$REPO_ROOT/design/icon" \
  --output-dir "$RES_DIR" \
  --document-dir "$ICON_DIR"
mkdir "$ICON_DIR/compiled"
xcrun actool "$ICON_DIR/AppIcon.icon" --compile "$ICON_DIR/compiled" --platform macosx --minimum-deployment-target 27.0 \
  --app-icon AppIcon --output-partial-info-plist "$ICON_DIR/partial.plist" > "$ICON_DIR/actool.log" 2>&1 || true
if [ ! -s "$ICON_DIR/compiled/Assets.car" ]; then
  echo "actool did not compile the icon:" >&2
  cat "$ICON_DIR/actool.log" >&2
  exit 1
fi
cp "$ICON_DIR/compiled/Assets.car" "$RES_DIR/Assets.car"

INFO_PLIST_SRC="$REPO_ROOT/Sources/KeelApp/Resources/Info.plist"
if [ ! -f "$INFO_PLIST_SRC" ]; then
  echo "Missing Info.plist template at $INFO_PLIST_SRC" >&2
  exit 1
fi
cp "$INFO_PLIST_SRC" "$CONTENTS_DIR/Info.plist"
if [ -n "$BUILD_NUMBER" ]; then
  /usr/bin/plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$CONTENTS_DIR/Info.plist"
fi
/usr/bin/plutil -lint "$CONTENTS_DIR/Info.plist" >/dev/null

printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

# The head of the log names the commit (docs/dev/LOG.md); a "+" says that the sources had changes of their own.
commit="$(GIT_OPTIONAL_LOCKS=0 git rev-parse --short HEAD 2>/dev/null || true)"
if [ -n "$commit" ]; then
  GIT_OPTIONAL_LOCKS=0 git diff --quiet HEAD -- Sources 2>/dev/null || commit="$commit+"
  printf '%s' "$commit" > "$RES_DIR/commit.txt"
fi

/usr/bin/xattr -cr "$APP_DIR" 2>/dev/null || true
/usr/bin/codesign --force --deep --sign - "$APP_DIR"
/usr/bin/codesign --verify --deep --strict "$APP_DIR"
echo "Assembled and signed $APP_DIR"
