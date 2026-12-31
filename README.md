# Timelapse

Time advances only inside your flashlight beam. Guide a rescue launch through a breaking wave in **Storm Run**, or switch to three floatplane missions at sunset.

![Storm Run in the Metal renderer, with spray breaking over the wheelhouse](docs/storm-run.jpg)

## Run the Mac game

Use an Apple Silicon Mac with Metal ray tracing support, macOS 14 or newer and the Xcode command-line tools. This project was tested on an M5 Pro. The build uses C++20, Apple frameworks and the system Metal shader compiler. It needs no game engine installation, package manager, accounts or network calls at runtime.

```sh
git clone https://github.com/CrimsonSithria/timelapse.git
cd timelapse
./native/build.sh --run
```

The build produces a locally signed `dist/Timelapse.app`. The application bundles all art and shaders. Shader compilation happens on the device at startup. The build has no Developer ID signature or notarization.

## Play

**Storm Run** opens first. Click to start, then hold the light on the red buoy to your right until the lamp turns green. Aim at the wheelhouse and follow the boat out of the channel. Release the beam to freeze the spray. The boat waits for the channel signal before it moves.

**Press B** to return to the other scenario's start screen. Switching resets the current run.

![A native Metal frame with the rescue floatplane, suspended wave and burning drums](docs/metal-harbor.jpg)

**Floatplane missions** begin at Breakwater. Hold the beam on the aircraft cabin or engine to advance the flight. Release it to freeze the plane. On the second and third flights, aim at each hanging load and lift it. Release the light while the load is high, then use a focused beam to avoid restarting its motor as the plane passes under it.

To see the impact up close, light the water just above the rear cabin where the wing meets the fuselage. Release the beam mid-splash and walk sideways to see the frozen droplets from another angle.

Press **E** to explore the frozen harbor with the boat or aircraft parked. Sweep the beam across the curling wave, follow individual objects as they fall or light the fire on the floating platform in the floatplane missions. Walk back along the dock to find the sand and reeds.

| Action | Mac controls |
| --- | --- |
| Switch between Storm Run and the floatplane missions | B |
| Aim | Mouse or arrow keys |
| Shine | Hold left click or Space |
| Focus | Hold Shift or right mouse while shining |
| Walk | W A S D |
| Pause or resume | Escape or P |
| Restart current mission | R |
| Switch between mission and exploration | E |
| Toggle fullscreen, sound or GPU statistics | F, M or I |

## The harbor

The rescue launch is an original 3D model generated in [Geometry.cpp](native/Geometry.cpp). The boat follows a scripted course with pitch, heave and roll. The flared bow and wheelhouse deflect water particles in the flashlight beam. A second channel in the ocean time map records foam from the hull and the motors. The searchlight scatters in the mist and the buoy casts colored reflections on the water.

The DHC-3 Otter has an animated propeller, a modeled cabin and a radial engine. Simplified moving collision surfaces cover the fuselage, main wing, tail and floats. The solver interpolates the aircraft pose at each fluid step. It uses the relative velocity of the water and the moving surface to distinguish glancing contact from an impact that scatters spray. Coast scans and maritime crates carry their original texture coordinates, with wetness and roughness responding to the waterline. The renderer retains the scan vertices across frames and refits the ray-tracing acceleration structure between rebuilds.

## Engine

The native game always runs at its highest settings. It simulates 10,000,000 water particles and 1,161,216 fire cells, and fits the drawable within 1920 × 1200 while preserving the window aspect ratio. There is no automatic quality reduction. When the scene and camera stop moving, the renderer combines 16 samples per pixel and then idles. Movement, resizing and flashlight input reset the accumulation.

The native [C++ simulation](native/World.cpp) advances in 1/120 s steps. Angular falloff gives each sample a local step that reaches zero outside the flashlight cone. The aircraft follows a flight curve, with rigid, buoyant debris, motorized cargo, animated foliage and footprints in a sand height field.

