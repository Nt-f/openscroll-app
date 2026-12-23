#!/bin/bash
# The macOS app for the site, from a `flutter build macos --config-only`: built
# by Xcode, signed with the team's Developer ID (in Apple's cloud, through an
# App Store Connect API key, so no certificate is kept here), notarized, and
# packed twice: a disk image to drag from, and a zip for the app's own updates.
#
#   macos/release.sh <out dir>       run in app/, in CI
#
# Without the key (a fork) it is signed ad hoc and not notarized, which is
# enough to see that it builds; a version's tag never settles for that.
set -euo pipefail

OUT=${1:?usage: release.sh <out dir>}
mkdir -p "$OUT"
WORK=build/macos/direct
APP=$WORK/OpenScroll.app
mkdir -p "$WORK"

signed=${ASC_KEY_P8:+yes}
if [[ -z $signed && ${GITHUB_REF_TYPE:-} == tag ]]; then echo "a release needs the App Store Connect key" >&2; exit 1; fi

# Ad hoc here, for the entitlements to be in the archive; the export signs it
# for good. Xcode leaves the hardened runtime off an ad hoc signature unless
# it is asked for by flag, and notarization requires it. The entitlements go
# by a setting only the app's target reads: one named here is every package's.
xcodebuild archive -quiet \
  -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$WORK/Runner.xcarchive" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- PROVISIONING_PROFILE_SPECIFIER= \
  APP_ENTITLEMENTS=Runner/Direct.entitlements \
  OTHER_CODE_SIGN_FLAGS='--options=runtime' DEVELOPMENT_TEAM="${TEAM:-}"

if [[ -n $signed ]]; then
  key=${RUNNER_TEMP:?}/DirectKey.p8
  trap 'rm -f "$key"' EXIT
  printf '%s' "$ASC_KEY_P8" >"$key"
  cat >"$WORK/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
</dict>
</plist>
PLIST
  xcodebuild -exportArchive -archivePath "$WORK/Runner.xcarchive" -exportPath "$WORK" \
    -exportOptionsPlist "$WORK/ExportOptions.plist" -allowProvisioningUpdates \
    -authenticationKeyPath "$key" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID"
else
  ditto "$WORK/Runner.xcarchive/Products/Applications/OpenScroll.app" "$APP"
fi

codesign --verify --deep --strict "$APP"
# In the sandbox it could not replace itself.
if codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -q app-sandbox; then echo "the app is sandboxed" >&2; exit 1; fi

notarize() { # file to send, thing to staple the ticket to
  local answer id
  answer=$(xcrun notarytool submit "$1" --key "$key" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" --wait --timeout 30m --output-format json) || true
  echo "$answer"
  id=$(plutil -extract id raw - <<<"$answer")
  if [[ $(plutil -extract status raw - <<<"$answer") != Accepted ]]; then
    xcrun notarytool log "$id" --key "$key" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID" >&2
    exit 1
  fi
  xcrun stapler staple "$2"
}

if [[ -n $signed ]]; then
  # The requirement the app holds an update to (MacInstaller.requirement).
  codesign --verify -R "=anchor apple generic and certificate leaf[subject.OU] = \"$TEAM\"" "$APP"
  ditto -c -k --keepParent "$APP" "$WORK/submit.zip"
  notarize "$WORK/submit.zip" "$APP"
fi
ditto -c -k --keepParent "$APP" "$OUT/OpenScroll-macOS.zip"

image=$WORK/image
mkdir -p "$image"
ditto "$APP" "$image/OpenScroll.app"
ln -sfn /Applications "$image/Applications"
hdiutil create -quiet -volname OpenScroll -srcfolder "$image" -fs HFS+ -format UDZO -ov "$OUT/OpenScroll-macOS.dmg"
if [[ -n $signed ]]; then notarize "$OUT/OpenScroll-macOS.dmg" "$OUT/OpenScroll-macOS.dmg"; fi
ls -l "$OUT"
