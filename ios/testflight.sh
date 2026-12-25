#!/usr/bin/env bash
# Signs the app and uploads it to TestFlight for internal testers. For
# .github/workflows/testflight.yml, which sets the variables.
set -euo pipefail
umask 077
cd "$(dirname "$0")"
: "${BUILD_NUMBER:?}" "${P12:?}" "${P12_PASSWORD:?}" "${APP_PROFILE:?}" "${TUNNEL_PROFILE:?}" "${API_KEY_ID:?}" "${API_KEY:?}"

work=$(mktemp -d)
keychain=$work/signing.keychain-db
profiles="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
app_profile=$profiles/tincr-app.mobileprovision
tunnel_profile=$profiles/tincr-tunnel.mobileprovision
cleanup() {
  security delete-keychain "$keychain" || true
  rm -rf "$work" "$app_profile" "$tunnel_profile"
}
trap cleanup EXIT

mkdir -p "$profiles"
base64 --decode <<<"$APP_PROFILE" >"$app_profile"
base64 --decode <<<"$TUNNEL_PROFILE" >"$tunnel_profile"
base64 --decode <<<"$P12" >"$work/signing.p12"
echo "$API_KEY" >"$work/AuthKey_$API_KEY_ID.p8"

password=$(openssl rand -hex 16)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -t 3600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/signing.p12" -k "$keychain" -P "$P12_PASSWORD" -T /usr/bin/codesign
# Else codesign asks for the password in a window.
security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" >/dev/null
# xcodebuild looks for the key only in listed keychains.
{
  echo "$keychain"
  security list-keychains -d user | tr -d '"' | sed 's/^ *//'
} | tr '\n' '\0' | xargs -0 security list-keychains -d user -s

profile() {
  security cms -D -k "$keychain" -i "$1" | plutil -extract "$2" raw -o - -
}
team=$(profile "$app_profile" TeamIdentifier.0)
app_uuid=$(profile "$app_profile" UUID)
tunnel_uuid=$(profile "$tunnel_profile" UUID)

archive=$work/Tincr.xcarchive
# The secrets are in files now, no program below needs them.
unset P12 P12_PASSWORD APP_PROFILE TUNNEL_PROFILE API_KEY
xcodebuild archive -project Tincr.xcodeproj -scheme Tincr \
  -destination generic/platform=iOS -archivePath "$archive" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Apple Distribution" DEVELOPMENT_TEAM="$team" \
  APP_PROFILE="$app_uuid" TUNNEL_PROFILE="$tunnel_uuid" CURRENT_PROJECT_VERSION="$BUILD_NUMBER"

id=$(plutil -extract CFBundleIdentifier raw -o - "$archive/Products/Applications/Tincr.app/Info.plist")
cat >"$work/options.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>app-store-connect</string>
	<key>testFlightInternalTestingOnly</key><true/>
	<key>manageAppVersionAndBuildNumber</key><false/>
	<key>teamID</key><string>$team</string>
	<key>signingStyle</key><string>manual</string>
	<key>signingCertificate</key><string>Apple Distribution</string>
	<key>provisioningProfiles</key>
	<dict>
		<key>$id</key><string>$app_uuid</string>
		<key>$id.tunnel</key><string>$tunnel_uuid</string>
	</dict>
</dict>
</plist>
EOF
xcodebuild -exportArchive -archivePath "$archive" -exportPath "$work/export" -exportOptionsPlist "$work/options.plist"

# The key of a user has no issuer, but altool wants one.
API_PRIVATE_KEYS_DIR=$work xcrun altool --upload-app -t ios -f "$work/export/Tincr.ipa" \
  --api-key "$API_KEY_ID" --api-issuer "$API_KEY_ID" --api-key-subject user 2>&1 | tee "$work/upload.log"
# altool can end with 0 after errors.
grep -q "UPLOAD SUCCEEDED" "$work/upload.log"
