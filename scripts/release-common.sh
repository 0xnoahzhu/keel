# Shared helpers for Keel's release packaging scripts (scripts/package-release.sh, scripts/package-dmg.sh)
# and the real-signature update trial in .github/workflows/release.yml.
# Compatible with both zsh and bash.

IDENTIFIER="app.nevorix.keel"

parse_release_args() {
  APP=""
  VERSION=""
  IDENTITY=""
  OUTPUT=""
  KEY=""
  KEY_ID=""
  ISSUER=""
  while [ $# -gt 0 ]; do
    if [ $# -lt 2 ]; then
      echo "Missing value after $1" >&2
      exit 2
    fi
    case "$1" in
      --app) APP="$2" ;;
      --version) VERSION="$2" ;;
      --identity) IDENTITY="$2" ;;
      --output) OUTPUT="$2" ;;
      --notary-key) KEY="$2" ;;
      --notary-key-id) KEY_ID="$2" ;;
      --notary-issuer) ISSUER="$2" ;;
      *)
        echo "Unknown option: $1" >&2
        exit 2
        ;;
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

  local plist="$APP/Contents/Info.plist"
  local own_version own_identifier
  own_version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$plist")"
  own_identifier="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$plist")"
  if [ "$own_version" != "$VERSION" ]; then
    echo "The app is version $own_version, not $VERSION" >&2
    exit 1
  fi
  if [ "$own_identifier" != "$IDENTIFIER" ]; then
    echo "The app is $own_identifier, not $IDENTIFIER" >&2
    exit 1
  fi
}

# The helper first, then the app around it. The hardened runtime and the time of Apple's server are what notarization asks for.
sign_keel_app() {
  local app="$1"
  local identity="$2"
  local -a signing
  signing=(--force --options runtime --sign "$identity")
  if [ "$identity" = "-" ]; then
    signing+=(--timestamp=none)
  else
    signing+=(--timestamp)
  fi
  /usr/bin/xattr -cr "$app"
  /usr/bin/codesign "${signing[@]}" --identifier "$IDENTIFIER.placer" "$app/Contents/MacOS/KeelPlacer"
  /usr/bin/codesign "${signing[@]}" "$app"
  /usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
}

# The same requirement that a running Keel asks before taking an update (Sources/KeelUpdate/CodeProof.swift).
verify_keel_requirement() {
  local app="$1"
  local team
  team="$(/usr/bin/codesign -dv "$app" 2>&1 | /usr/bin/sed -n 's/^TeamIdentifier=//p')"
  /usr/bin/codesign --verify --strict -R="anchor apple generic and identifier \"$IDENTIFIER\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$team\"" "$app"
}

# Extended attributes would come out of the archive as files of their own beside the sealed ones.
pack_keel_zip() {
  local app="$1"
  local destination="$2"
  /bin/rm -f "$destination"
  /usr/bin/ditto -c -k --norsrc --noextattr --noqtn --noacl --keepParent "$app" "$destination"
}

notarize_file() {
  local artifact="$1"
  local work_dir="$2"
  local answer_file="$work_dir/answer.json"
  local -a notary
  notary=(--key "$KEY" --key-id "$KEY_ID" --issuer "$ISSUER")
  /usr/bin/xcrun notarytool submit "$artifact" "${notary[@]}" --wait --timeout 45m --output-format json > "$answer_file" || true
  # Not "status": in zsh that is the read-only name of the last exit code.
  local verdict message submission_id
  verdict="$(/usr/bin/plutil -extract status raw -o - "$answer_file" 2>/dev/null || true)"
  if [ "$verdict" != "Accepted" ]; then
    message="$(/usr/bin/plutil -extract message raw -o - "$answer_file" 2>/dev/null || true)"
    echo "Apple did not accept it: $verdict $message" >&2
    submission_id="$(/usr/bin/plutil -extract id raw -o - "$answer_file" 2>/dev/null || true)"
    if [ -n "$submission_id" ]; then
      /usr/bin/xcrun notarytool log "$submission_id" "${notary[@]}" >&2 || true
    fi
    exit 1
  fi
}

staple_and_validate() {
  local target="$1"
  /usr/bin/xcrun stapler staple "$target"
  /usr/bin/xcrun stapler validate "$target"
}
