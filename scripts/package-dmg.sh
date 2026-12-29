#!/bin/zsh
# Makes Keel-<version>.dmg for the first installation out of an already signed, notarized and stapled Keel.app,
# without changing the app.
#
# Usage: zsh scripts/package-dmg.sh --app <Keel.app> --version <0.0.1> --identity <name, hash or -> --output <folder>
#          [--notary-key <AuthKey.p8> --notary-key-id <id> --notary-issuer <id>]
# The identity "-" is a trial on a Mac: an ad-hoc signature on the image, nothing is sent to Apple. Such a file is no release.
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
source "$SCRIPT_DIR/release-common.sh"
parse_release_args "$@"

# Verify the input app without modifying it.
/usr/bin/codesign --verify --deep --strict "$APP"
if [ "$IDENTITY" != "-" ]; then
  /usr/bin/xcrun stapler validate "$APP"
fi
APP_ICON="$APP/Contents/Resources/AppIcon.icns"
if [ ! -s "$APP_ICON" ]; then
  echo "Missing volume icon source at $APP_ICON" >&2
  exit 1
fi

mkdir -p "$OUTPUT"
DMG="$OUTPUT/Keel-$VERSION.dmg"
# macOS refuses to mount a disk image at a mount point on an external volume, so keep the work folder on the boot volume.
WORK_BASE="${TMPDIR:-/tmp}"
if [ "$(/usr/bin/stat -f %d "$WORK_BASE" 2>/dev/null || echo 0)" != "$(/usr/bin/stat -f %d /)" ]; then
  WORK_BASE="/tmp"
fi
WORK="$(mktemp -d "${WORK_BASE%/}/keel-dmg.XXXXXX")"
ATTACHED_MOUNT=""

# macOS looks into a new volume by itself, and hdiutil then answers "Resource busy" for a moment.
patiently() {
  local try
  for try in 1 2 3 4 5; do
    "$@" && return 0
    sleep $((try * 2))
  done
  echo "Five times in vain: $*" >&2
  return 1
}

detach_mount() {
  if [ -n "$ATTACHED_MOUNT" ]; then
    patiently /usr/bin/hdiutil detach "$ATTACHED_MOUNT" >/dev/null || /usr/bin/hdiutil detach -force "$ATTACHED_MOUNT" >/dev/null || return 1
    ATTACHED_MOUNT=""
  fi
}

cleanup() {
  # What is still mounted is not deleted.
  detach_mount && /bin/rm -rf "$WORK"
}
trap cleanup EXIT

# Stage exactly Keel.app, the Applications symlink, the volume icon, and the Finder layout (.DS_Store).
mkdir -p "$WORK/stage"
/usr/bin/ditto --norsrc --noextattr --noqtn --noacl "$APP" "$WORK/stage/Keel.app"
/bin/ln -s /Applications "$WORK/stage/Applications"
/bin/cp "$APP_ICON" "$WORK/stage/.VolumeIcon.icns"
/usr/bin/python3 "$SCRIPT_DIR/make-ds-store.py" "$WORK/stage/.DS_Store"

# Build a temporary read-write HFS+ image so the custom volume icon flag (kHasCustomIcon = 0x0400) can be set on its root.
patiently /usr/bin/hdiutil create -srcfolder "$WORK/stage" -volname "Keel" -fs HFS+ -fsargs "-c c=64,a=16,e=16" -format UDRW -ov "$WORK/rw.dmg" >/dev/null
mkdir -p "$WORK/rw-mount"
ATTACHED_MOUNT="$WORK/rw-mount"
/usr/bin/hdiutil attach "$WORK/rw.dmg" -readwrite -nobrowse -noautoopen -noverify -mountpoint "$WORK/rw-mount" >/dev/null
/usr/bin/xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$WORK/rw-mount"
/bin/rm -rf "$WORK/rw-mount/.fseventsd" "$WORK/rw-mount/.Trashes"
/bin/sync
detach_mount

# Convert to a compressed, read-only disk image.
/bin/rm -f "$DMG"
patiently /usr/bin/hdiutil convert "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -ov -o "$DMG" >/dev/null

if [ "$IDENTITY" != "-" ]; then
  /usr/bin/codesign --force --timestamp --sign "$IDENTITY" "$DMG"
  /usr/bin/codesign --verify --strict --verbose=2 "$DMG"
  notarize_file "$DMG" "$WORK"
  staple_and_validate "$DMG"
  /usr/sbin/spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
else
  /usr/bin/codesign --force --timestamp=none --sign - "$DMG"
  /usr/bin/codesign --verify --strict "$DMG"
