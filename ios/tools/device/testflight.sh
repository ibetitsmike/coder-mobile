#!/bin/bash
# Archives a Release build and uploads it to App Store Connect for TestFlight.
#
#   tools/device/testflight.sh [--version x.y.z] [--no-upload | --export]
#
# Set CODER_BUILD_NUMBER to a positive integer. For each upload, reserve a
# number higher than previous builds. An upload needs a clean tree at a commit
# of origin/main. HEAD's short SHA is stamped, shown in Settings ("-dirty" for
# an archive or export with uncommitted or untracked files). --version
# overrides MARKETING_VERSION for this archive only. --no-upload stops after
# the archive. --export signs and exports the ipa to build/TestFlight/Export
# without uploading it. CODER_BUNDLE_ID (default com.coder.agents) picks the
# app's bundle id; the extensions are <id>.controls, <id>.share and
# <id>.action. All four use the app group group.<id>. TestFlight.xcconfig signs the
# app with the app group (CoderApp.entitlements).
#
# Authentication: ~/.config/coder-ios/asc.env when present (ASC_KEY_ID,
# ASC_ISSUER_ID, ASC_KEY_PATH of an Admin or App Manager API key, so
# automatic signing can create the App IDs, profiles and distribution
# certificate); otherwise the Apple ID signed into Xcode on this Mac.
#
# The team is CODER_TEAM_ID, else DEVELOPMENT_TEAM in tools/device/Local.xcconfig.
#
# Manual export signing, for a distribution identity kept in its own
# keychain: set these in the environment or in ~/.config/coder-ios/signing.env
# (sourced; the environment wins). With CODER_SIGNING_KEYCHAIN unset the
# export signs automatically.
#   CODER_SIGNING_KEYCHAIN=$HOME/path/to/signing.keychain-db
#   CODER_SIGNING_KEYCHAIN_PASSWORD_FILE=$HOME/path/to/keychain.pass  (mode 600, yours)
#   CODER_PROFILE_APP="<App Store profile name for the app>"
#   CODER_PROFILE_CONTROLS="<App Store profile name for <id>.controls>"
#   CODER_PROFILE_SHARE="<App Store profile name for <id>.share>"
#   CODER_PROFILE_ACTION="<App Store profile name for <id>.action>"
# The profiles must include the app group.
# The keychain must be in the user search list. The archive still signs
# automatically; only the export uses the profiles and "Apple Distribution".
#
# tools/device/feedback.swift fetches the testers' screenshot and crash feedback.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
VERSION=""
MODE=upload
while [ $# -gt 0 ]; do
  case "$1" in
    --version) VERSION=${2:?--version needs x.y.z}; shift ;;
    --no-upload) MODE=archive ;;
    --export) MODE="export" ;;
    -h|--help) sed -n '2,38p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

fail() { echo "$1" >&2; exit 1; }

