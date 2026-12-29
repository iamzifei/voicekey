#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
output="$PWD/build"
flags=(-O2)
case "${SANITIZE:-0}" in
    0) ;;
    1|address)
        output="$output/asan"
        flags=(-O1 -g -fno-omit-frame-pointer "-fsanitize=undefined,address")
        export UBSAN_OPTIONS=halt_on_error=1
        ;;
    thread)
        output="$output/tsan"
        flags=(-O1 -g -fno-omit-frame-pointer -fsanitize=thread)
        export TSAN_OPTIONS=halt_on_error=1
        ;;
    *) echo "SANITIZE accepts 0, address, or thread" >&2; exit 2 ;;
esac
./Scripts/build-driver.sh "$output/DictationInput.driver" "${flags[@]}"
xcrun clang -std=c11 "${flags[@]}" -Wall -Wextra -Werror -I Sources/MicAudio/include \
    Tests/HAL/Host.c -framework CoreAudio -framework CoreFoundation -o "$output/Host"
"$output/Host" "$output/DictationInput.driver"
