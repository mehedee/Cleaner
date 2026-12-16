#!/bin/zsh
# Tests, builds, signs and packages Cleaner. Output: build/Cleaner-<version>.dmg
# To notarize as well, set NOTARY_PROFILE to a profile saved with `xcrun notarytool store-credentials`.
set -euo pipefail
cd "${0:h}/.."
(cd Packages/CleanerCore && swift test >/dev/null)
xcodegen generate >/dev/null
rm -rf build/release build/stage
xcodebuild -project Cleaner.xcodeproj -scheme Cleaner -configuration Release -derivedDataPath build/release \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build > build/release.log 2>&1 || { grep error: build/release.log; exit 1 }
mkdir -p build/stage
ditto build/release/Build/Products/Release/Cleaner.app build/stage/Cleaner.app
codesign --force --options runtime --timestamp --sign "Developer ID Application" build/stage/Cleaner.app
codesign --verify --strict --deep build/stage/Cleaner.app
ln -s /Applications build/stage/Applications
version=$(defaults read "$PWD/build/stage/Cleaner.app/Contents/Info.plist" CFBundleShortVersionString)
dmg="build/Cleaner-$version.dmg"
rm -f "$dmg"
hdiutil create -volname Cleaner -srcfolder build/stage -fs APFS -format ULFO "$dmg" >/dev/null
codesign --force --timestamp --sign "Developer ID Application" "$dmg"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$dmg"
fi
echo "$dmg"
