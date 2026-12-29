#!/bin/bash
# Optional Blender 5.3 artwork regeneration. Never invoked during installation.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" == mini2 ]]; then
    mkdir -p build/Mini2 Resources/Mini2/Practice
    blender --background --factory-startup --disable-autoexec --python-exit-code 1 \
        --threads 8 -P Artwork/Transmitter.py -- --mini2 --output build/Mini2
    xcrun swift Artwork/Export.swift build/Mini2/Transmitter.png Resources/Mini2
    exit 0
fi
mkdir -p build/Art
# Both Finder sizes use the same camera, brushed plate and lighting.
blender --background --factory-startup --disable-autoexec --python-exit-code 1 \
    --threads 2 -P Artwork/Transmitter.py -- --output build/Art
xcrun swift Artwork/Export.swift build/Art/Transmitter.png
xcrun swift Scripts/Icon.swift build/Art/Preview.iconset Resources/Transmitter.png Resources/Transmitter-small.png
cp build/Art/Preview.iconset/icon_512x512.png Docs/Icon.png
