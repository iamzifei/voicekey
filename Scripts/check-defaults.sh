#!/bin/bash
# Read-only. Launch this before a manual connection, pause or dictation test.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcrun clang -std=c11 -Wall -Wextra -Werror -O2 Tests/Audio/WatchDefaults.c -framework CoreAudio -o build/WatchDefaults
exec build/WatchDefaults "$@"
