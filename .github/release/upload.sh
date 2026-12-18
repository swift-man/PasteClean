#!/bin/bash
# Only called from the protected main release job, after claiming this platform and SHA.
set -euo pipefail
umask 077
[[ "$GITHUB_REF" == refs/heads/main && "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]]
work=$(mktemp -d "${RUNNER_TEMP:?}/testflight.XXXXXX")
keychain="$HOME/Library/Keychains/ci-signing.keychain-db"
unlocked=false
cleanup() {
  rm -rf "$work"
  if "$unlocked"; then security lock-keychain "$keychain"; fi
}
trap cleanup EXIT
trap 'exit 1' INT TERM
key="$work/AuthKey_${ASC_KEY_ID:?}.p8"
printf '%s' "${ASC_KEY_P8_BASE64:?}" | base64 -D > "$key"
openssl pkey -in "$key" -passin pass: -noout
python3 .github/release/unlock_keychain.py "$keychain"
unlocked=true
unset ASC_KEY_P8_BASE64 CI_KEYCHAIN_PASSWORD
auth=(-allowProvisioningUpdates -authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "${ASC_ISSUER_ID:?}")
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -destination "generic/platform=$PLATFORM" -derivedDataPath "$work/DerivedData" \
  -archivePath "$work/App.xcarchive" "${auth[@]}" archive
actual=$(plutil -extract ApplicationProperties.CFBundleIdentifier raw -o - "$work/App.xcarchive/Info.plist")
[[ "$actual" == "$BUNDLE_ID" ]] || { echo "::error::Unexpected bundle ID"; exit 1; }
PATH="/usr/bin:/bin:$PATH" xcodebuild -exportArchive -archivePath "$work/App.xcarchive" \
  -exportPath "$work/export" -exportOptionsPlist .github/release/ExportOptions.plist "${auth[@]}"
