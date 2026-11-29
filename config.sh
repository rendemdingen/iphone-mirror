# Shared settings for the scripts. Source it after setting DIR (the project folder).
#
# Personal values (your Apple signing team, your iPhone's ID, bundle IDs) are detected on
# first use and saved to config.local.sh, which is git-ignored and never leaves your Mac.
# Edit config.local.sh to override anything.

CONF="$DIR/config.local.sh"
[[ -f $CONF ]] && source "$CONF"

# Bundle ID of the Mac app. Changing it later makes macOS ask for the permissions again.
APP_BUNDLE_ID=${APP_BUNDLE_ID:-local.iphone-mirror.app}

# First "Apple Development" team that Xcode knows (from Xcode → Settings → Accounts).
detect_team() {
  defaults export com.apple.dt.Xcode - 2>/dev/null | /usr/bin/python3 -I -c '
import plistlib, sys
try:
    d = plistlib.loads(sys.stdin.buffer.read())
except Exception:
    sys.exit(0)
for teams in (d.get("IDEProvisioningTeamByIdentifier") or {}).values():
    for t in teams:
        if t.get("teamID"):
            print(t["teamID"]); sys.exit(0)
'
}

# First iPhone that this Mac is paired with (plugged in once and trusted).
detect_udid() {
  local tmp=$(mktemp)
  xcrun devicectl list devices --json-output "$tmp" >/dev/null 2>&1
  /usr/bin/python3 -I -c '
import json, sys
try:
    devs = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception:
    sys.exit(0)
for d in devs:
    hw, conn = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
    if hw.get("platform") == "iOS" and hw.get("deviceType") == "iPhone" and conn.get("pairingState") == "paired":
        print(hw.get("udid", "")); sys.exit(0)
' "$tmp"
  rm -f "$tmp"
}

save_config() {
  {
    echo "# Your personal settings (git-ignored). Detected by config.sh; edit if needed."
    echo "TEAM=$TEAM"
    echo "UDID=$UDID"
    echo "WDA_BUNDLE=$WDA_BUNDLE"
    echo "APP_BUNDLE_ID=$APP_BUNDLE_ID"
  } > "$CONF"
}

# Fills TEAM, UDID and WDA_BUNDLE (detecting what's missing). Returns 1 with a hint if it can't.
ensure_wda_config() {
  local changed=0
  if [[ -z $TEAM ]]; then
    TEAM=$(detect_team); changed=1
    if [[ -z $TEAM ]]; then
      echo "No Apple signing team found. In Xcode: Settings → Accounts → + → sign in with your Apple ID." >&2
      return 1
    fi
  fi
  if [[ -z $UDID ]]; then
    UDID=$(detect_udid); changed=1
    if [[ -z $UDID ]]; then
      echo "No paired iPhone found. Plug it in with a cable, unlock it and tap Trust." >&2
      return 1
    fi
  fi
  if [[ -z $WDA_BUNDLE ]]; then
    WDA_BUNDLE="local.iphone-mirror.${TEAM}.WebDriverAgentRunner"; changed=1
  fi
  (( changed )) && save_config
  return 0
}
