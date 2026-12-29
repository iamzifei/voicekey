#!/bin/bash
# Verify the exact app and HAL bundle from the ZIP. No installation, permissions
# or running audio devices are required.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# -eq 1 && "${1:-}" != --full ) ]]; then
    echo "Usage: $0 [--full]" >&2
    exit 2
fi
export SANITIZE=0
# The only property writer in the shipped code targets our virtual PCM
# property. The read-only audit tool in Tests is intentionally separate.
if grep -REn 'kAudioHardwarePropertyDefault|default(Input|Output|SystemOutput)Device|AVCaptureDevice\.default|setDefault(Input|Output)Device' Sources Driver; then
    echo 'Unexpected default audio device access' >&2
    exit 1
fi
test "$(grep -REh 'AudioObjectSetPropertyData[[:space:]]*\(' Sources Driver | wc -l | tr -d ' ')" = 1
grep -q 'AudioObjectSetPropertyData(device, &address' Sources/MicAudio/MicAudio.c
grep -q 'const AudioObjectPropertyAddress address = {VM_PCM,' Sources/MicAudio/MicAudio.c
# Keep timing-sensitive device fixtures off competing MainActor workloads.
swift test --disable-keychain --no-parallel
./Scripts/test-driver.sh
./Scripts/build.sh
(cd dist && shasum -a 256 -c SHA256SUMS)
stage="$(mktemp -d "$PWD/build/verify.XXXXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto -x -k dist/dji-vibe-mic.zip "$stage"
delivery="$stage/Delivery.noindex"
codesign --verify --strict "$delivery/Deploy"
ditto -x -k "$delivery/Application.zip" "$stage"
app="$stage/dji-vibe-mic.app"
resources="$app/Contents/Resources"
codesign --verify --deep --strict "$app"
for key in CFBundleDisplayName CFBundleName CFBundleExecutable; do
    test "$(plutil -extract "$key" raw "$app/Contents/Info.plist")" = dji-vibe-mic
done
test "$(plutil -extract LSUIElement raw "$app/Contents/Info.plist")" = true
test "$(plutil -extract CFBundleIconFile raw "$app/Contents/Info.plist")" = AppIcon.icns
iconutil -c iconset -o "$stage/AppIcon.iconset" "$resources/AppIcon.icns"
for side in 16 32 128 256 512; do
    for scale in 1 2; do
        suffix=""
        if [[ "$scale" == 2 ]]; then suffix="@2x"; fi
        icon="$stage/AppIcon.iconset/icon_${side}x${side}${suffix}.png"
        test -s "$icon"
        sips -g pixelWidth -g pixelHeight "$icon" | awk -v expected="$((side * scale))" \
            '/pixel(Width|Height):/ {if ($2 != expected) exit 1; ++n} END{if (n!=2) exit 1}'
    done
done
if grep -Eq 'dji-vibe-mic' Sources/MenuApp/{Panel,SettingsView,GlassTabs,Components,App}.swift; then
    echo 'Unexpected app name in window or panel' >&2
    exit 1
fi
cmp "$app/Contents/MacOS/dji-vibe-mic" build/Products.noindex/dji-vibe-mic.app/Contents/MacOS/dji-vibe-mic
cmp "$resources/LICENSE.txt" LICENSE
cmp "$stage/AppIcon.iconset/icon_512x512.png" Docs/Icon.png
for locale in en zh-Hans ja ko; do
    for table in Localizable InfoPlist; do
        cmp "Resources/$locale.lproj/$table.strings" "$resources/$locale.lproj/$table.strings"
    done
done
for asset in Resources/Practice/{Transmitter.mesh,Rest.png,Down.png,Turn*.png}; do
    cmp "$asset" "$resources/Practice/${asset##*/}"
done
cmp "$resources/liblc3-LICENSE.txt" Vendor/liblc3/LICENSE
test ! -e "$resources/DictationInput.pkg"
cmp "$delivery/DictationInput.pkg" build/DictationInput.pkg
echo "$(cat "$delivery/Package.sha256")  $delivery/DictationInput.pkg" | shasum -a 256 -c -
test "$(cat "$delivery/Driver.version")" = "$(plutil -extract CFBundleShortVersionString raw Driver/Info.plist)"
# Test the real file operations against a separately signed older fixture.
# No changes to /Applications, installed drivers or login items.
mkdir "$delivery"/{example,fixture}.noindex
fixture="$delivery/fixture.noindex/dji-vibe-mic.app"
ditto "$app" "$fixture"
plutil -replace CFBundleShortVersionString -string 0.0.1 "$fixture/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$fixture"
cp Scripts/Deploy.swift "$stage/main.swift"
xcrun swiftc -swift-version 6 -DDEPLOYMENT_TEST "$stage/main.swift" Sources/MenuApp/UpdateLease.swift \
    Tests/Deployment/Fixture.swift -o "$delivery/Exercise"
"$delivery/Exercise" "$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
pkgutil --expand-full "$delivery/DictationInput.pkg" "$stage/input"
grep -q 'install-location="/Library/Audio/Plug-Ins/HAL"' "$stage/input/PackageInfo"
test ! -e "$stage/input/Scripts"
test "$(ls -A "$stage/input/Payload")" = DictationInput.driver
driver="$stage/input/Payload/DictationInput.driver"
codesign --verify --strict "$driver"
cmp "$driver/Contents/MacOS/DictationInput" build/DictationInput.driver/Contents/MacOS/DictationInput
for binary in "$delivery/Deploy" "$app/Contents/MacOS/dji-vibe-mic" "$driver/Contents/MacOS/DictationInput"; do
    if LC_ALL=C grep -aqE '/Users/|/private/tmp/|ScreenCaptureKit' "$binary"; then
        echo "Found a local build path or debug-only dependency in the release" >&2
        exit 1
    fi
    otool -L "$binary" | awk 'NR > 1 && $1 !~ /^\/(System\/Library|usr\/lib)\// {
        print "Unexpected dependency:", $1
        exit 1
    }'
done
./build/Host "$driver"
echo 'PASS: archived application, driver, package layout and dependencies'

# Keep Mac builds and sanitizers local. Run each suite in sequence so the
# timing fixtures do not contend with another test process.
if [[ "${1:-}" == --full ]]; then
    ./Tests/check-voice-release.sh
    SANITIZE=address ./Scripts/test-driver.sh
    SANITIZE=thread ./Scripts/test-driver.sh
    swift test --disable-keychain --no-parallel -c release
    swift test --disable-keychain --no-parallel --scratch-path .build/Sanitized --sanitize address
    swift test --disable-keychain --no-parallel --scratch-path .build/ThreadSanitizer --sanitize thread
    echo 'PASS: local release, driver and application checks'
fi
