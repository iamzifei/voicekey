#!/bin/bash
# Opt-in. Run with the app paused, dictation stopped, and the driver loaded.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcrun clang -std=c11 -O2 -Wall -Wextra -Werror -Wno-unused-parameter \
    -I Sources/MicAudio/include -I Vendor/liblc3/include -I Vendor/liblc3/src \
    Tests/Audio/LiveInput.c Sources/MicAudio/MicAudio.c Vendor/liblc3/src/*.c \
    -framework CoreAudio -framework CoreFoundation -o build/LiveInput
exec build/LiveInput "$@"
