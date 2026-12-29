#!/bin/bash
# Check the public edition against its actual build metadata. Upstream's cask
# and installer are unrelated to the DMG distributed by this repository.
set -euo pipefail
cd "$(dirname "$0")/.."
version="$(awk '/plutil -replace CFBundleShortVersionString -string/ {gsub(/"/, "", $5); print $5}' Scripts/build.sh)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
url="https://github.com/iamzifei/voicekey/releases/download/v$version/VoiceKey-$version.dmg"
grep -Fq "($url)" README.md
grep -Fq "($url.sha256)" README.md
for file in Docs/VoiceKey.webp Docs/VoiceKey.zh-Hans.md Docs/Protocol.md LICENSE Vendor/liblc3/LICENSE; do
    test -s "$file"
    grep -Fq "($file)" README.md
done
grep -Fq 'DictationInput.driver' Docs/VoiceKey.zh-Hans.md
! grep -Fq 'DictationInput.pkg' Docs/VoiceKey.zh-Hans.md || exit 1
echo "PASS: VoiceKey $version download links, setup guide and licenses"
