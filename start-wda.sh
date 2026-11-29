#!/bin/zsh
# Starts WebDriverAgent (WDA) on the iPhone; it handles touch and typing for the mirror.
# The app runs this by itself, so you normally don't need to.
#   ./start-wda.sh               start WDA (builds + signs it the first time)
#   ./start-wda.sh --resign      rebuild + re-sign first (free Apple IDs: every 7 days)
#   ./start-wda.sh --build-only  just build + sign, don't start
DIR=${0:A:h}   # resolve before any cd, or a relative $0 points to the wrong folder
source "$DIR/config.sh"
ensure_wda_config || exit 1
BUILD=0; BUILD_ONLY=0
for a in "$@"; do
  [[ $a == --resign ]] && BUILD=1
  [[ $a == --build-only ]] && BUILD=1 && BUILD_ONLY=1
done

if [[ ! -d "$DIR/wda-src" ]]; then
  echo "WebDriverAgent isn't downloaded yet: run ./install.sh first." >&2
  exit 1
fi
# Our WDA fix (touch during AirPlay mirroring); applied once, skipped if already in.
if ! git -C "$DIR/wda-src" apply --reverse --check "$DIR/patches/wda-airplay-touch.patch" 2>/dev/null; then
  git -C "$DIR/wda-src" apply "$DIR/patches/wda-airplay-touch.patch" && echo "Applied WDA AirPlay-touch patch" && BUILD=1
fi

cd "$DIR/wda-src/packages/webdriveragent" || exit 1
ARGS=(-project WebDriverAgent.xcodeproj -scheme WebDriverAgentRunner -destination "id=$UDID"
      -derivedDataPath "$DIR/wda-build" -allowProvisioningUpdates
      DEVELOPMENT_TEAM=$TEAM CODE_SIGN_STYLE=Automatic PRODUCT_BUNDLE_IDENTIFIER=$WDA_BUNDLE)
if (( BUILD )) || [[ ! -d "$DIR/wda-build/Build/Products" ]]; then
  echo "Building and signing WebDriverAgent (takes a minute)…"
  xcodebuild build-for-testing $ARGS 2>&1 | grep -E "error:|\*\* " || exit 1
  [[ ${pipestatus[1]} -eq 0 ]] || exit 1
fi
(( BUILD_ONLY )) && exit 0

echo "Starting WebDriverAgent; keep the phone unlocked. Ctrl-C stops it."
# A leftover run (e.g. after a crash) would block this one: clear it first.
pkill -TERM -f "xcodebuild test-without-building.*id=$UDID" 2>/dev/null && sleep 1
# Stop xcodebuild (and so WDA on the phone) when this script is stopped, e.g. when the app quits.
stop() { pkill -TERM -f "xcodebuild test-without-building.*id=$UDID" 2>/dev/null; exit 0 }
trap stop TERM INT HUP
xcodebuild test-without-building $ARGS 2>&1 | grep -E --line-buffered "ServerURLHere|error:|not trusted|expired|Locked|Unlock|not ready|\*\* " &
wait
