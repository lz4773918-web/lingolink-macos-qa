#!/bin/bash
set -euo pipefail

# Run on a macOS build machine with the Developer ID identity in its keychain.
[[ "$(uname -s)" == Darwin ]]
candidate="${1:?Pass the Apple Silicon candidate ZIP}"
output="${2:?Pass an absolute output DMG path}"
: "${LINGOLINK_SIGN_IDENTITY:?Set a Developer ID Application identity}"
: "${LINGOLINK_NOTARY_PROFILE:?Set the saved notarytool keychain profile name}"
[[ "$output" == /* && ! -e "$output" ]]
[[ "$LINGOLINK_SIGN_IDENTITY" == "Developer ID Application: "* ]]

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
ditto -x -k "$candidate" "$work"
app="$work/LingoLink.app"
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" |
  grep -qx 'app.lingolink.desktop'

sign() {
  local item="$1" entitlements="$work/entitlements.plist"
  if codesign -d --entitlements - "$item" >"$entitlements" 2>/dev/null &&
    [[ -s "$entitlements" ]] && plutil -lint "$entitlements" >/dev/null; then
    codesign --force --options runtime --timestamp --sign "$LINGOLINK_SIGN_IDENTITY" --entitlements "$entitlements" "$item"
  else
    codesign --force --options runtime --timestamp --sign "$LINGOLINK_SIGN_IDENTITY" "$item"
  fi
}

while IFS= read -r -d '' item; do
  sign "$item"
done < <(find "$app/Contents" -depth \( -type d \( -name '*.app' -o -name '*.framework' -o -name '*.xpc' \) -o -type f \( -name '*.dylib' -o -name '*.node' \) \) -print0)
sign "$app"
codesign --verify --deep --strict "$app"

mkdir "$work/image"
mv "$app" "$work/image/LingoLink.app"
ln -s /Applications "$work/image/Applications"
hdiutil create -volname LingoLink -srcfolder "$work/image" -format UDZO "$output"
codesign --sign "$LINGOLINK_SIGN_IDENTITY" --timestamp "$output"
notary_args=(--keychain-profile "$LINGOLINK_NOTARY_PROFILE")
if [[ -n "${LINGOLINK_NOTARY_KEYCHAIN:-}" ]]; then
  notary_args+=(--keychain "$LINGOLINK_NOTARY_KEYCHAIN")
fi
xcrun notarytool submit "$output" "${notary_args[@]}" --wait
xcrun stapler staple "$output"
xcrun stapler validate "$output"
hdiutil verify "$output"
spctl --assess --type open --context context:primary-signature --verbose "$output"
