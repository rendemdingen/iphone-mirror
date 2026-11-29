#!/bin/zsh
# Builds "iPhone Mirror.app" in this folder. Double-click it: it finds WebDriverAgent on the
# iPhone over Wi-Fi (or starts it, re-signing when the 7 days are up) and opens the mirror.
set -e
DIR=${0:A:h}
source "$DIR/config.sh"   # APP_BUNDLE_ID (yours lives in config.local.sh)
APP="$DIR/iPhone Mirror.app"
cd "$DIR"
swift build -c release 2>&1 | grep -E "error|Build complete"
TMP=$(mktemp -d)
swift tools/icon.swift "$TMP/icon.png"
mkdir -p "$TMP/icon.iconset"
for sz in 16 32 128 256 512; do
  sips -z $sz $sz "$TMP/icon.png" --out "$TMP/icon.iconset/icon_${sz}x${sz}.png" >/dev/null
  sips -z $((sz*2)) $((sz*2)) "$TMP/icon.png" --out "$TMP/icon.iconset/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$TMP/icon.iconset" -o "$TMP/AppIcon.icns"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Mirror "$APP/Contents/MacOS/Mirror"
cp "$TMP/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>iPhone Mirror</string>
  <key>CFBundleDisplayName</key><string>iPhone Mirror</string>
  <key>CFBundleIdentifier</key><string>$APP_BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>Mirror</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Connects to WebDriverAgent on your iPhone over Wi-Fi to show and control its screen.</string>
  <key>MirrorProjectDir</key><string>$DIR</string>
</dict></plist>
PLIST
# Sign with the Apple Development certificate (from the Xcode setup) so macOS keeps the
# Screen Recording permission across rebuilds; an ad-hoc signature changes every build.
ID=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/{print $2; exit}')
if [[ -n $ID ]] && codesign --force --sign "$ID" "$APP" 2>/dev/null; then
  echo "Signed with your Apple Development certificate"
else
  codesign --force --sign - "$APP" >/dev/null 2>&1
  echo "Signed ad-hoc (Screen Recording permission may need re-allowing after each rebuild)"
fi
rm -rf "$TMP"
echo "Made $APP"
