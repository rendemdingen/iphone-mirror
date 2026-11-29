#!/bin/zsh
# Start the iPhone mirror client. WebDriverAgent must already be running on the phone (README step 2).
#   ./mirror.sh                 USB: tunnels 8100/9100 with iproxy, then opens the window
#   WDA_HOST=<ip> ./mirror.sh   Wi-Fi: talks to the phone directly
set -e
cd "${0:A:h}"
swift build -c release 2>&1 | grep -E "error|Compiling|Build complete" || true
BIN=.build/release/Mirror
[[ -x $BIN ]] || { echo "build failed"; exit 1; }

if [[ -z $WDA_HOST ]]; then
  command -v iproxy >/dev/null || { echo "iproxy missing: brew install libimobiledevice"; exit 1; }
  if ! lsof -nP -iTCP:8100 -sTCP:LISTEN >/dev/null 2>&1; then
    iproxy 8100:8100 9100:9100 >/dev/null 2>&1 &
    IPROXY=$!
    trap 'kill $IPROXY 2>/dev/null' EXIT INT TERM
    sleep 1
  fi
fi
"$BIN"
