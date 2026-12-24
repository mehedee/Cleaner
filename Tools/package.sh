#!/bin/zsh
# Tests, builds, signs and packages Cleaner. Output: build/Cleaner-<version>.dmg
# To notarize as well, set NOTARY_PROFILE to a profile saved with `xcrun notarytool store-credentials`.
# Also makes build/update/appcast.xml, the signed list that installed copies read. Attach both files to the release.
set -euo pipefail
cd "${0:h}/.."
version=$(sed -n 's/.*CFBundleShortVersionString: "\(.*\)"/\1/p' project.yml)
notes="docs/release-notes/$version.md"
[[ -f "$notes" ]] || { echo "Write $notes first."; exit 1 }
(cd Packages/CleanerCore && swift test >/dev/null)
xcodegen generate >/dev/null
rm -rf build/release build/stage build/update
mkdir -p build/stage build/update
xcodebuild -project Cleaner.xcodeproj -scheme Cleaner -configuration Release -derivedDataPath build/release \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build > build/release.log 2>&1 || { grep error: build/release.log; exit 1 }
ditto build/release/Build/Products/Release/Cleaner.app build/stage/Cleaner.app
app=build/stage/Cleaner.app
sparkle="$app/Contents/Frameworks/Sparkle.framework"
tools=build/release/SourcePackages/artifacts/sparkle/Sparkle/bin
key=$("$tools/generate_keys" --account com.mehedee.cleaner -p)
[[ "$key" == "$(defaults read "$PWD/$app/Contents/Info.plist" SUPublicEDKey)" ]] || { echo "The update key in the Keychain does not match the app."; exit 1 }
# From the inside out, so each signature covers the ones within it.
for part in "$sparkle"/Versions/Current/{XPCServices/*.xpc,Autoupdate,Updater.app} "$sparkle"; do
  codesign --force --options runtime --timestamp --preserve-metadata=entitlements --sign "Developer ID Application" "$part"
done
# The app keeps no entitlements: Xcode adds one for debugging, which notarization refuses.
codesign --force --options runtime --timestamp --sign "Developer ID Application" "$app"
codesign --verify --strict --deep build/stage/Cleaner.app
ln -s /Applications build/stage/Applications
dmg="build/Cleaner-$version.dmg"
rm -f "$dmg"
hdiutil create -volname Cleaner -srcfolder build/stage -fs APFS -format ULFO "$dmg" >/dev/null
codesign --force --timestamp --sign "Developer ID Application" "$dmg"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$dmg"
fi
ditto "$dmg" "build/update/${dmg:t}"
cp "$notes" "build/update/${${dmg:t}:r}.md"
"$tools/generate_appcast" --account com.mehedee.cleaner --maximum-deltas 0 --embed-release-notes \
  --download-url-prefix "https://github.com/mehedee/Cleaner/releases/download/v$version/" --link "https://github.com/mehedee/Cleaner/releases" build/update
"$tools/sign_update" --account com.mehedee.cleaner --verify build/update/appcast.xml
echo "$dmg"
echo build/update/appcast.xml
