#!/bin/zsh
# Run after publishing a release. Points the Homebrew cask at it now instead of at the next six-hourly check.
set -euo pipefail
cd "${0:h}/.."
tap=repos/madebyghost/homebrew-tap
version=$(sed -n 's/.*CFBundleShortVersionString: "\(.*\)"/\1/p' project.yml)
latest=$(gh api repos/mehedee/Cleaner/releases/latest --jq .tag_name)
[[ "$latest" == "v$version" ]] || { echo "The latest release is $latest, not v$version. Publish it first."; exit 1 }
# GitHub turns a timed job off after 60 days without activity in its repository.
gh api -X PUT "$tap/actions/workflows/update.yml/enable"
gh api -X POST "$tap/actions/workflows/update.yml/dispatches" -f ref=main
for _ in {1..30}; do
  cask=$(gh api -H "Accept: application/vnd.github.raw" "$tap/contents/Casks/cleaner.rb")
  [[ "$cask" == *"version \"$version\""* ]] && { echo "Homebrew has Cleaner $version."; exit 0 }
  sleep 5
done
echo "Homebrew does not have $version yet. See https://github.com/madebyghost/homebrew-tap/actions"
exit 1
