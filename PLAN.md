# Timelapse · Breakwater

Build a first-person game in which every physical effect has a local clock. A floatplane needs a clear path out of a frozen harbor. Light lets the player advance exactly the part of the scene they need.

## Implementation order

1. **Time field.** A fixed 1/120 s accumulator samples a finite cone with a full-speed core, a soft penumbra and zero speed outside. Freeze velocities as well as positions. Share this calculation between the flight path, loads, spray, waves and birds.
2. **Harbor.** Build a Three.js world with a hand-modeled rescue floatplane and flashlight, a curling wave, airborne water, wooden pier, lighthouse and harbor cranes. Use local assets, a reflective ocean shader and a sky panorama. Keep the plane readable against the water.
3. **Rescue.** Teach tracking on a clear flight, then add one and two powered hoists. Release the beam to stop a load overhead. Run collision checks on simulation steps. Support rewinding an attempt and replaying the sequence.
4. **Controls and feedback.** Offer mouse and keyboard, drag and touch alternatives, a focused beam, pause, mute, fullscreen, progress, off-screen guidance and local sound effects.
5. **Verification and delivery.** Test freeze, slow time, resumption, collision and all three wins. Exercise the actual inputs in Chrome. Review desktop and narrow screenshots. Bundle one self-contained HTML file, then publish the source to the private repository.

## Visual direction

A North Atlantic rescue station at golden hour. Deep water #073747, sky shadow #203746, salt spray #e4f2ef, flight orange #e84314 and signal yellow #ffc348. Barlow Condensed for flight markings and titles, IBM Plex Mono for the instruments. Use a tiny hourglass insignia, a large port-side mission title and an unobstructed center. Move instructions out of the viewfinder while playing.

    insignia                                         sound / fullscreen

       lighthouse            floatplane in spray              sunset

    mission and launch                                flashlight

Keep the aim point and engine visible without a menu scrim across the sky. Let the plane and spray demonstrate the premise instead of using a separate title illustration.

## Scope

This is a playable rendering and mechanics prototype. Model droplets ballistically, the sea as a displaced surface, the aircraft on a flight curve and loads as motor-driven lifts. Prioritize precise stopping, visible light falloff and repeatable puzzles. Full fluid dynamics, unrestricted rigid bodies, volumetric fire and hardware ray tracing are outside this first build.
