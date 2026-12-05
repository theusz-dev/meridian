#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
root="$(pwd)"
output="$root/dist"
work="$root/.build/bundle"
app="$work/Meridian.app"
update_key="${MERIDIAN_UPDATE_PUBLIC_KEY:-}"
if [[ -n "$update_key" && ! "$update_key" =~ ^[A-Za-z0-9+/]{43}=$ ]]; then
    printf '%s\n' 'MERIDIAN_UPDATE_PUBLIC_KEY deve ser a chave pública EdDSA do Sparkle em Base64.' >&2
    exit 1
fi
sparkle="$(./Scripts/fetch-sparkle.sh)"
mkdir -p "$work" "$output"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks" "$work/ModuleCache"

sdk="$(xcrun --sdk macosx --show-sdk-path)"
for arch in arm64 x86_64; do
    xcrun swiftc -O -whole-module-optimization -Xfrontend -disable-sandbox -target "$arch-apple-macosx14.0" -sdk "$sdk" \
        -F "$sparkle" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
        -module-name Meridian -module-cache-path "$work/ModuleCache" Sources/Meridian/*.swift -o "$work/Meridian-$arch"
done
xcrun lipo -create "$work/Meridian-arm64" "$work/Meridian-x86_64" -output "$app/Contents/MacOS/Meridian"

CLANG_MODULE_CACHE_PATH="$work/ModuleCache" xcrun swift Scripts/MakeIcon.swift \
    Resources/AppIcon.png "$app/Contents/Resources/AppIcon.icns"
cp "$sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
cp Resources/Info.plist "$app/Contents/Info.plist"
if [[ -n "$update_key" ]]; then
    /usr/libexec/PlistBuddy -c "Add :SUPublicEDKey string $update_key" "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist"

framework="$app/Contents/Frameworks/Sparkle.framework"
ditto "$sparkle/Sparkle.framework" "$framework"
sparkle_version="$framework/Versions/Current"
for helper in "$sparkle_version/Autoupdate" "$sparkle_version/Updater.app" "$sparkle_version"/XPCServices/*.xpc; do
    codesign --force --sign - "$helper"
done
codesign --force --sign - "$framework"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

ditto -c -k --keepParent "$app" "$work/Meridian-macOS.zip"
mv "$work/Meridian-macOS.zip" "$output/Meridian-macOS.zip"
rm -rf "$output/Meridian.app"
mv "$app" "$output/Meridian.app"
printf '%s\n' "$output/Meridian.app" "$output/Meridian-macOS.zip"