# An argument for the command language of `security -i`.
quoted() {
  local value=${1//\\/\\\\}
  printf '"%s"' "${value//\"/\\\"}"
}

readonly BUILD_NUMBER=${CODER_BUILD_NUMBER:-}
[[ $BUILD_NUMBER =~ ^[1-9][0-9]*$ ]] || fail "Set CODER_BUILD_NUMBER to a positive integer."

ASC_ENV=$HOME/.config/coder-ios/asc.env
AUTH=(-allowProvisioningUpdates)
if [ -f "$ASC_ENV" ]; then
  # shellcheck source=/dev/null
  source "$ASC_ENV"
  : "${ASC_KEY_ID:?set in $ASC_ENV}" "${ASC_ISSUER_ID:?set in $ASC_ENV}" "${ASC_KEY_PATH:?set in $ASC_ENV}"
  AUTH+=(-authenticationKeyPath "$ASC_KEY_PATH"
    -authenticationKeyID "$ASC_KEY_ID"
    -authenticationKeyIssuerID "$ASC_ISSUER_ID")
else
  echo "No $ASC_ENV; using the Apple ID signed into Xcode."
fi

TEAM=${CODER_TEAM_ID:-}
LOCAL=$ROOT/tools/device/Local.xcconfig
if [ -z "$TEAM" ] && [ -f "$LOCAL" ]; then
  TEAM=$(sed -n 's/^DEVELOPMENT_TEAM *= *\([A-Z0-9]*\) *$/\1/p' "$LOCAL" | head -n 1)
fi
if [ -z "$TEAM" ]; then
  echo "No signing team: set CODER_TEAM_ID or DEVELOPMENT_TEAM in $LOCAL." >&2
  exit 1
fi

# A manual-signing setting: the environment, else signing.env. Errors name
# the variable and never print its value.
SIGNING_ENV=$HOME/.config/coder-ios/signing.env
signing_setting() {
  if [ -n "${!1:-}" ]; then
    printf '%s' "${!1}"
  elif [ -f "$SIGNING_ENV" ]; then
    # shellcheck source=/dev/null
    (set +u; source "$SIGNING_ENV" >/dev/null; printf '%s' "${!1:-}")
  fi
}
KEYCHAIN=$(signing_setting CODER_SIGNING_KEYCHAIN)
if [ -n "$KEYCHAIN" ]; then
  PASSWORD_FILE=$(signing_setting CODER_SIGNING_KEYCHAIN_PASSWORD_FILE)
  PROFILE_APP=$(signing_setting CODER_PROFILE_APP)
  PROFILE_CONTROLS=$(signing_setting CODER_PROFILE_CONTROLS)
  PROFILE_SHARE=$(signing_setting CODER_PROFILE_SHARE)
  PROFILE_ACTION=$(signing_setting CODER_PROFILE_ACTION)
  [ -n "$PASSWORD_FILE" ] || fail "Manual signing needs CODER_SIGNING_KEYCHAIN_PASSWORD_FILE."
  [ -n "$PROFILE_APP" ] || fail "Manual signing needs CODER_PROFILE_APP."
  [ -n "$PROFILE_CONTROLS" ] || fail "Manual signing needs CODER_PROFILE_CONTROLS."
  [ -n "$PROFILE_SHARE" ] || fail "Manual signing needs CODER_PROFILE_SHARE."
  [ -n "$PROFILE_ACTION" ] || fail "Manual signing needs CODER_PROFILE_ACTION."
  [ -f "$KEYCHAIN" ] || fail "CODER_SIGNING_KEYCHAIN is not a file."
  KEYCHAIN=$(cd "$(dirname "$KEYCHAIN")" && pwd -P)/$(basename "$KEYCHAIN")
  if ! security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//' | grep -qxF "$KEYCHAIN"; then
    echo "Keychain not in search list. Add it with:" >&2
    # shellcheck disable=SC2016
    echo '  security list-keychains -d user -s $(security list-keychains -d user | xargs) "$CODER_SIGNING_KEYCHAIN"' >&2
    exit 1
  fi
  [ -f "$PASSWORD_FILE" ] && [ -O "$PASSWORD_FILE" ] \
    || fail "CODER_SIGNING_KEYCHAIN_PASSWORD_FILE must be a file you own."
  (( (8#$(stat -f %Lp "$PASSWORD_FILE") & 8#077) == 0 )) \
    || fail "CODER_SIGNING_KEYCHAIN_PASSWORD_FILE must have mode 600 or stricter."
fi

COMMIT=$(git -C "$ROOT" rev-parse --short HEAD)
if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
  if [ "$MODE" = upload ]; then
    git -C "$ROOT" status --short >&2
    fail "The tree has uncommitted changes, so the build would not match $COMMIT."
  fi
  COMMIT=$COMMIT-dirty
fi
if [ "$MODE" = upload ]; then
  git -C "$ROOT" fetch --quiet origin main || fail "Could not fetch origin/main."
  git -C "$ROOT" merge-base --is-ancestor HEAD FETCH_HEAD || fail "$COMMIT is not on origin/main."
fi
SETTINGS=(DEVELOPMENT_TEAM="$TEAM" CURRENT_PROJECT_VERSION="$BUILD_NUMBER" CODER_COMMIT="$COMMIT")
if [ -n "$VERSION" ]; then SETTINGS+=(MARKETING_VERSION="$VERSION"); fi

OUT=$ROOT/build/TestFlight
ARCHIVE=$OUT/Coder.xcarchive
EXPORT_OPTIONS=$OUT/ExportOptions.plist
EXPORT_DIR=$OUT/Export
rm -rf "$ARCHIVE" "$EXPORT_OPTIONS" "$EXPORT_DIR"
mkdir -p "$OUT"
echo "Archiving build $BUILD_NUMBER from $COMMIT"
xcodebuild -project "$ROOT/CoderApp/CoderApp.xcodeproj" -scheme CoderApp \
  -configuration Release -destination generic/platform=iOS \
  -derivedDataPath "$OUT/DerivedData" -archivePath "$ARCHIVE" \
  -onlyUsePackageVersionsFromResolvedFile \
  -xcconfig "$ROOT/tools/device/TestFlight.xcconfig" "${AUTH[@]}" "${SETTINGS[@]}" archive -quiet

if [ "$MODE" = archive ]; then
  echo "Archived $ARCHIVE"
  exit 0
fi

DESTINATION=upload
if [ "$MODE" = export ]; then DESTINATION="export"; fi
if [ -n "$KEYCHAIN" ]; then
  # Unlocked here, not before the archive, so the keychain's idle lock
  # cannot close it in between. The password goes over stdin, because other
  # processes can read the arguments of a command.
  printf 'unlock-keychain -p %s %s\n' "$(quoted "$(<"$PASSWORD_FILE")")" "$(quoted "$KEYCHAIN")" \
    | security -i >/dev/null 2>&1 \
    || fail "Could not unlock CODER_SIGNING_KEYCHAIN with CODER_SIGNING_KEYCHAIN_PASSWORD_FILE."
  APP_ID=${CODER_BUNDLE_ID:-com.coder.agents}
  /usr/libexec/PlistBuddy \
    -c "Add :method string app-store-connect" \
    -c "Add :destination string $DESTINATION" \
    -c "Add :teamID string $TEAM" \
    -c "Add :signingStyle string manual" \
    -c "Add :signingCertificate string Apple Distribution" \
    -c "Add :provisioningProfiles dict" \
    -c "Add :provisioningProfiles:$APP_ID string $PROFILE_APP" \
    -c "Add :provisioningProfiles:$APP_ID.controls string $PROFILE_CONTROLS" \
    -c "Add :provisioningProfiles:$APP_ID.share string $PROFILE_SHARE" \
    -c "Add :provisioningProfiles:$APP_ID.action string $PROFILE_ACTION" \
    -c "Add :uploadSymbols bool true" \
    -c "Add :manageAppVersionAndBuildNumber bool false" \
    "$EXPORT_OPTIONS" >/dev/null
else
  cp "$ROOT/tools/device/ExportOptions.plist" "$EXPORT_OPTIONS"
  plutil -insert teamID -string "$TEAM" "$EXPORT_OPTIONS"
  plutil -replace destination -string "$DESTINATION" "$EXPORT_OPTIONS"
fi
xcodebuild -exportArchive -archivePath "$ARCHIVE" \
  -exportOptionsPlist "$EXPORT_OPTIONS" \
  -exportPath "$EXPORT_DIR" "${AUTH[@]}"
if [ "$MODE" = export ]; then
  echo "Exported build $BUILD_NUMBER to $EXPORT_DIR"
else
  echo "Uploaded build $BUILD_NUMBER. It appears in TestFlight after processing."
fi
