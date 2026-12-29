#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/build-driver.sh
stage="$(mktemp -d "$PWD/build/input.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
ditto build/DictationInput.driver "$stage/DictationInput.driver"
pkgbuild --root "$stage" --identifier local.dji-vibe-mic.input.pkg --version "$(plutil -extract CFBundleShortVersionString raw Driver/Info.plist)" \
    --ownership recommended --install-location /Library/Audio/Plug-Ins/HAL \
    build/DictationInput.pkg
pkgutil --payload-files build/DictationInput.pkg
