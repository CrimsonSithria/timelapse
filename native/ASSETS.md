# Storm Run art

The original rescue launch, flare raft, pier, buoy, flashlight and navigation lights are baked by [bake_launch.cpp](../tools/bake_launch.cpp). The game reads the bundled meshes directly. This optional art tool is the only C++ component. Each mesh is a triangle list of 64-byte vertices with position, normal, material and local coordinates.

Rebuild the models from the repository root with the following commands.

~~~sh
mkdir -p dist
xcrun clang++ -std=c++20 -O2 tools/bake_launch.cpp -o dist/bake-launch
dist/bake-launch
~~~

## Poly Haven

[Ocean View Lookout](https://polyhaven.com/a/ocean_view_lookout) supplies the HDR environment. The game rotates the sky and adjusts its exposure and color. The pier uses [Weathered Brown Planks](https://polyhaven.com/a/weathered_brown_planks) and [Rusty Iron 02](https://polyhaven.com/a/rusty_iron_02).

Rob Tuytel created the [Coast Rocks 05](https://polyhaven.com/a/coast_rocks_05) and [Coastal Cliff 02](https://polyhaven.com/a/coastal_cliff_02) scans. The game uses simplified geometry, the original UVs, surface normals and 2K diffuse, normal and combined occlusion, roughness and metallic maps. These Poly Haven assets are [CC0](https://polyhaven.com/license).

To regenerate the shoreline data, unpack the two 2K glTF packages into the directory named dist/imports. Keep the relative binary and texture paths intact. The original export used Blender 5.2.3.

~~~sh
blender --background --factory-startup --disable-autoexec --python-exit-code 1 \
  -P tools/bake_harbor.py -- dist/imports native/models
~~~

Each TLM1 file starts with the four-byte signature and a little-endian unsigned 32-bit triangle count. Each triangle contains a 32-bit material index and three corners with position, normal and UV coordinates encoded as eight little-endian floats per corner.

## Sound effects

The breaking surf and outboard engine are original effects generated for Storm Run using OpenAI Sound. Each loop uses a half-second equal-power crossfade. The bundled files use little-endian 16-bit stereo PCM at 48 kHz. The game mixes the sounds in real time according to beam activity, engine load and viewing direction.
