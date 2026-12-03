#!/bin/bash
set -euo pipefail

usage() {
  echo 'Использование: bash export-ipa.sh registered|testflight TEAM_ID BUNDLE_ID НОМЕР_СБОРКИ НОВАЯ_ПАПКА' >&2
  exit 2
}
[[ $# -eq 5 ]] || usage
case "$1" in
  registered) method=release-testing ;;
  testflight) method=app-store-connect ;;
  *) usage ;;
esac
team=$2
bundle=$3
build=$4
dest=$5
[[ $team =~ ^[A-Z0-9]{10}$ && $bundle =~ ^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$ && $build =~ ^[1-9][0-9]{0,3}(\.[0-9]{1,2}){0,2}$ && -n $dest ]] || usage
[[ $dest = /* ]] || dest="$PWD/$dest"
root=$(cd "$(dirname "$0")/../.." && pwd)
[[ -f "$root/mobile/ios/Bastion.xcodeproj/project.pbxproj" ]] || { echo 'Не найден проект Bastion.' >&2; exit 1; }
for tool in xcodebuild codesign security ditto python3; do
  command -v "$tool" >/dev/null || { echo "Для экспорта требуется macOS с Xcode ($tool)." >&2; exit 1; }
done
[[ ! -e "$dest" && ! -L "$dest" ]] || { echo 'Выбери новую папку для результата.' >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
style=automatic
archive_sign=( -allowProvisioningUpdates CODE_SIGN_STYLE=Automatic )
export_sign=( -allowProvisioningUpdates )
profile="${BASTION_IOS_PROFILE_UUID:-}"
identity="${BASTION_IOS_CERT_SHA1:-}"
if [[ -n $profile || -n $identity ]]; then
  [[ $profile =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ && $identity =~ ^[[:xdigit:]]{40}$ ]] || usage
  style=manual
  archive_sign=( CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$identity" "PROVISIONING_PROFILE_SPECIFIER=$profile" )
  export_sign=()
fi
cat > "$work/export.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>method</key><string>$method</string>
  <key>destination</key><string>export</string>
  <key>teamID</key><string>$team</string>
  <key>signingStyle</key><string>$style</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
if [[ $style == manual ]]; then
  /usr/libexec/PlistBuddy -c "Add :signingCertificate string $identity" "$work/export.plist"
  /usr/libexec/PlistBuddy -c "Add :provisioningProfiles dict" "$work/export.plist"
  /usr/libexec/PlistBuddy -c "Add :provisioningProfiles:$bundle string $profile" "$work/export.plist"
fi
xcodebuild archive -project "$root/mobile/ios/Bastion.xcodeproj" -scheme Bastion \
  -configuration Release -destination 'generic/platform=iOS' -archivePath "$work/Bastion.xcarchive" \
  "${archive_sign[@]}" DEVELOPMENT_TEAM="$team" PRODUCT_BUNDLE_IDENTIFIER="$bundle" \
  CURRENT_PROJECT_VERSION="$build"
xcodebuild -exportArchive -archivePath "$work/Bastion.xcarchive" -exportPath "$work/export" \
  -exportOptionsPlist "$work/export.plist" ${export_sign[@]+"${export_sign[@]}"}

ipas=("$work"/export/*.ipa)
[[ ${#ipas[@]} -eq 1 && -f "${ipas[0]}" ]] || { echo 'Xcode не вернул один IPA.' >&2; exit 1; }
ditto -x -k "${ipas[0]}" "$work/check"
app="$work/check/Payload/Bastion.app"
codesign --verify --deep --strict "$app"
security cms -D -i "$app/embedded.mobileprovision" > "$work/profile.plist"
codesign -d --entitlements :- "$app" > "$work/entitlements.plist"
python3 "$root/tools/ios-release/verify-profile.py" "$work" "$method" "$team" "$bundle" "$build"
mkdir -p "$(dirname "$dest")"
mkdir "$dest"
mv "${ipas[0]}" "$dest/Bastion-$1.ipa"
echo "Готово: $dest/Bastion-$1.ipa"
