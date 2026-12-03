#!/bin/bash
# Called only on an ephemeral GitHub-hosted Mac.
set -euo pipefail
umask 077
: "${RUNNER_TEMP:?}" "${APPLE_CERTIFICATE_P12_BASE64:?}" "${APPLE_CERTIFICATE_PASSWORD:?}" "${APPLE_APPSTORE_PROFILE_BASE64:?}"
[[ $# -eq 2 ]] || exit 2
work=$(mktemp -d "$RUNNER_TEMP/bastion-sign.XXXXXX")
keychain="$work/signing.keychain-db"
profile_path=''
cleanup() {
  [[ -z $profile_path ]] || rm -f "$profile_path"
  security delete-keychain "$keychain" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
printf '%s' "$APPLE_CERTIFICATE_P12_BASE64" | base64 -D > "$work/identity.p12"
printf '%s' "$APPLE_APPSTORE_PROFILE_BASE64" | base64 -D > "$work/profile.mobileprovision"
unset APPLE_CERTIFICATE_P12_BASE64 APPLE_APPSTORE_PROFILE_BASE64
password=$(openssl rand -hex 32)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/identity.p12" -P "$APPLE_CERTIFICATE_PASSWORD" -k "$keychain" -T /usr/bin/codesign >/dev/null
unset APPLE_CERTIFICATE_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
security list-keychains -d user -s "$keychain" "$HOME/Library/Keychains/login.keychain-db"
security cms -D -i "$work/profile.mobileprovision" > "$work/profile.plist"
security find-identity -v -p codesigning "$keychain" > "$work/identities"
python3 "$(dirname "$0")/profile-settings.py" "$work" > "$work/settings"
read -r team bundle uuid identity < "$work/settings"
dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$dir"
[[ ! -e "$dir/$uuid.mobileprovision" ]] || { echo 'Profile UUID already present on runner.' >&2; exit 1; }
profile_path="$dir/$uuid.mobileprovision"
cp "$work/profile.mobileprovision" "$profile_path"
export BASTION_IOS_PROFILE_UUID="$uuid" BASTION_IOS_CERT_SHA1="$identity"
bash "$(dirname "$0")/export-ipa.sh" testflight "$team" "$bundle" "$1" "$2"
