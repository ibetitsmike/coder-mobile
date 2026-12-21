#!/bin/bash
# Builds Coder for a physical iPhone, installs it and launches it.
#
#   tools/device/install.sh [--debug] [--dirty] [--device <udid>] [--no-launch] [-- <launch arguments>]
#
# Release by default, for real performance. --debug builds the Debug
# configuration, which has the design screen harness, so launch arguments
# such as `-- -CoderScreen Agents-Chats` work. Without --device the first
# paired physical iPhone is used. Signing comes from
# tools/device/Local.xcconfig (see Local.xcconfig.example); CODER_BUNDLE_ID
# (default com.coder.ios) picks the bundle id. The phone must be unlocked;
# the first signed build may ask for keychain access to the key.
# The build is stamped with HEAD's short sha, shown in Settings next to the
# version. A tree with uncommitted or untracked files is refused unless
# --dirty is passed, which stamps the sha with "-dirty".
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CONFIGURATION=Release
DEVICE=""
LAUNCH=1
ALLOW_DIRTY=0
LAUNCH_ARGS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --debug) CONFIGURATION=Debug ;;
    --dirty) ALLOW_DIRTY=1 ;;
    --device) DEVICE=${2:?--device needs a udid}; shift ;;
    --no-launch) LAUNCH=0 ;;
    --) shift; LAUNCH_ARGS=("$@"); break ;;
    -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

COMMIT=$(git -C "$ROOT" rev-parse --short HEAD)
if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
  if [ "$ALLOW_DIRTY" != 1 ]; then
    echo "The tree has uncommitted changes, so the build would not match $COMMIT:" >&2
    git -C "$ROOT" status --short >&2
    echo "Commit or stash them, or pass --dirty." >&2
    exit 1
  fi
  COMMIT=$COMMIT-dirty
fi
echo "Commit $COMMIT"

XCCONFIG=$ROOT/tools/device/Local.xcconfig
if [ ! -f "$XCCONFIG" ]; then
  cp "$ROOT/tools/device/Local.xcconfig.example" "$XCCONFIG"
  echo "Created tools/device/Local.xcconfig from Local.xcconfig.example."
fi
if grep -q '^DEVELOPMENT_TEAM = $(CODER_TEAM_ID)' "$XCCONFIG" && [ -z "${CODER_TEAM_ID:-}" ]; then
  echo "Set CODER_TEAM_ID, or write your team id in tools/device/Local.xcconfig." >&2
  exit 1
fi

if [ -z "$DEVICE" ]; then
  DEVICES_JSON=$(mktemp)
  trap 'rm -f "$DEVICES_JSON"' EXIT
  xcrun devicectl list devices --json-output "$DEVICES_JSON" >/dev/null
  DEVICE=$(python3 - "$DEVICES_JSON" <<'PY'
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
for device in devices:
    hardware, connection = device["hardwareProperties"], device["connectionProperties"]
    if (hardware.get("reality") == "physical" and hardware.get("deviceType") == "iPhone"
            and connection.get("pairingState") == "paired" and connection.get("tunnelState") != "unavailable"):
        print(hardware["udid"])
        break
PY
)
  if [ -z "$DEVICE" ]; then
    echo "No paired physical iPhone found. Connect one, or pass --device <udid>." >&2
    exit 1
  fi
fi

DERIVED=$ROOT/build/DeviceDD
echo "Building $CONFIGURATION for $DEVICE"
xcodebuild -project "$ROOT/CoderApp/CoderApp.xcodeproj" -scheme CoderApp \
  -configuration "$CONFIGURATION" -destination generic/platform=iOS \
  -derivedDataPath "$DERIVED" -xcconfig "$XCCONFIG" CODER_COMMIT="$COMMIT" build -quiet

APP=$DERIVED/Build/Products/$CONFIGURATION-iphoneos/Coder.app
BUNDLE_ID=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$APP/Info.plist")
xcrun devicectl device install app --device "$DEVICE" "$APP"
if [ "$LAUNCH" = 1 ]; then
  # devicectl reads arguments before its own `--` as its options.
  xcrun devicectl device process launch --device "$DEVICE" --terminate-existing "$BUNDLE_ID" \
    ${LAUNCH_ARGS[@]+-- "${LAUNCH_ARGS[@]}"}
fi
