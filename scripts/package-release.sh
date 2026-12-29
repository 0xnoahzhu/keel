#!/bin/zsh
# Makes the file of a release out of an assembled Keel.app: signs it, has Apple notarize it, and packs Keel-<version>.zip the way
# Keel's own update reads it (Sources/KeelUpdate/PackageArchive.swift: one Keel.app and nothing beside it).
#
# Usage: zsh scripts/package-release.sh --app <Keel.app> --version <0.0.1> --identity <name or hash> --output <folder>
#          --notary-key <AuthKey.p8> --notary-key-id <id> --notary-issuer <id>
# The identity "-" is a trial on a Mac: an ad-hoc signature with the same options, nothing is sent to Apple. Such a file is no release.
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
source "$SCRIPT_DIR/release-common.sh"
parse_release_args "$@"

mkdir -p "$OUTPUT"
ZIP="$OUTPUT/Keel-$VERSION.zip"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/keel-release.XXXXXX")"
trap '/bin/rm -rf "$WORK"' EXIT

sign_keel_app "$APP" "$IDENTITY"

if [ "$IDENTITY" != "-" ]; then
  verify_keel_requirement "$APP"
  pack_keel_zip "$APP" "$WORK/notarize.zip"
  notarize_file "$WORK/notarize.zip" "$WORK"
  staple_and_validate "$APP"
  /usr/sbin/spctl --assess --type execute --verbose=2 "$APP"
fi

pack_keel_zip "$APP" "$ZIP"
# What a person gets is looked at, not what was put in.
mkdir "$WORK/again"
/usr/bin/ditto -x -k "$ZIP" "$WORK/again"
if [ "$(/bin/ls -A "$WORK/again")" != "Keel.app" ]; then echo "The archive holds something beside Keel.app" >&2; exit 1; fi
/usr/bin/codesign --verify --deep --strict "$WORK/again/Keel.app"
if [ "$IDENTITY" != "-" ]; then /usr/bin/xcrun stapler validate "$WORK/again/Keel.app"; fi
echo "Packed $ZIP"
/usr/bin/shasum -a 256 "$ZIP"
