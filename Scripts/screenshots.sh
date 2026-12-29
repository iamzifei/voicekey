#!/bin/bash
# Export only the preview app's own windows with isolated preferences and no devices.
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/build.sh debug
dest="${1:-$PWD/Docs/Screenshots}"
for lang in zh-Hans en ja ko; do
    case "$lang" in
        zh-Hans) region=zh_CN; folder="$dest" ;;
        en) region=en_US; folder="$dest/en" ;;
        ja) region=ja_JP; folder="$dest/ja" ;;
        ko) region=ko_KR; folder="$dest/ko" ;;
    esac
    build/Products.noindex/PanelPreview.app/Contents/MacOS/dji-vibe-mic \
        -AppleLanguages "($lang)" -AppleLocale "$region" --snapshots "$folder"
    for page in Menu Device Shortcuts Practice; do
        test -s "$folder/$page.png" && test -s "$folder/$page-dark.png" || exit 1
    done
done
