#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
root="$(pwd)"
output="$root/dist"
work="$root/.build/bundle"
app="$work/Lume.app"
mkdir -p "$work" "$output"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$work/ModuleCache"

sdk="$(xcrun --sdk macosx --show-sdk-path)"
for arch in arm64 x86_64; do
    xcrun swiftc -O -whole-module-optimization -Xfrontend -disable-sandbox -target "$arch-apple-macosx14.0" -sdk "$sdk" \
        -module-name Lume -module-cache-path "$work/ModuleCache" Sources/Lume/*.swift -o "$work/Lume-$arch"
done
xcrun lipo -create "$work/Lume-arm64" "$work/Lume-x86_64" -output "$app/Contents/MacOS/Lume"

CLANG_MODULE_CACHE_PATH="$work/ModuleCache" xcrun swift Scripts/MakeIcon.swift "$app/Contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"

ditto -c -k --keepParent "$app" "$work/Lume-macOS.zip"
mv "$work/Lume-macOS.zip" "$output/Lume-macOS.zip"
rm -rf "$output/Lume.app"
mv "$app" "$output/Lume.app"
printf '%s\n' "$output/Lume.app" "$output/Lume-macOS.zip"
