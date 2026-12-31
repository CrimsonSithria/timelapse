# Timelapse

Time advances only inside your flashlight beam. A floatplane is caught above a breaking wave. Walk the pier, freeze the crane loads overhead and light a path through the harbor.

![A native Metal frame with the rescue floatplane, suspended wave and burning drums](docs/metal-harbor.jpg)

## Run the Mac game

Use an Apple Silicon Mac with Metal ray tracing support, macOS 14 or newer and the Xcode command-line tools. This project was tested on an M5 Pro. The build uses C++20, Apple frameworks and the system Metal shader compiler. It needs no game engine installation, package manager, accounts or network calls at runtime.

```sh
git clone https://github.com/CrimsonSithria/timelapse.git
cd timelapse
./native/build.sh --run
```

The build produces a locally signed `dist/Timelapse.app`. The application bundles all art and shaders. Shader compilation happens on the device at startup. The build has no Developer ID signature or notarization.

## Play

Click to start a mission. Hold the beam on the aircraft cabin or engine to advance the flight. Release it to freeze the plane. On the second and third flights, aim at each hanging load and lift it. Release the light while the load is high, then use a focused beam to avoid restarting its motor as the plane passes under it.

Press **E** to explore the frozen harbor with the aircraft and hoists parked. Sweep the beam across the curling wave, follow individual objects as they fall or light the fire on the floating platform. Walk back along the dock to find the sand and reeds.

| Action | Mac controls |
| --- | --- |
| Aim | Mouse or arrow keys |
| Shine | Hold left click or Space |
| Focus | Hold Shift or right mouse while shining |
| Walk | W A S D |
| Pause or resume | Escape or P |
| Restart current mission | R |
| Switch between mission and exploration | E |
| Toggle fullscreen, sound or GPU statistics | F, M or I |
| Switch between High and Balanced resolution | H |
| Reset with 524,288, 2,097,152 or 10,000,000 water particles | 1, 2 or 3 |

## Engine

The native [C++ simulation](native/World.cpp) advances in 1/120 s steps. Angular falloff gives each sample a local step that reaches zero outside the flashlight cone. The aircraft follows a flight curve, with rigid, buoyant debris, motorized cargo, animated foliage and footprints in a sand height field.

The [Metal simulation](native/Sim.metal) transfers mass and momentum to a 160 × 96 × 112 grid, samples pressure gradients and viscosity, and integrates the water particles. A separate 112 × 144 × 72 volume models advected fuel, heat and smoke. It applies buoyancy, turbulent forcing and six pressure iterations per active step.

The [renderer](native/Render.metal) traces camera, shadow, occlusion, reflection and refraction rays against triangle geometry. The wave surface comes from particle density. A ray march accumulates flame emission and smoke absorption. The renderer adds depth-tested spray and tone maps an HDR image. [MetalEngine.mm](native/MetalEngine.mm) owns GPU scheduling and buffers. [App.mm](native/App.mm) provides the macOS window, input, HUD and synthesized sound.

The simulation uses a bounded grid and a separate displaced ocean surface. All selected particles participate in the water solver. A subset supplies visible spray points at high counts. Light controls simulation time by angle and range, so geometry shadows do not stop the time field. The fixed step is independent of the presentation rate. The game caps catch-up at four ticks per rendered frame, so heavy loads can slow time.

## Verify

```sh
./native/build.sh --verify
./native/build.sh --stress
```

The test executable runs all three rescue paths, collision and retry checks, checks sand and rigid-body motion, and reads back GPU data to verify water motion, freezing, fire locality and reset. It writes actual offscreen renders to `dist/verify` or `dist/stress` and reports frame timings. Use `MTL_DEBUG_LAYER=1` for Metal API validation.

## Browser edition

The original [WebGL prototype](docs/breakwater.jpg) and its [build plan](PLAN.md) remain available. With Node.js and npm installed, run `npm ci` and `npm run build`, then open `dist/Timelapse.html`. Run `npm test` for simulation checks or `npm run playtest` for a browser playthrough with Chrome installed. The browser game uses a smaller ballistic spray simulation. The GPU fluid, fire and ray tracing features are in the native build.

## Credits

The flashlight mechanic was inspired by [Justin Ankrom’s demonstration](https://x.com/jankrom123/status/2138474705061310571). The meshes and missions were built for Timelapse. The CC0 environment and material maps come from Poly Haven’s [The Sky Is On Fire](https://polyhaven.com/a/the_sky_is_on_fire), [Weathered Brown Planks](https://polyhaven.com/a/weathered_brown_planks) and [Rusty Iron 02](https://polyhaven.com/a/rusty_iron_02). The browser game uses Three.js, Barlow Condensed and IBM Plex Mono. Its standalone build includes the dependency notices.
