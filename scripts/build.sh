#!/usr/bin/env bash
# Builds "Nextcloud2Immich.app" (universal) and a DMG.
# Usage: scripts/build.sh [build-number]
set -euo pipefail

BUILD_NUMBER="${1:-1}"
APP_NAME="Nextcloud2Immich"
EXE="Nextcloud2Immich"
CERT_NAME="Nextcloud2Immich Signing"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
WORK="$(mktemp -d)"

cd "$ROOT"

echo "==> Compiling (arm64 + x86_64)"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$EXE"

echo "==> Assembling app bundle"
rm -rf "$DIST"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$EXE"
# Fixed Mach-O UUIDs: macOS keys the "Local Network" permission on them.
python3 scripts/fix_uuid.py "$APP/Contents/MacOS/$EXE" io.github.robinvonmises.nextcloud2immich
dwarfdump --uuid "$APP/Contents/MacOS/$EXE"
cp Resources/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"

echo "==> App icon"
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size*2)) $((size*2)) Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> Signing"
# With the secret SIGNING_P12 (base64 .p12 of a self-signed code-signing
# certificate) every build carries the same signature, so the in-app updater
# accepts it and macOS keeps permissions across updates. Without it: ad-hoc.
IDENTITY="-"
if [ -n "${SIGNING_P12:-}" ]; then
  KC="$WORK/signing.keychain-db"
  KCPW="$(uuidgen)"
  security create-keychain -p "$KCPW" "$KC"
  security set-keychain-settings -lut 3600 "$KC"
  security unlock-keychain -p "$KCPW" "$KC"
  printf '%s' "$SIGNING_P12" | base64 --decode > "$WORK/signing.p12"
  security import "$WORK/signing.p12" -k "$KC" -P "${SIGNING_P12_PASSWORD:-n2i}" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KCPW" "$KC" >/dev/null
  security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')
  IDENTITY="$(security find-identity -p codesigning "$KC" | awk -v n="$CERT_NAME" 'index($0, n) {print $2; exit}')"
  if [ -z "$IDENTITY" ]; then
    # Untrusted self-signed certificates are hidden from the default listing.
    IDENTITY="$(security find-certificate -c "$CERT_NAME" -Z "$KC" | awk '/SHA-1/ {print $NF; exit}')"
  fi
  echo "Signing with certificate $IDENTITY"
fi
codesign --force --timestamp=none -s "$IDENTITY" "$APP"
codesign --verify --verbose "$APP"
codesign -d -r- "$APP" 2>&1 | grep designated || true

echo "==> Creating DMG"
STAGE="$WORK/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Programme"
for i in 1 2 3; do
  hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DIST/Nextcloud2Immich.dmg" && break
  echo "hdiutil failed, retrying ($i)"; sleep 5
done
test -f "$DIST/Nextcloud2Immich.dmg"

echo "==> Creating installer package"
# Apps installed by Installer carry no quarantine flag, so macOS 26/27 can't
# put them into the launch block that hits unnotarized browser downloads.
PKGROOT="$WORK/pkgroot"
mkdir -p "$PKGROOT"
cp -R "$APP" "$PKGROOT/"
pkgbuild --analyze --root "$PKGROOT" "$WORK/components.plist"
plutil -replace 0.BundleIsRelocatable -bool NO "$WORK/components.plist"
plutil -replace 0.BundleOverwriteAction -string upgrade "$WORK/components.plist"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
pkgbuild --root "$PKGROOT" --component-plist "$WORK/components.plist" \
  --identifier io.github.robinvonmises.nextcloud2immich.pkg --version "$VERSION" \
  --install-location /Applications "$DIST/Nextcloud2Immich.pkg"
test -f "$DIST/Nextcloud2Immich.pkg"

echo "==> Done: $DIST/Nextcloud2Immich.dmg, $DIST/Nextcloud2Immich.pkg"
