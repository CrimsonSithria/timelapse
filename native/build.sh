#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="dist"
if [[ "${1:-}" == "--qa" ]]; then out=dist/qa; shift; fi
mkdir -p "$out"
stage=$(mktemp -d "$out/stage.XXXXXX")
app="$stage/Timelapse.app"
res="$app/Contents/Resources"
exe="$app/Contents/MacOS/Timelapse"
mkdir -p "$res" "$app/Contents/MacOS" dist/Timelapse.iconset
flags=(-std=gnu17 -O3 -Wall -Wextra -fobjc-arc -arch arm64 -mmacosx-version-min=14.0)
xcrun clang "${flags[@]}" native/Engine.c native/Scene.c native/Audio.m native/Renderer.m native/Verify.m native/App.m \
    -framework Cocoa -framework CoreGraphics -framework QuartzCore -framework Metal -framework MetalKit \
    -framework AVFoundation -framework AVFAudio -o "$exe"
xcrun clang "${flags[@]}" native/Icon.m -framework Cocoa -o dist/icon
dist/icon dist/Timelapse.iconset
iconutil -c icns dist/Timelapse.iconset -o "$res/Timelapse.icns"
cp native/Info.plist "$app/Contents/"
cp native/Sizes.h native/Sim.metal native/Render.metal native/textures/ocean_view_lookout_4k.hdr native/textures/*.jpg "$res/"
mkdir -p "$res/models"
cp native/models/coast*.tlm native/models/coast*.jpg native/models/*.mesh "$res/models/"
cp native/sound/*.pcm native/ASSETS.md "$res/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
if [[ -e "$out/Timelapse.app" ]]; then mv "$out/Timelapse.app" "$stage/previous.app"; fi
mv "$app" "$out/Timelapse.app"
app="$out/Timelapse.app"
exe="$app/Contents/MacOS/Timelapse"
if [[ -e "$stage/previous.app" ]]; then rm -rf "$stage/previous.app"; fi
rmdir "$stage"
echo "Built $app"
case "${1:-}" in
    --verify|--stress) "$exe" "$1" "dist/${1#--}" ;;
    --run) open "$app" ;;
esac
