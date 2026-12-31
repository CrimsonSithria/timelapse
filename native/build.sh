#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="dist/Timelapse.app"
res="$app/Contents/Resources"
exe="$app/Contents/MacOS/Timelapse"
mkdir -p "$res" "$app/Contents/MacOS" dist/Timelapse.iconset
flags=(-std=c++20 -O3 -Wall -Wextra -fobjc-arc -arch arm64 -mmacosx-version-min=14.0)
xcrun clang++ "${flags[@]}" native/World.cpp native/Geometry.cpp native/MetalEngine.mm native/Verify.mm native/App.mm \
    -framework Cocoa -framework CoreGraphics -framework QuartzCore -framework Metal -framework MetalKit \
    -framework AVFoundation -framework AVFAudio -o "$exe"
xcrun clang++ "${flags[@]}" native/Icon.mm -framework Cocoa -o dist/icon
dist/icon dist/Timelapse.iconset
iconutil -c icns dist/Timelapse.iconset -o "$res/Timelapse.icns"
cp native/Info.plist "$app/Contents/"
cp native/Sizes.h native/Sim.metal native/Render.metal native/textures/cape_hill_4k.hdr native/textures/*.jpg "$res/"
mkdir -p "$res/models"
cp native/models/*.tlm native/models/*.jpg native/models/*.png "$res/models/"
cp native/ASSETS.md "$res/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
echo "Built $app"
case "${1:-}" in
    --verify|--stress) "$exe" "$1" "dist/${1#--}" ;;
    --run) open "$app" ;;
esac
