#!/bin/bash
# Builds a notarized, ready-to-download zip of the app (for GitHub releases or Homebrew), signed with your
# Developer ID through the Apple account you're logged into in Xcode. Run it with `make dist`.
#
# Needs: a paid Apple Developer team in Config/Local.xcconfig (DEVELOPMENT_TEAM = ...) and that team's
# account added in Xcode > Settings > Accounts. Xcode creates the Developer ID certificate if it's missing.
#
# Notarization is Apple's automatic malware check, not App Review: it usually takes a few minutes.
set -euo pipefail
cd "$(dirname "$0")/.."

APP_NAME="${APP_NAME:-$(sed -n 's/^APP_NAME[[:space:]]*=[[:space:]]*//p' Config/App.xcconfig)}"
TEAM="$(sed -n 's/^DEVELOPMENT_TEAM[[:space:]]*=[[:space:]]*//p' Config/Local.xcconfig 2>/dev/null | tail -1)"
VERSION="$(sed -n 's/^[[:space:]]*MARKETING_VERSION:[[:space:]]*"\{0,1\}\([^"]*\)"\{0,1\}/\1/p' project.yml | head -1)"

if [[ -z "$TEAM" ]]; then
    echo "No team: put 'DEVELOPMENT_TEAM = <your team id>' in Config/Local.xcconfig." >&2
    exit 1
fi

OUT="build/dist"
ARCHIVE="$OUT/$APP_NAME.xcarchive"
ZIP="$OUT/$APP_NAME-$VERSION.zip"
rm -rf "$OUT"
mkdir -p "$OUT"

echo "> Archiving $APP_NAME $VERSION..."
xcodebuild -project "$APP_NAME.xcodeproj" -scheme "$APP_NAME" -configuration Release \
    -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" archive -quiet

# Sign with the Developer ID certificate in the Keychain if there is one; otherwise let Xcode sign in the cloud
# (Xcode's cloud signing can fail with "returned an invalid signature": then create the certificate locally in
# Xcode > Settings > Accounts > Manage Certificates > + > Developer ID Application).
if security find-identity -v -p codesigning | grep -q "Developer ID Application: .*(${TEAM})"; then
    SIGNING="<key>signingStyle</key><string>manual</string>
    <key>signingCertificate</key><string>Developer ID Application</string>"
else
    SIGNING="<key>signingStyle</key><string>automatic</string>"
    echo "  (No Developer ID certificate in the Keychain: using Xcode's cloud signing.)"
fi

echo "> Signing with Developer ID and sending to Apple for notarization..."
cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>developer-id</string>
    <key>destination</key><string>upload</string>
    ${SIGNING}
    <key>teamID</key><string>$TEAM</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/ExportOptions.plist" \
    -exportPath "$OUT/upload" -allowProvisioningUpdates -quiet

echo "> Waiting for Apple (usually a few minutes; checks every 30 s, gives up after 30 min)..."
APP="$OUT/notarized/$APP_NAME.app"
last=""
for _ in $(seq 1 60); do
    if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$OUT/notarized" \
        >"$OUT/notarize.log" 2>&1 && [[ -d "$APP" ]]; then
        break
    fi
    msg="$(grep -m1 -i -E 'error|not|status' "$OUT/notarize.log" || true)"
    if [[ "$msg" != "$last" ]]; then echo "  $msg"; last="$msg"; fi
    sleep 30
done
if [[ ! -d "$APP" ]]; then
    echo "Not notarized yet. See $OUT/notarize.log, or Xcode > Window > Organizer > Archives." >&2
    echo "When Apple is done, run: xcodebuild -exportNotarizedApp -archivePath $ARCHIVE -exportPath $OUT/notarized" >&2
    exit 1
fi

echo "> Checking..."
xcrun stapler validate "$APP"
spctl --assess --type execute -vv "$APP"

ditto -c -k --keepParent "$APP" "$ZIP"
echo "OK: $ZIP is ready to upload to a GitHub release."
