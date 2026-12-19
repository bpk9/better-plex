#!/bin/bash
set -euo pipefail
umask 077
keys=$(mktemp -d "$RUNNER_TEMP/asc.XXXXXXXX")
keychain="$keys/signing.keychain-db"
profile_path=""
cleanup() {
  security delete-keychain "$keychain" 2>/dev/null || true
  if [[ -n "$profile_path" ]]; then rm -f "$profile_path"; fi
  rm -rf "$keys"
}
trap cleanup EXIT
export ASC_KEY_PATH="$keys/AuthKey_${ASC_KEY_ID:?}.p8"
printf '%s\n' "${ASC_PRIVATE_KEY:?}" > "$ASC_KEY_PATH"
printf '%s' "${SIGNING_P12:?}" | base64 -D > "$keys/ci.p12"
printf '%s' "${SIGNING_PROFILE:?}" | base64 -D > "$keys/profile.mobileprovision"
unset ASC_PRIVATE_KEY SIGNING_P12 SIGNING_PROFILE

password=$(openssl rand -hex 32)
security create-keychain -p "$password" "$keychain"
security unlock-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security import "$keys/ci.p12" -k "$keychain" -P "${SIGNING_PASSWORD:?}" -T /usr/bin/codesign
unset SIGNING_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"

security cms -D -i "$keys/profile.mobileprovision" > "$keys/profile.plist"
uuid=$(plutil -extract UUID raw "$keys/profile.plist")
identifier=$(/usr/libexec/PlistBuddy -c 'Print :Entitlements:application-identifier' "$keys/profile.plist")
test "$identifier" = "$TEAM_ID.$BUNDLE_ID"
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$profiles"
profile_path="$profiles/$uuid.mobileprovision"
cp "$keys/profile.mobileprovision" "$profile_path"
cp scripts/TestFlight.plist "$keys/export.plist"
/usr/libexec/PlistBuddy -c "Add :provisioningProfiles:$BUNDLE_ID string $uuid" "$keys/export.plist"

xcodebuild -exportArchive -allowProvisioningUpdates \
  -archivePath "$RUNNER_TEMP/App.xcarchive" -exportPath "$RUNNER_TEMP/export" \
  -exportOptionsPlist "$keys/export.plist" \
  -authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" \
  -authenticationKeyIssuerID "${ASC_ISSUER_ID:?}"

node scripts/distribute.mjs
