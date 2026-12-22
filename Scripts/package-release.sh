#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

APP_NAME="${APP_NAME:-Howmuchusage}"
BUNDLE_ID="${BUNDLE_ID:-com.larrymoon.howmuchusage}"
VERSION="${VERSION:-2.5.1}"
BUILD_NUMBER="${BUILD_NUMBER:-13}"
DIST_DIR="${DIST_DIR:-$PROJECT_DIR/dist}"
RELEASE_DIR="${RELEASE_DIR:-$DIST_DIR/release}"
APP_DIR="$DIST_DIR/$APP_NAME.app"
ZIP_BASENAME="${ZIP_BASENAME:-$APP_NAME-$VERSION-universal-macos.zip}"
ZIP_PATH="$RELEASE_DIR/$ZIP_BASENAME"
NOTARY_ZIP_PATH="$RELEASE_DIR/$APP_NAME-$VERSION-notary.zip"

CODESIGN_IDENTITY="${CODESIGN_IDENTITY:-}"
NOTARIZE="${NOTARIZE:-1}"
if [[ "${DEVELOPMENT_BUILD:-0}" != 1 && ( -z "$CODESIGN_IDENTITY" || "$NOTARIZE" != 1 ) ]]; then
  echo "Release builds require Developer ID signing and notarization." >&2
  exit 1
fi
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
NOTARY_APPLE_ID="${NOTARY_APPLE_ID:-}"
NOTARY_TEAM_ID="${NOTARY_TEAM_ID:-}"
NOTARY_PASSWORD="${NOTARY_PASSWORD:-}"
UNIVERSAL="${UNIVERSAL:-1}"

require_tool() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing required tool: $1" >&2
    exit 1
  fi
}

sign_app() {
  if [[ -z "$CODESIGN_IDENTITY" ]]; then
    echo "No CODESIGN_IDENTITY set; creating an unsigned development zip."
    echo "Set CODESIGN_IDENTITY='Developer ID Application: ...' for public distribution."
    return
  fi

  echo "Signing $APP_DIR"
  /usr/bin/codesign \
    --force \
    --timestamp \
    --options runtime \
    --sign "$CODESIGN_IDENTITY" \
    "$APP_DIR/Contents/MacOS/howmuchusage-probe"

  /usr/bin/codesign \
    --force \
    --timestamp \
    --options runtime \
    --sign "$CODESIGN_IDENTITY" \
    "$APP_DIR/Contents/MacOS/$APP_NAME"

  /usr/bin/codesign \
    --force \
    --timestamp \
    --options runtime \
    --sign "$CODESIGN_IDENTITY" \
    "$APP_DIR"

  /usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_DIR"
}

create_zip() {
  local source_app="$1"
  local output_zip="$2"

  rm -f "$output_zip"
  /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$source_app" "$output_zip"
}

submit_notarization() {
  if [[ "$NOTARIZE" != "1" ]]; then
    return
  fi

  if [[ -z "$CODESIGN_IDENTITY" ]]; then
    echo "NOTARIZE=1 requires CODESIGN_IDENTITY." >&2
    exit 1
  fi

  if [[ -z "$NOTARY_PROFILE" && -z "$NOTARY_APPLE_ID" ]]; then
    # Use the Apple account signed in to Xcode. Keep the archive for retries.
    local work
    work="$(mktemp -d "$DIST_DIR/notary.XXXXXXXX")"
    local archive="$work/Howmuchusage.xcarchive"
    mkdir -p "$archive/Products/Applications"
    ditto "$APP_DIR" "$archive/Products/Applications/Howmuchusage.app"
    python3 - "$work" "$CODESIGN_IDENTITY" <<'PYTHON'
import datetime
import plistlib
import sys
from pathlib import Path

work = Path(sys.argv[1])
archive = work / "Howmuchusage.xcarchive"
info = plistlib.loads((archive / "Products/Applications/Howmuchusage.app/Contents/Info.plist").read_bytes())
properties = {k: info[k] for k in ("CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion")}
properties.update(ApplicationPath="Applications/Howmuchusage.app", Architectures=["arm64", "x86_64"],
                  SigningIdentity=sys.argv[2], Team="84NKCRL8WL")
metadata = dict(ApplicationProperties=properties, ArchiveVersion=2, Name="Howmuchusage",
                SchemeName="Howmuchusage", CreationDate=datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None))
