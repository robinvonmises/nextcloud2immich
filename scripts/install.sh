#!/bin/bash
# Installs (or repairs) Nextcloud2Immich without going through the browser.
# Browser downloads are quarantined; on macOS 26/27 an unnotarized app can then
# get stuck in a launch block. A download via curl carries no quarantine.
set -euo pipefail
URL="https://github.com/robinvonmises/nextcloud2immich/releases/download/latest/Nextcloud2Immich.dmg"
WORK="$(mktemp -d)"
trap 'hdiutil detach "$WORK/mnt" -quiet -force 2>/dev/null || true; rm -rf "$WORK"' EXIT

echo "Lade Nextcloud2Immich …"
curl -fsSL -o "$WORK/app.dmg" "$URL"
hdiutil attach "$WORK/app.dmg" -nobrowse -readonly -mountpoint "$WORK/mnt" -quiet

killall -9 Nextcloud2Immich 2>/dev/null || true
# Remove every earlier copy, whatever it was called.
for old in /Applications/Nextcloud2Immich*.app; do [ -e "$old" ] && rm -rf "$old"; done

# A fresh copy without extended attributes gets a new file identity, so a
# launch block macOS may have cached for an earlier copy doesn't apply.
ditto --noextattr --norsrc "$WORK/mnt/Nextcloud2Immich.app" /Applications/Nextcloud2Immich.app
xattr -cr /Applications/Nextcloud2Immich.app 2>/dev/null || true

echo "Fertig. Starte die App …"
open /Applications/Nextcloud2Immich.app
