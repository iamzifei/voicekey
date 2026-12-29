#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-release}"
if [[ "$EUID" == 0 ]]; then echo 'Build with your regular account, without sudo.' >&2; exit 1; fi
if [[ "$(uname -m)" != arm64 || "$(sw_vers -productVersion | cut -d. -f1)" -lt 26 ]]; then
    echo 'Requires Apple silicon and macOS 26 or later.' >&2; exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1 || ! xcrun --find clang >/dev/null 2>&1 ||
    [[ "$(xcrun --sdk macosx --show-sdk-version | cut -d. -f1)" -lt 26 ]]; then
    echo 'Install the macOS 26+ Command Line Tools (xcode-select --install).' >&2; exit 1
fi
release="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
driver_version="$(plutil -extract CFBundleShortVersionString raw Driver/Info.plist)"
if [[ -n "${2:-}" && "$2" != "$release" ]]; then echo 'Tap and source versions differ.' >&2; exit 1; fi
grep -Fqx "#define VM_DRIVER_VERSION \"$driver_version\"" Sources/MicAudio/include/MicAudio.h || {
    echo 'Inconsistent audio component versions.' >&2; exit 1
}
source_install=false
swift_args=(--disable-keychain)
if [[ "$mode" == homebrew ]]; then
    mode=release
    source_install=true
    # Homebrew runs the entire step in its own network-free sandbox. Avoid
    # nesting SwiftPM's sandbox and keep caches inside the staged source.
    unset SIGN_IDENTITY
    mkdir -p .build/home
    export HOME="$PWD/.build/home"
    export CLANG_MODULE_CACHE_PATH="$HOME/clang"
    swift_args+=(--disable-sandbox --cache-path "$HOME/cache" --config-path "$HOME/config" --security-path "$HOME/security")
fi
voice=false
case "$mode" in
    voice) voice=true; mode=release; output="build/Products.noindex/DJI VoiceKey.app" ;;
    voice-preview) voice=true; mode=debug; output="build/Products.noindex/VoicePreview.app" ;;
    voice-benchmark) voice=true; mode=release; output="build/Products.noindex/VoiceBench.app"
        swift_args+=(-Xswiftc -DVOICE_BENCHMARK) ;;
    release) output=build/Products.noindex/dji-vibe-mic.app ;;
    debug) output=build/Products.noindex/PanelPreview.app ;;
    *) echo "usage: $0 [voice|voice-preview|voice-benchmark|debug|release|homebrew]" >&2; exit 2 ;;
esac
mkdir -p build/Products.noindex
if [[ "$source_install" == true ]]; then
    echo "Building dji-vibe-mic · $release"
    if ! swift build -c "$mode" "${swift_args[@]}" --product dji-vibe-mic >build/compiler.log 2>&1; then
        tail -80 build/compiler.log >&2
        echo 'Build failed. Check free space and the installed Command Line Tools.' >&2
        exit 1
    fi
else
    swift build -c "$mode" "${swift_args[@]}" --product dji-vibe-mic
fi
products="$(swift build -c "$mode" "${swift_args[@]}" --show-bin-path)"
if [[ "$voice" == true ]]; then
    # Direct distribution includes the optional HAL bundle as nested code.
    # USB users never need to install a driver or run a privileged installer.
    ./Scripts/build-driver.sh
else
    ./Scripts/package-input.sh
fi
staging="$(mktemp -d "$PWD/build/app.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/dji-vibe-mic.app"
mkdir -p "$bundle/Contents/"{MacOS,Resources}
cp "$products/dji-vibe-mic" "$bundle/Contents/MacOS/"
cp Resources/Info.plist "$bundle/Contents/"
if [[ "$mode" == release ]]; then
    # Drop local source paths and debug symbols before the final signature.
    codesign --remove-signature "$bundle/Contents/MacOS/dji-vibe-mic"
    xcrun strip -S -x "$bundle/Contents/MacOS/dji-vibe-mic"
fi
if [[ "$mode" == debug ]]; then
    plutil -replace CFBundleIdentifier -string local.dji-vibe-mic.preview "$bundle/Contents/Info.plist"
fi
xcrun swiftc -O Scripts/Icon.swift -o "$staging/Draw"
art=Resources
if [[ "$voice" == true ]]; then art=Resources/Mini2; fi
"$staging/Draw" "$staging/AppIcon.iconset" "$art/Transmitter.png" "$art/Transmitter-small.png"
iconutil -c icns -o "$bundle/Contents/Resources/AppIcon.icns" "$staging/AppIcon.iconset"
cp LICENSE "$bundle/Contents/Resources/LICENSE.txt"
locales=(en zh-Hans ja ko)
if [[ "$voice" == true ]]; then locales=(zh-Hans); fi
for locale in "${locales[@]}"; do
    folder="$locale.lproj"
    plutil -lint "Resources/$folder/"*.strings >/dev/null
    mkdir "$bundle/Contents/Resources/$folder"
    cp "Resources/$folder/"{Localizable,InfoPlist}.strings "$bundle/Contents/Resources/$folder/"
