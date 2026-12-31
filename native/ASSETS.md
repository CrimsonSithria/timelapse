# Timelapse native asset credits

## Storm Run

The rescue launch, buoy, deck fittings and navigation lamps are original geometry built by Timelapse. The sky uses [Ocean View Lookout](https://polyhaven.com/a/ocean_view_lookout) from Poly Haven under [CC0](https://polyhaven.com/license). The game rotates the HDR panorama and adjusts the exposure and color for dusk.

## Aircraft

[de Havilland Canada Dhc 3 "Otter" with floats](https://sketchfab.com/3d-models/de-havilland-canada-dhc-3-otter-with-floats-d894595eba534fbdb8ad1a331bc47f8f) by [helijah](https://sketchfab.com/helijah), licensed under [Creative Commons Attribution 4.0 International](https://creativecommons.org/licenses/by/4.0/). The model, its paint and interior textures in the models directory and their appearance in rendered images and clips are adapted from this work.

Timelapse reorients and rescales the model, reduces the geometry of hidden engine and cabin parts, omits small instrument details, converts indexed textures to RGB and separates the propeller for animation. The renderer applies an orange rescue finish, panel seams, rivets and weathering. The original artist does not endorse this adaptation.

## Shore and cargo

These [CC0 assets from Poly Haven](https://polyhaven.com/license) are converted to a triangle list with the original UVs, surface normals and 2K diffuse, normal and combined occlusion, roughness and metallic maps.

- Rob Tuytel created [Coast Rocks 05](https://polyhaven.com/a/coast_rocks_05) and [Coastal Cliff 02](https://polyhaven.com/a/coastal_cliff_02). The native build simplifies the coastal scans for real-time ray tracing and places several copies at different scales.
- James Ray Cock modeled [Wooden Crate 02](https://polyhaven.com/a/wooden_crate_02), with graphic design by Jurita Burger.

Poly Haven also provides [Cape Hill](https://polyhaven.com/a/cape_hill), [Weathered Brown Planks](https://polyhaven.com/a/weathered_brown_planks) and [Rusty Iron 02](https://polyhaven.com/a/rusty_iron_02) under CC0.

## Optional mesh conversion

The repository includes ready-to-run data. Blender and FFmpeg are only used to regenerate it. The original conversion used Blender 5.2.3 and FFmpeg for palette PNG expansion.

1. Obtain the [artist's GLB from the Objaverse archive](https://huggingface.co/datasets/allenai/objaverse/resolve/main/glbs/000-016/d894595eba534fbdb8ad1a331bc47f8f.glb) and save it as `dist/imports/otter.glb`. The SHA-256 digest of the input is `32201a33305e532ddcb5b7c71d2da7157acc9a948d626162a93e1e1c4ba9150d`.
2. Get the 2K glTF packages linked above from Poly Haven. Place the three glTF files in `dist/imports` as `coast_rocks_05.gltf`, `coastal_cliff_02.gltf` and `wooden_crate_02.gltf`. Keep their relative binary and texture paths intact.
3. From the repository root run the following command.

```sh
blender --background --factory-startup --disable-autoexec --python-exit-code 1 \
  -P tools/bake_harbor.py -- dist/imports native/models
```

Each TLM1 file begins with the four-byte signature and a little-endian unsigned 32-bit triangle count. Each triangle has a 32-bit material index and three corners with position, normal and UV coordinates encoded as eight little-endian floats per corner.
