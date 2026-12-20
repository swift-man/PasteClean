#!/bin/bash
# Only called from the protected main release job.
set -euo pipefail
umask 077
token="${GH_TOKEN:?}"
unset GH_TOKEN
[[ "$GITHUB_REF" == refs/heads/main && "$(git rev-parse HEAD)" == "$GITHUB_SHA" ]] || { echo "Invalid release checkout" >&2; exit 1; }
work=$(mktemp -d "${RUNNER_TEMP:?}/testflight.XXXXXX")
keychain="$HOME/Library/Keychains/ci-signing.keychain-db"
lock_required=false
cleanup() {
  local result=$?
  if "$lock_required"; then
    security lock-keychain "$keychain" || { echo "::error::Keychain lock failed"; result=1; }
  fi
  rm -rf "$work" || { echo "::error::Temporary file cleanup failed"; result=1; }
  exit "$result"
}
trap cleanup EXIT
printf 'temp_name=%s\n' "${work##*/}" >> "${GITHUB_OUTPUT:?}"
trap 'exit 1' INT TERM
key="$work/AuthKey_${ASC_KEY_ID:?}.p8"
printf '%s' "${ASC_KEY_P8_BASE64:?}" | base64 -D > "$key"
openssl pkey -in "$key" -passin pass: -noout
lock_required=true
python3 .github/release/unlock_keychain.py "$keychain"
unset ASC_KEY_P8_BASE64 CI_KEYCHAIN_PASSWORD
auth=(-allowProvisioningUpdates -authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "${ASC_ISSUER_ID:?}")
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release \
  -destination "generic/platform=$PLATFORM" -derivedDataPath "$work/DerivedData" \
  -archivePath "$work/App.xcarchive" "${auth[@]}" CURRENT_PROJECT_VERSION="${BUILD_NUMBER:?}" archive
actual=$(plutil -extract ApplicationProperties.CFBundleIdentifier raw -o - "$work/App.xcarchive/Info.plist")
[[ "$actual" == "$BUNDLE_ID" ]] || { echo "::error::Unexpected bundle ID"; exit 1; }
info="$work/App.xcarchive/Info.plist"
[[ "$(plutil -extract ApplicationProperties.CFBundleVersion raw -o - "$info")" == "$BUILD_NUMBER" ]] || exit 1
version=$(plutil -extract ApplicationProperties.CFBundleShortVersionString raw -o - "$info")
[[ "$version" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]] || exit 1
echo "version=$version" >> "$GITHUB_OUTPUT"
api="repos/$GITHUB_REPOSITORY"
head=$(GH_TOKEN="$token" gh api "$api/git/ref/heads/main" --jq .object.sha)
[[ "$head" == "$GITHUB_SHA" ]] || { echo "::error::main moved before export"; exit 1; }
# Recheck after archiving before taking the create-only claim.
ref="tags/testflight-exported/$PLATFORM/${RECEIPT:?}"
exported=$(GH_TOKEN="$token" gh api "$api/git/matching-refs/$ref" --jq "[.[] | select(.ref == \"refs/$ref\")] | length")
[[ "$exported" == 0 ]] || { echo "::error::Existing export marker. Inspect TestFlight."; exit 1; }
GH_TOKEN="$token" gh api --method POST "$api/git/refs" \
  -f ref="refs/tags/testflight-upload/$PLATFORM/${RECEIPT:?}" -f sha="$GITHUB_SHA" --silent
PATH="/usr/bin:/bin:$PATH" xcodebuild -exportArchive -archivePath "$work/App.xcarchive" \
  -exportPath "$work/export" -exportOptionsPlist .github/release/ExportOptions.plist "${auth[@]}"
GH_TOKEN="$token" gh api --method POST "$api/git/refs" \
  -f ref="refs/tags/testflight-exported/$PLATFORM/${RECEIPT:?}" -f sha="$GITHUB_SHA" --silent