(archive / "Info.plist").write_bytes(plistlib.dumps(metadata))
options = dict(method="developer-id", destination="upload", teamID="84NKCRL8WL",
               signingStyle="manual", signingCertificate="Developer ID Application")
(work / "ExportOptions.plist").write_bytes(plistlib.dumps(options))
PYTHON
    echo "Submitting for notarization via Xcode: $archive"
    xcodebuild -exportArchive -archivePath "$archive" -exportPath "$work/output" \
      -exportOptionsPlist "$work/ExportOptions.plist" -allowProvisioningUpdates
    # Apple needs a few minutes, and the status request itself can time out.
    # Asking again does not sign again, so it needs no keychain approval.
    local tries=0
    until xcodebuild -exportNotarizedApp -archivePath "$archive" -exportPath "$work/notarized" >"$work/export.log" 2>&1; do
      tries=$((tries + 1))
      if [[ $tries -ge 60 ]] || ! grep -qE "is processing|NSURLErrorDomain" "$work/export.log"; then
        tail -5 "$work/export.log" >&2
        exit 1
      fi
      sleep 20
    done
    APP_DIR="$work/notarized/Howmuchusage.app"
    xcrun stapler validate "$APP_DIR"
    return
  fi

  create_zip "$APP_DIR" "$NOTARY_ZIP_PATH"

  echo "Submitting notarization: $NOTARY_ZIP_PATH"
  if [[ -n "$NOTARY_PROFILE" ]]; then
    xcrun notarytool submit "$NOTARY_ZIP_PATH" \
      --keychain-profile "$NOTARY_PROFILE" \
      --wait
  elif [[ -n "$NOTARY_APPLE_ID" && -n "$NOTARY_TEAM_ID" && -n "$NOTARY_PASSWORD" ]]; then
    xcrun notarytool submit "$NOTARY_ZIP_PATH" \
      --apple-id "$NOTARY_APPLE_ID" \
      --team-id "$NOTARY_TEAM_ID" \
      --password "$NOTARY_PASSWORD" \
      --wait
  else
    echo "Notarization requires NOTARY_PROFILE or NOTARY_APPLE_ID/NOTARY_TEAM_ID/NOTARY_PASSWORD." >&2
    exit 1
  fi

  echo "Stapling notarization ticket"
  xcrun stapler staple "$APP_DIR"
  xcrun stapler validate "$APP_DIR"
}

assess_app() {
  if [[ "$NOTARIZE" == 1 ]]; then
    /usr/bin/codesign --verify --strict --deep --all-architectures -R='anchor apple generic and identifier "com.larrymoon.howmuchusage" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "84NKCRL8WL" and notarized' "$APP_DIR"
    /usr/sbin/spctl --assess --type execute --verbose=4 "$APP_DIR"
  fi
}

require_tool swift
require_tool xcrun
require_tool ditto
require_tool shasum

mkdir -p "$RELEASE_DIR"

export APP_NAME BUNDLE_ID VERSION BUILD_NUMBER DIST_DIR UNIVERSAL
"$SCRIPT_DIR/build-app.sh"

sign_app
submit_notarization
assess_app

create_zip "$APP_DIR" "$ZIP_PATH"
(
  cd "$(dirname "$ZIP_PATH")"
  shasum -a 256 "$(basename "$ZIP_PATH")" > "$(basename "$ZIP_PATH").sha256"
)

echo "Release zip: $ZIP_PATH"
echo "Checksum: $ZIP_PATH.sha256"
