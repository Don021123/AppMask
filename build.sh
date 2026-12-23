#!/usr/bin/env bash
set -euo pipefail

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
OUT_DIR="build"
OUT_DYLIB="${OUT_DIR}/AppMaskJailed.dylib"

mkdir -p "${OUT_DIR}"

echo "Using iPhoneOS SDK: ${SDK_PATH}"

xcrun -sdk iphoneos clang \
  -arch arm64 \
  -isysroot "${SDK_PATH}" \
  -miphoneos-version-min=15.0 \
  -dynamiclib \
  -fobjc-arc \
  -O2 \
  -Wall -Wno-deprecated-declarations \
  -install_name @rpath/AppMaskJailed.dylib \
  -framework Foundation \
  -framework UIKit \
  -framework CoreTelephony \
  -framework SystemConfiguration \
  src/fishhook_safe.c \
  src/AMConfig.m \
  src/AMHooks.m \
  src/AMSettingsViewController.m \
  src/Entry.m \
  -o "${OUT_DYLIB}"

# Ad-hoc sign so TrollFools can inspect and re-sign cleanly
if command -v ldid >/dev/null 2>&1; then
  ldid -S "${OUT_DYLIB}"
else
  codesign --force --sign - --timestamp=none "${OUT_DYLIB}"
fi

file "${OUT_DYLIB}"
otool -L "${OUT_DYLIB}"
ls -lh "${OUT_DYLIB}"