done
mkdir "$bundle/Contents/Resources/Practice"
cp "$art"/Practice/{Transmitter.mesh,Rest.png,Down.png,Turn*.png} "$bundle/Contents/Resources/Practice/"

cp Vendor/liblc3/LICENSE "$bundle/Contents/Resources/liblc3-LICENSE.txt"
cp Vendor/liblc3/UPSTREAM.txt "$bundle/Contents/Resources/liblc3.txt"
if [[ "$voice" == true ]]; then
    # Keep the IME edition's identifier stable across local and signed builds.
    plist="$bundle/Contents/Info.plist"
    identifier=local.dji.voicekey
    if [[ "$1" != voice ]]; then identifier="$identifier.$1"; fi
    plutil -replace CFBundleIdentifier -string "$identifier" "$plist"
    plutil -replace CFBundleShortVersionString -string "0.4.0" "$plist"
    plutil -replace CFBundleVersion -string "5" "$plist"
    for key in CFBundleName CFBundleDisplayName CFBundleExecutable; do
        plutil -replace "$key" -string "DJI VoiceKey" "$plist"
    done
    mv "$bundle/Contents/MacOS/dji-vibe-mic" "$bundle/Contents/MacOS/DJI VoiceKey"
    if [[ "$1" == voice-preview ]]; then
        plutil -replace CFBundleDisplayName -string "VoiceKey 预览" "$plist"
        plutil -replace CFBundleName -string "VoiceKey 预览" "$plist"
    fi
    plutil -replace CFBundleDevelopmentRegion -string zh-Hans "$plist"
    plutil -replace CFBundleLocalizations -json '["zh-Hans"]' "$plist"
    mkdir -p "$bundle/Contents/PlugIns"
    ditto build/DictationInput.driver "$bundle/Contents/PlugIns/DictationInput.driver"
fi
# Timestamp both signatures for Developer ID. Local builds stay fully offline.
timestamp=--timestamp=none
if [[ "$voice" == true && -n "${VOICE_SIGN_IDENTITY:-}" ]]; then
    timestamp=--timestamp
    SIGN_IDENTITY="$VOICE_SIGN_IDENTITY"
    codesign --force --sign "$SIGN_IDENTITY" --timestamp --options runtime "$bundle/Contents/PlugIns/DictationInput.driver"
fi
codesign --force --sign "${SIGN_IDENTITY:--}" "$timestamp" --options runtime --entitlements Resources/Audio.entitlements "$bundle"
codesign --verify --deep --strict "$bundle"
plutil -lint "$bundle/Contents/Info.plist"
if [[ -e "$output" ]]; then mv "$output" "$staging/previous.app"; fi
mv "$bundle" "$output"
if [[ "$voice" == true ]]; then
    if [[ "$1" == voice ]]; then
        mkdir -p dist
        ditto -c -k --keepParent "$output" dist/DJI-VoiceKey.zip
        (cd dist && shasum -a 256 DJI-VoiceKey.zip > DJI-VoiceKey.sha256)
    fi
elif [[ "$mode" == release ]]; then
    delivery="$staging/Delivery.noindex"
    mkdir -p "$delivery"
    cp Scripts/Deploy.swift "$staging/main.swift"
    xcrun swiftc -swift-version 6 -O -target arm64-apple-macos26.0 "$staging/main.swift" \
        Sources/MenuApp/UpdateLease.swift -o "$delivery/Deploy"
    codesign --remove-signature "$delivery/Deploy"
    xcrun strip -S -x "$delivery/Deploy"
    codesign --force --sign - --timestamp=none --options runtime "$delivery/Deploy"
    codesign --verify --strict "$delivery/Deploy"
    ditto -c -k --keepParent "$output" "$delivery/Application.zip"
    cp build/DictationInput.pkg "$delivery/"
    shasum -a 256 build/DictationInput.pkg | awk '{print $1}' > "$delivery/Package.sha256"
    echo "$driver_version" > "$delivery/Driver.version"
    if [[ -e build/Delivery.noindex ]]; then mv build/Delivery.noindex "$staging/previous"; fi
    mv "$delivery" build/
    if [[ "$source_install" == false ]]; then
        mkdir -p dist
        ditto -c -k --keepParent build/Delivery.noindex dist/dji-vibe-mic.zip
        (cd dist && shasum -a 256 dji-vibe-mic.zip > SHA256SUMS)
    fi
fi
echo "$PWD/$output"
