#!/bin/zsh
# Makes the file of a release out of an assembled Keel.app: signs it, has Apple notarize it, and packs Keel-<version>.zip the way
# Keel's own update reads it (Sources/KeelUpdate/PackageArchive.swift: one Keel.app and nothing beside it).
#
# Usage: zsh scripts/package-release.sh --app <Keel.app> --version <0.0.1> --identity <name or hash> --output <folder>
#          --notary-key <AuthKey.p8> --notary-key-id <id> --notary-issuer <id>
# The identity "-" is a trial on a Mac: an ad-hoc signature with the same options, nothing is sent to Apple. Such a file is no release.
set -euo pipefail

APP="" VERSION="" IDENTITY="" OUTPUT="" KEY="" KEY_ID="" ISSUER=""
while [ $# -gt 0 ]; do
  if [ $# -lt 2 ]; then echo "Missing value after $1" >&2; exit 2; fi
  case "$1" in
    --app) APP="$2" ;;
    --version) VERSION="$2" ;;
    --identity) IDENTITY="$2" ;;
    --output) OUTPUT="$2" ;;
    --notary-key) KEY="$2" ;;
    --notary-key-id) KEY_ID="$2" ;;
    --notary-issuer) ISSUER="$2" ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift 2
done
if [ -z "$APP" ] || [ -z "$VERSION" ] || [ -z "$IDENTITY" ] || [ -z "$OUTPUT" ]; then
  echo "--app, --version, --identity and --output are needed" >&2
  exit 2
fi
if [ "$IDENTITY" != "-" ] && { [ -z "$KEY" ] || [ -z "$KEY_ID" ] || [ -z "$ISSUER" ]; }; then
  echo "A real signature is notarized: --notary-key, --notary-key-id and --notary-issuer are needed" >&2
  exit 2
fi

IDENTIFIER="app.nevorix.keel"
PLIST="$APP/Contents/Info.plist"
own_version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$PLIST")"
own_identifier="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$PLIST")"
if [ "$own_version" != "$VERSION" ]; then echo "The app is version $own_version, not $VERSION" >&2; exit 1; fi
if [ "$own_identifier" != "$IDENTIFIER" ]; then echo "The app is $own_identifier, not $IDENTIFIER" >&2; exit 1; fi

mkdir -p "$OUTPUT"
ZIP="$OUTPUT/Keel-$VERSION.zip"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/keel-release.XXXXXX")"
trap '/bin/rm -rf "$WORK"' EXIT

# The helper first, then the app around it. The hardened runtime and the time of Apple's server are what the notarization asks for.
signing=(--force --options runtime --sign "$IDENTITY")
if [ "$IDENTITY" = "-" ]; then signing+=(--timestamp=none); else signing+=(--timestamp); fi
/usr/bin/xattr -cr "$APP"
/usr/bin/codesign $signing --identifier "$IDENTIFIER.placer" "$APP/Contents/MacOS/KeelPlacer"
/usr/bin/codesign $signing "$APP"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"

# Extended attributes would come out of the archive as files of their own beside the sealed ones.
pack() { /bin/rm -f "$1"; /usr/bin/ditto -c -k --norsrc --noextattr --noqtn --noacl --keepParent "$APP" "$1"; }

if [ "$IDENTITY" != "-" ]; then
  team="$(/usr/bin/codesign -dv "$APP" 2>&1 | /usr/bin/sed -n 's/^TeamIdentifier=//p')"
  # The same question that a Keel asks before it takes the file (Sources/KeelUpdate/CodeProof.swift).
  /usr/bin/codesign --verify --strict -R="anchor apple generic and identifier \"$IDENTIFIER\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\"" "$APP"

  pack "$WORK/notarize.zip"
  notary=(--key "$KEY" --key-id "$KEY_ID" --issuer "$ISSUER")
  /usr/bin/xcrun notarytool submit "$WORK/notarize.zip" $notary --wait --timeout 45m --output-format json > "$WORK/answer.json" || true
  answer() { /usr/bin/plutil -extract "$1" raw -o - "$WORK/answer.json" 2>/dev/null || true; }
  if [ "$(answer status)" != "Accepted" ]; then
    echo "Apple did not accept it: $(answer status) $(answer message)" >&2
    id="$(answer id)"
    if [ -n "$id" ]; then /usr/bin/xcrun notarytool log "$id" $notary >&2 || true; fi
    exit 1
  fi
  /usr/bin/xcrun stapler staple "$APP"
  /usr/bin/xcrun stapler validate "$APP"
  /usr/sbin/spctl --assess --type execute --verbose=2 "$APP"
fi

pack "$ZIP"
# What a person gets is looked at, not what was put in.
mkdir "$WORK/again"
/usr/bin/ditto -x -k "$ZIP" "$WORK/again"
if [ "$(/bin/ls -A "$WORK/again")" != "Keel.app" ]; then echo "The archive holds something beside Keel.app" >&2; exit 1; fi
/usr/bin/codesign --verify --deep --strict "$WORK/again/Keel.app"
if [ "$IDENTITY" != "-" ]; then /usr/bin/xcrun stapler validate "$WORK/again/Keel.app"; fi
echo "Packed $ZIP"
/usr/bin/shasum -a 256 "$ZIP"