fi

# Inspect the finished image the way a person receives it: read-only, hidden from Finder, inside the work folder.
img_format="$(/usr/bin/hdiutil imageinfo -plist "$DMG" | /usr/bin/plutil -extract Format raw -o - -)"
if [ "$img_format" != "UDZO" ]; then
  echo "The disk image is not compressed read-only (Format=$img_format)" >&2
  exit 1
fi
mkdir -p "$WORK/verify-mount"
ATTACHED_MOUNT="$WORK/verify-mount"
/usr/bin/hdiutil attach "$DMG" -readonly -nobrowse -noautoopen -mountpoint "$WORK/verify-mount" >/dev/null

vol_name="$(/usr/sbin/diskutil info -plist "$WORK/verify-mount" | /usr/bin/plutil -extract VolumeName raw -o - -)"
if [ "$vol_name" != "Keel" ]; then
  echo "Unexpected volume name: $vol_name" >&2
  exit 1
fi

visible="$(/bin/ls "$WORK/verify-mount")"
if [ "$visible" != $'Applications\nKeel.app' ]; then
  echo "Unexpected visible contents in disk image: $visible" >&2
  exit 1
fi

if [ ! -L "$WORK/verify-mount/Applications" ] || [ "$(/usr/bin/readlink "$WORK/verify-mount/Applications")" != "/Applications" ]; then
  echo "Applications is not a link to /Applications" >&2
  exit 1
fi

/usr/bin/cmp -s "$WORK/stage/.DS_Store" "$WORK/verify-mount/.DS_Store"
/usr/bin/cmp -s "$APP_ICON" "$WORK/verify-mount/.VolumeIcon.icns"

# Verify the custom volume icon flag (kHasCustomIcon = 0x0400 in bytes 8..9 of com.apple.FinderInfo).
finder_info="$(/usr/bin/xattr -px com.apple.FinderInfo "$WORK/verify-mount" | /usr/bin/tr -d ' \n' | /usr/bin/tr '[:upper:]' '[:lower:]')"
if [ "${#finder_info}" -lt 20 ] || (( (16#${finder_info:16:4} & 16#0400) == 0 )); then
  echo "The volume does not carry the custom icon flag (FinderInfo=$finder_info)" >&2
  exit 1
fi

# Verify no unexpected hidden entries exist besides our layout, volume icon, and HFS+ system metadata.
/usr/bin/python3 - "$WORK/verify-mount" "$APP" "$WORK/verify-mount/Keel.app" <<'PY'
import os, stat, sys

mount, original, mounted = sys.argv[1], sys.argv[2], sys.argv[3]
allowed = {"Applications", "Keel.app", ".DS_Store", ".VolumeIcon.icns", ".HFS+ Private Directory Data\r", ".fseventsd"}
entries = set(os.listdir(mount))
extra = sorted(entries - allowed)
if extra:
    sys.exit(f"Unexpected entries in disk image: {extra!r}")

def tree(root: str) -> dict:
    found = {}
    for current, dirs, files in os.walk(root):
        dirs.sort()
        files.sort()
        rel_dir = os.path.relpath(current, root)
        for name in dirs + files:
            full = os.path.join(current, name)
            rel = name if rel_dir == "." else os.path.join(rel_dir, name)
            st = os.lstat(full)
            if stat.S_ISLNK(st.st_mode):
                found[rel] = ("link", os.readlink(full))
            elif stat.S_ISDIR(st.st_mode):
                found[rel] = ("dir", None)
            elif stat.S_ISREG(st.st_mode):
                with open(full, "rb") as handle:
                    found[rel] = ("file", handle.read())
            else:
                sys.exit(f"Unsupported entry type at {rel}")
    return found

orig_tree = tree(original)
mounted_tree = tree(mounted)
if orig_tree.keys() != mounted_tree.keys():
    only_orig = sorted(orig_tree.keys() - mounted_tree.keys())
    only_mounted = sorted(mounted_tree.keys() - orig_tree.keys())
    sys.exit(f"App tree differs (only in original={only_orig[:5]}, only in image={only_mounted[:5]})")
for key in sorted(orig_tree):
    if orig_tree[key] != mounted_tree[key]:
        sys.exit(f"App file differs byte-for-byte: {key}")
PY

/usr/bin/codesign --verify --deep --strict "$WORK/verify-mount/Keel.app"
if [ "$IDENTITY" != "-" ]; then
  /usr/bin/xcrun stapler validate "$WORK/verify-mount/Keel.app"
fi

detach_mount

echo "Packed $DMG"
/usr/bin/shasum -a 256 "$DMG"
