# Timelapse

A first-person rescue puzzle in a frozen harbor. Shine a flashlight through suspended spray to make individual droplets fall. Keep the light on the floatplane to fly it out of the bay.

![Breakwater in the running game](docs/breakwater.jpg)

## Play

Open `dist/Timelapse.html` in a WebGL 2 browser after building. The file embeds the game, shaders, sky, fonts and license notices. It runs offline.

| Action | Desktop |
| --- | --- |
| Look around | Mouse or arrow keys |
| Shine the light | Hold left click or Space |
| Narrow the beam | Hold Shift or right click while shining |
| Move along the pier | W A S D |
| Restart mission | R |
| Pause | Escape or P |
| Sound and fullscreen | M and F |

If mouse capture is unavailable, drag to aim or use the arrow keys. On touchscreens, drag with one finger, hold **Shine** with another and tap **Focus** for precision.

### Missions

1. **Breakwater** — Follow the cabin or engine with the light. Release at any time to stop the plane and look around.
2. **Heavy lift** — Light the hanging load. Follow it up and release when the indicator says **Clear**. It will descend if you keep the motor running. Fly the plane underneath.
3. **Narrow escape** — Freeze both loads overhead. Use the narrow beam to keep the distant crate still as you track the plane.

## Build and verify

Use a current Node.js installation with npm. The browser test uses an installed copy of Google Chrome.

```sh
npm ci
npm run build
npm test
npm run playtest
```

For development, run `npm run dev` and open [the local game](http://127.0.0.1:4173/). Refresh to rebuild. The playtest uses the offline file, follows the visible guide through all three missions and writes screenshots to `playtest/`.

## How the scene works

The [implementation plan](PLAN.md) describes the sequence and scope. [The simulation](src/simulation.js) steps in 1/120 s increments. Each sample gets a time multiplier based on its angle and distance from the beam. The multiplier reaches zero at the outer edge. Pausing preserves velocity and position. Render frequency depends on the device.

The scene combines 44,000 ballistic drops, two displaced water meshes with local clocks, and a low-resolution reflection pass. The plane follows a flight curve. Loads use cyclic hoists and a conservative clearance volume. The light uses geometric falloff without shadow occlusion for the clock calculation. The prototype does not simulate fluid pressure, fire or unrestricted rigid-body interactions.

## Credits

The flashlight mechanic was inspired by [Justin Ankrom’s demonstration](https://x.com/jankrom123/status/2138474705061310571). The harbor, aircraft, flashlight and missions were built for this game. The sky uses a resized copy of Greg Zaal’s CC0 panorama [The Sky Is On Fire](https://polyhaven.com/a/the_sky_is_on_fire). Rendering uses Three.js. Barlow Condensed and IBM Plex Mono are bundled through Fontsource. Sound effects use Web Audio.
