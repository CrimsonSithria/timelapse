# Timelapse · Storm Run

Guide a rescue launch through a breaking wave. Your flashlight controls local time. Let go and the spray hangs in the air, the boat stops and the shift clock keeps ticking.

![The launch breaking through the wave at the start of Storm Run](docs/storm-run.jpg)

## Play on a Mac

Use an Apple Silicon Mac with Metal ray tracing, macOS 14 or newer and the Xcode command-line tools. The game was tested on an Apple M5 Pro.

~~~sh
git clone https://github.com/CrimsonSithria/timelapse.git
cd timelapse
./native/build.sh --run
~~~

The build creates a locally signed app at **dist/Timelapse.app**. It bundles the models, textures and shaders and needs no network connection during play. It has no Developer ID signature or notarization.

## One shift, 15 minutes

Bring **24 people** home. Each dispatch sends you to a raft carrying one to three people. A full shift lasts 900 seconds of active play even if you reach the target early. Pausing or switching to another app stops the clock.

1. Hold the flashlight on the red channel buoy until it turns green. Find the orange raft by its red flare.
2. Light the flare, then keep the beam on the boat as it heads out. On rough crossings, follow the marker down the curling wave first.
3. Hold on the raft while the crew runs a line. Starting six minutes into the shift, keep **Shift** held during pickup to narrow the beam.
4. Track the launch back to the harbor. Turn left and light the pier lamp to complete the delivery. Each person delivered earns 100 points. Beat the dispatch deadline to earn 100 more plus 25 points per consecutive on-time trip. Late deliveries still count.

![The second watch requires following the breaking crest with the beam](docs/crest.jpg)

| Control | Action |
| --- | --- |
| Click or Return | Start, resume or play again |
| Mouse or arrow keys | Aim |
| Hold left mouse or Space | Shine |
| Hold Shift or right mouse | Zoom and focus |
| W A S D | Walk on the pier |
| Escape or P | Pause or resume |
| R while paused | Restart the shift |
| F / M / I | Full screen / sound / frame statistics |

The five three-minute watches change the sea state, flare drift, bonus deadlines and visibility. Your highest completed score stays on the Mac. The boat follows guided routes. The player controls its movement with light from the pier.

## Engine

[Engine.c](native/Engine.c) owns the 120 Hz simulation, time field, navigation, pickup and scoring. [Scene.c](native/Scene.c) loads the scanned shore and local model meshes, transforms moving geometry and builds the changing rescue line. [Audio.m](native/Audio.m) mixes stereo surf, motor sounds and objective cues. The runtime uses C17, Objective-C for macOS and the Metal API, and Metal shaders. The offline art tool in [tools/bake_launch.cpp](tools/bake_launch.cpp) is optional.

[Sim.metal](native/Sim.metal) advances 10 million water particles on a bounded 160 × 96 × 112 grid. It tracks bulk water and spray separately. A new breaker is seeded on each dispatch. A separate pool of 98,304 droplets follows the moving bow beyond the grid. The open ocean is a displaced surface with a local clock and foam history. The flashlight samples angle and distance. Water and mist attenuate the time field. The beam can advance an objective even when a solid object partially blocks the view.

[Render.metal](native/Render.metal) traces the harbor geometry, reflections and shadows, integrates mist and samples the refracted view through water. [Renderer.m](native/Renderer.m) queues up to two frames with separate vertex buffers and periodically rebuilds the acceleration structure. The renderer fits the window within 1920 × 1200 at fixed quality. A stationary camera accumulates 16 samples and then idles. Heavy loads can slow the water solver, which processes at most five steps per rendered frame. Shift time and navigation continue to count all active ticks.

## Verify

~~~sh
./native/build.sh --verify
MTL_DEBUG_LAYER=1 ./native/build.sh --stress
~~~

The [test harness](native/Verify.m) simulates a successful and an unattended shift at 108,000 ticks each. It checks pause, recovery focus, all five watches, deadlines, replay, moving and frozen droplets, and the grid against an independent rebuild. The stress test also measures 300 offscreen frames with four fluid updates each. Both modes write actual Metal captures under dist.

After building, run **./native/preview.sh** with FFmpeg installed to record a first rescue with synchronized stereo sound at 30 fps. The recording uses scripted aiming, the game simulation and the same HUD as interactive play.

## Credits

The flashlight mechanic was inspired by [Justin Ankrom’s demonstration](https://x.com/jankrom123/status/2138474705061310571). The launch, raft, flashlight and pier are original. [Asset credits and conversion instructions](native/ASSETS.md) cover the Poly Haven coastal scans, materials and 4K environment.

The earlier aircraft scenarios and browser experiment are available in [the previous revision](https://github.com/CrimsonSithria/timelapse/tree/2a2ad02f241e3e0f85b869ba4dc4e179844736dc).
