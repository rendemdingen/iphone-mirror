#!/bin/zsh
# iPhone Mirror installer. Run from the project folder:   ./install.sh
# Safe to run again: it skips what's already done.
set -e
DIR=${0:A:h}
cd "$DIR"

bold() { print -P "%B$1%b"; }
step() { echo; bold "==> $1"; }
fail() { echo; print -P "%F{red}✗ $1%f"; exit 1; }
waitkey() { echo; read -r "?$1 Press Return to continue (Ctrl-C to stop)… "; }

bold "iPhone Mirror installer"
echo "This sets up everything on this Mac. You'll be asked to do a few things on the iPhone."

# 1. Mac + Xcode ------------------------------------------------------------------------
step "Checking macOS and Xcode"
[[ $(uname) == Darwin ]] || fail "This only runs on a Mac."
until xcodebuild -version >/dev/null 2>&1; do
  cat <<'MSG'
Full Xcode is needed (the free "Command Line Tools" alone are not enough).
  1. Install Xcode from the App Store (you can skip the iOS Simulator downloads).
  2. Then run:  sudo xcode-select -s /Applications/Xcode.app
  3. Open Xcode once and accept the license.
MSG
  waitkey "When Xcode is installed,"
done
echo "✓ $(xcodebuild -version | head -1)"

# 2. Homebrew packages --------------------------------------------------------------------
step "Installing tools with Homebrew"
command -v brew >/dev/null || fail "Homebrew is needed: see https://brew.sh, then run ./install.sh again."
for pkg in gstreamer libplist openssl@3 cmake pkgconf; do
  if brew list --versions $pkg >/dev/null 2>&1; then echo "✓ $pkg"
  else echo "Installing $pkg (GStreamer is about 1 GB)…"; brew install $pkg; fi
done

# 3. Download + build the two open-source parts ---------------------------------------------
step "Downloading WebDriverAgent (touch control)"
if [[ ! -d wda-src ]]; then
  git clone --depth 1 --filter=blob:none --sparse https://github.com/appium/appium-ios wda-src
  git -C wda-src sparse-checkout set packages/webdriveragent
fi
if ! git -C wda-src apply --reverse --check "$DIR/patches/wda-airplay-touch.patch" 2>/dev/null; then
  git -C wda-src apply "$DIR/patches/wda-airplay-touch.patch"
fi
echo "✓ WebDriverAgent ready (with the AirPlay touch fix)"

step "Building UxPlay (AirPlay receiver for the video)"
./build-uxplay.sh
[[ -x uxplay-build/uxplay ]] || fail "UxPlay didn't build; see the errors above."

# 4. Apple ID + iPhone ---------------------------------------------------------------------
step "Connecting your Apple ID and iPhone"
source "$DIR/config.sh"
HINT=$(mktemp)
until ensure_wda_config 2>"$HINT"; do
  cat "$HINT"
  cat <<'MSG'

What to do:
  • Apple ID: open Xcode → Settings → Accounts → + → Apple ID (a free account works).
  • iPhone: plug it into the Mac with a cable, unlock it and tap "Trust".
  • Developer Mode: on the iPhone, Settings → Privacy & Security → Developer Mode → On
    (the switch only appears after the iPhone has been connected to Xcode; it restarts).
MSG
  waitkey "When that's done,"
done
rm -f "$HINT"
echo "✓ Signing team and iPhone found (saved in config.local.sh, which stays on this Mac)"

step "Building and signing WebDriverAgent for your iPhone"
until ./start-wda.sh --build-only; do
  echo "Signing failed. Check that your Apple ID is in Xcode → Settings → Accounts and the iPhone is unlocked."
  waitkey "Then"
done
echo "✓ WebDriverAgent signed"

# 5. The Mac app ------------------------------------------------------------------------------
step "Building the iPhone Mirror app"
./make-app.sh

echo
bold "All set! Last steps (once):"
cat <<'MSG'
  1. Open "iPhone Mirror.app" in this folder (keep the iPhone unlocked).
     The first start installs WebDriverAgent on the iPhone.
  2. If the window says the certificate isn't trusted: on the iPhone go to
     Settings → General → VPN & Device Management → your Apple ID → Trust.
  3. Allow iPhone Mirror when macOS asks for Accessibility and Screen Recording
     (System Settings → Privacy & Security).
  4. For smooth video: iPhone Control Center → Screen Mirroring → "iPhone Mirror".
TUTORIAL.md explains every step in detail, plus troubleshooting.
MSG
open "$DIR"
