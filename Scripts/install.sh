#!/bin/bash
# Installs (or updates) Howmuchusage into /Applications and launches it.
#
#   curl -fsSL https://raw.githubusercontent.com/LarryMooon/howmuchusage/refs/heads/main/Scripts/install.sh | bash
set -euo pipefail

REF="${HOWMUCHUSAGE_REF:-refs/heads/main}"
VERSION="${HOWMUCHUSAGE_VERSION:-2.5.3}"
BASE="https://raw.githubusercontent.com/LarryMooon/howmuchusage/$REF/Downloads"
ZIP="Howmuchusage-$VERSION-universal-macos.zip"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "→ Downloading $ZIP"
curl -fsSL "$BASE/$ZIP" -o "$TMP/$ZIP"
curl -fsSL "$BASE/$ZIP.sha256" -o "$TMP/$ZIP.sha256"
(cd "$TMP" && shasum -a 256 -c "$ZIP.sha256")

APP="$TMP/app/Howmuchusage.app"
ditto -x -k "$TMP/$ZIP" "$TMP/app"
[[ ! -L "$APP" && -d "$APP" ]]
/usr/bin/codesign --verify --strict --deep --all-architectures -R='anchor apple generic and identifier "com.larrymoon.howmuchusage" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "84NKCRL8WL" and notarized' "$APP"
[[ "$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" == "$VERSION" ]]
/usr/sbin/spctl --assess --type execute "$APP"

echo "→ Quitting any running Howmuchusage (old versions included)"
osascript -e 'quit app "Howmuchusage"' >/dev/null 2>&1 || true
pkill -x Howmuchusage >/dev/null 2>&1 || true
sleep 1

DEST="/Applications"
if [ ! -w "$DEST" ]; then
  DEST="$HOME/Applications"
  mkdir -p "$DEST"
fi

stage="$(mktemp -d "$DEST/.howmuchusage.XXXXXXXX")"
ditto "$APP" "$stage/Howmuchusage.app"
target="$DEST/Howmuchusage.app"
if [[ -e "$target" ]]; then mv "$target" "$stage/previous.app"; fi
if ! mv "$stage/Howmuchusage.app" "$target"; then
  if [[ -e "$stage/previous.app" ]]; then mv "$stage/previous.app" "$target"; fi
  exit 1
fi
rm -rf "$stage"
echo "→ Launching $DEST/Howmuchusage.app"
open "$DEST/Howmuchusage.app"
echo "✓ Installed. Look for the CL / CX blocks in the menu bar."