The [Metal simulation](native/Sim.metal) transfers mass and momentum to a 160 × 96 × 112 grid, samples pressure gradients and viscosity, and integrates the water particles. The grid retains frozen particles and updates the mass and momentum of moving particles. It tracks sheets and dispersed spray separately. Droplets experience size-dependent drag and can splash again when they hit the sea. Water velocity transports a separate aeration field that forms and dissipates foam. A 112 × 144 × 72 volume models advected fuel, heat and smoke. It applies buoyancy, turbulent forcing and six pressure iterations per active step.

The [renderer](native/Render.metal) traces camera, shadow, occlusion, reflection and refraction rays against triangle geometry. Each scenario uses its own 4K HDR environment for the sky, diffuse lighting and glossy reflections. The renderer uses GGX highlights, short-range diffuse bounces, thin-lens sampling and a finite solar disk for soft shadows. Refracted rays march through the breaking sheet. The renderer estimates optical depth along the view and sunlight directions from particle density and integrates flame emission and smoke absorption through the gas volume. The renderer integrates mist along the camera ray and shades wet paint near the water. It tone maps the HDR image and adds depth-tested droplets that stretch along their projected velocity. [MetalEngine.mm](native/MetalEngine.mm) owns GPU scheduling and buffers. [App.mm](native/App.mm) provides the macOS window, input, HUD and synthesized sound.

The breaking wave starts mid-impact with a procedurally seeded plunging crest, an incoming swell and airborne spray. It uses a bounded grid. All particles participate in the water solver. A subset supplies visible spray points. The open ocean uses the same wave spectrum for particle contact and ray intersections. The beam controls time by angle and range. Liquid and spray attenuate the beam for particles and foam deeper in the wave. Solid geometry shadows do not stop the time field. The fixed step is independent of the presentation rate. The game caps catch-up at four ticks per rendered frame, so heavy loads can slow time.

## Verify

```sh
./native/build.sh --verify
./native/build.sh --stress
```

The test executable checks the buoy, channel clearance, hull spray and replay in Storm Run. It also runs all three floatplane rescue paths, collision and retry checks, checks sand and rigid-body motion, and reads back GPU data to verify water motion, freezing, fire locality and reset. It checks that still-frame refinement leaves the simulation frozen and clears its history on the next first sample. The tests check the aircraft paint, foam locality and the incremental grid against a full particle scatter. The impact test tracks particles converted into spray by contact with the moving Otter, verifies the frozen state after the beam is released and saves `impact.png`. The stress run also measures four simulation steps per frame. It writes actual offscreen renders to `dist/verify` or `dist/stress` and reports frame timings. Use `MTL_DEBUG_LAYER=1` for Metal API validation.

## Browser edition

The original [WebGL prototype](docs/breakwater.jpg) and its [build plan](PLAN.md) remain available. With Node.js and npm installed, run `npm ci` and `npm run build`, then open `dist/Timelapse.html`. Run `npm test` for simulation checks or `npm run playtest` for a browser playthrough with Chrome installed. The browser game uses a smaller ballistic spray simulation. The GPU fluid, fire and ray tracing features are in the native build.

## Credits

The flashlight mechanic was inspired by [Justin Ankrom’s demonstration](https://x.com/jankrom123/status/2138474705061310571). The native game adapts [helijah’s DHC-3 Otter with floats](https://sketchfab.com/3d-models/de-havilland-canada-dhc-3-otter-with-floats-d894595eba534fbdb8ad1a331bc47f8f) under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), with optimized geometry, an independently animated propeller and a new finish. See [asset credits and conversion instructions](native/ASSETS.md) for the aircraft, coastal scans and crate. Poly Haven provided the CC0 environments and textures, including [Ocean View Lookout](https://polyhaven.com/a/ocean_view_lookout) for Storm Run, [Cape Hill](https://polyhaven.com/a/cape_hill) for the floatplane missions, [The Sky Is On Fire](https://polyhaven.com/a/the_sky_is_on_fire), [Weathered Brown Planks](https://polyhaven.com/a/weathered_brown_planks) and [Rusty Iron 02](https://polyhaven.com/a/rusty_iron_02). The browser game uses Three.js, Barlow Condensed and IBM Plex Mono. Its standalone build includes the dependency notices.
