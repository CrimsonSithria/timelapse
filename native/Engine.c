#include "Engine.h"
#include <string.h>

// Fixed-rate rescue simulation. The dispatch clock counts active ticks.
// Local time advances only at the illuminated target, even during a tow.
void orient(Beam *b) {
    float yaw = b->yaw, pitch = b->pitch;
    b->forward = (V){sinf(yaw) * cosf(pitch), sinf(pitch), -cosf(yaw) * cosf(pitch)};
    b->right = (V){cosf(yaw), 0, sinf(yaw)};
    b->up = simd_cross(b->right, b->forward);
    float radius = b->focused ? .089f : .2182f;
    b->edge = cosf(radius);
    b->core = cosf(.58f * radius);
}
void aim(Beam *b, V p) {
    V d = normalized(p - b->eye);
    b->yaw = atan2f(d.x, -d.z);
    b->pitch = asinf(clampf(d.y, -1, 1));
    orient(b);
}
float rateAt(const Beam *b, V p) {
    if (!b->lit)
        return 0;
    V d = p - b->eye;
    float z = simd_dot(d, b->forward);
    if (z < .04f || z >= 70)
        return 0;
    float a = sat((z / simd_length(d) - b->edge) / (b->core - b->edge));
    return a * a * (3 - 2 * a) * sat((70 - z) / 24.f);
}
Q orientation(const World *w) {
    return simd_mul(turn(w->bank, (V){0, 1, 0}),
                    simd_mul(turn(w->climb, (V){0, 0, 1}), turn(w->roll, (V){1, 0, 0})));
}
V wheelhouse(const World *w) {
    return w->boat + simd_act(orientation(w), (V){0, 2.05f, 0});
}
V objective(const World *w) {
    switch (w->task) {
    case Signal:
        return beacon;
    case Crest: {
        // Follow the collapsing lip from high on the barrel down to deck height.
        float t = w->progress;
        return (V){-4.42f + 2.91f * t, 6.47f - 4.84f * t * t, -10.48f + 1.93f * t};
    }
    case Recover:
        return w->raft + (V){0, 1.03f, 0};
    case Search:
        return w->raft + (V){0, 1.83f, 0};
    case Deliver:
        return w->station;
    default:
        return wheelhouse(w);
    }
}
const char *sectorName(const World *w) {
    static const char *names[] = {"First light", "Crosscurrent", "Squall line", "The eye", "Last watch"};
    return names[w->sector];
}
const char *targetName(const World *w) {
    static const char *names[] = {"BUOY", "FLARE", "BOAT", "RAFT", "BOAT", "PIER", "CREST"};
    return names[w->task];
}
const char *instruction(const World *w) {
    switch (w->task) {
    case Signal:
        return "Light the red buoy";
    case Crest:
        return "Follow the wave down";
    case Search:
        return "Light the flare";
    case Outbound:
        return "Light the boat";
    case Recover:
        return w->sector >= 2 && !w->beam.focused ? "Focus on the raft" : "Hold on the raft";
    case Inbound:
        return "Guide the boat home";
    case Deliver:
        return "Light the pier lamp";
    }
    return "";
}
static void task(World *w, Objective next) {
    w->task = next;
    w->progress = 0;
    w->eventTick = w->ticks;
}
static void pose(World *w) {
    float t = w->voyage;
    float impact = expf(-.58f * t);
    float wave = .52f + .12f * w->sea;
    w->boat.y =
        .11f + .57f * impact * cosf(t * 3.1f) + wave * (.16f * sinf(t * 3.14f) + .085f * sinf(t * 5.93f));
    w->roll = -.135f * cosf(t * 2.92f) * impact + wave * (.092f * sinf(t * 2.33f) + .047f * sinf(t * 4.137f));
    w->climb = .024f + .222f * impact * cosf(t * 2.84f) + .057f * wave * sinf(t * 3.19f) + .033f * w->load;
}
static void dispatchCall(World *w) {
    // Alternate sheltered and exposed approaches through the channel.
    static const V sites[] = {{10.4f, 0, -24.7f}, {19.3f, 0, -17.8f}, {9.6f, 0, -31.5f}, {7.7f, 0, -16.3f},
                              {26.f, 0, -22.4f},  {13.1f, 0, -29.3f}, {6.6f, 0, -26.7f}, {15.5f, 0, -13.1f}};
    unsigned i = w->rescues;
    w->raft = sites[i % 8];
    w->raft.z -= 1.43f * sinf(i * 9.47f);
    w->passengers = 1 + ((i * 7 + 1 + w->sector) % 3);
    w->deadline = w->ticks + (62 - 4 * w->sector) * HZ;
    w->raftTime = 0;
    w->late = false;
    w->aboard = false;
    w->waveID++;
    w->charge = i % 3 ? 1 : 0;
    task(w, w->charge == 0 ? Signal : Search);
}
void resetGame(World *w) {
    *w = (World){.phase = Ready,
                 .beam = {.eye = {0, 1.89f, 1.28f}, .pitch = .033f},
                 .boat = {-.5f, .68f, -11.32f},
                 .bank = -.63f,
                 .station = {-2.92f, 2.31f, .27f},
                 .remaining = SHIFT_SECONDS,
                 .sea = .68f};
    orient(&w->beam);
    pose(w);
    dispatchCall(w);
}
void beginGame(World *w) {
    if (w->phase == Complete)
        resetGame(w);
    w->phase = Running;
}
void pauseGame(World *w) {
    if (w->phase == Running)
        w->phase = Paused;
    w->beam.lit = false;
    w->rate = 0;
}
static void route(World *w, bool home) {
    w->origin = w->boat;
    V goal = home ? (V){-.5f, 0, -11.32f} : w->raft;
    // Finish alongside the raft, clear of the sightline from the pier.
    V alongside = normalized((V){-goal.z, 0, goal.x});
    float side = goal.x > -.79f * goal.z ? -1.f : 1.f;
    w->destination = home ? goal : goal + side * alongside * 6.55f + (V){0, 0, side > 0 ? 3.96f : -2.55f};
    w->transit = fmaxf(4.5f, simd_distance(w->origin, w->destination) * .51f);
    task(w, home ? Inbound : Outbound);
}
static void pilot(World *w, float dt) {
    float speed = (w->beam.focused ? 1.18f : 1.f);
    w->progress = sat(w->progress + dt * speed / w->transit);
    float t = w->progress;
    float u = t * t * (3 - 2 * t);
    V along = w->destination - w->origin;
    along.y = 0;
    V normal = normalized((V){-along.z, 0, along.x});
    float turnOut = w->task == Inbound ? -1 : 1;
    float bend = turnOut * (1.32f + .37f * w->sea) * sinf(u * kPi);
    w->boat = w->origin + u * along + normal * bend;
    V heading = along + normal * (turnOut * (1.32f + .37f * w->sea) * kPi * cosf(u * kPi));
    float radians = atan2f(-heading.z, heading.x) - w->bank;
    w->bank += clampf(atan2f(sinf(radians), cosf(radians)), -dt * 1.19f, dt * 1.19f);
    w->load = sinf(t * kPi);
    w->voyage += dt;
    pose(w);
    if (t >= 1)
        task(w, w->task == Outbound ? Recover : Deliver);
}
void stepGame(World *w, Input in) {
    if (w->phase != Running)
        return;
    Beam *b = &w->beam;
    b->lit = in.light;
    b->focused = in.focus;
    float turnRate = tick * (in.focus ? .49f : 1.16f);
    b->yaw += in.yaw * turnRate;
    b->pitch = clampf(b->pitch + in.pitch * turnRate, -1.34f, 1.34f);
    b->zoom += ((in.focus ? 1.f : 0.f) - b->zoom) * .149f;
    orient(b);
    V walk = b->right * in.strafe + (V){sinf(b->yaw), 0, -cosf(b->yaw)} * in.walk;
    b->eye += normalized(walk) * (3.85f * tick);
    b->eye.x = clampf(b->eye.x, -2.73f, 2.73f);
    b->eye.z = clampf(b->eye.z, .78f, 7.15f);
    w->ticks++;
    w->remaining = (float)(SHIFT_TICKS - w->ticks) / HZ;
    if (w->ticks == SHIFT_TICKS) {
        w->phase = Complete;
        b->lit = false;
        w->rate = 0;
        return;
    }
    w->sector = w->ticks / (180 * HZ);
    const float swell[] = {.68f, 1.08f, 1.68f, .82f, 1.91f};
    w->sea += (swell[w->sector] - w->sea) * tick * .24f;
    if (!w->late && w->ticks > w->deadline) {
        w->late = true;
        w->streak = 0;
        w->missed++;
    }
    float raftDt = tick * rateAt(b, w->raft + (V){0, .65f, 0});
    if (!w->aboard && w->task != Signal) {
        w->raftTime += raftDt;
        w->raft.y = .19f * sinf(w->raftTime * 2.27f);
        if (w->sector > 0 && w->task == Search)
            w->raft.x += raftDt * .47f * w->sea * cosf(w->raftTime * 1.03f);
    }
    float rate = rateAt(b, objective(w));
    bool pilotMode = w->task == Outbound || w->task == Inbound;
    if (pilotMode)
        rate = fmaxf(rate, rateAt(b, w->boat));
    if (w->task == Recover && w->sector >= 2 && !in.focus)
        rate = 0;
    w->rate = rate;
    if (!rate)
        return;
    float dt = tick * rate;
    if (pilotMode) {
        pilot(w, dt);
        return;
    }
    float duration = w->task == Crest     ? 2.48f
                     : w->task == Signal  ? 1.24f
                     : w->task == Search  ? 1.52f
                     : w->task == Recover ? 2.18f + w->passengers * 1.05f
                                          : 1.87f;
    w->progress = sat(w->progress + dt / duration);
    if (w->task == Signal)
        w->charge = w->progress;
    if (w->progress < 1.f)
        return;
    switch (w->task) {
    case Signal:
        task(w, Search);
        break;
    case Search:
        if (w->sector == 1 || w->sector == 4 || (w->sector == 2 && w->rescues % 2 == 0))
            task(w, Crest);
        else
            route(w, false);
        break;
    case Crest:
        route(w, false);
        break;
    case Recover:
        w->aboard = true;
        route(w, true);
        break;
    case Deliver:
        w->saved += w->passengers;
        w->rescues++;
        if (!w->late)
            w->streak++;
        w->score += 100 * w->passengers + (w->late ? 0 : 100 + 25 * w->streak);
        dispatchCall(w);
        break;
    default:
        break;
    }
}
Frame makeFrame(const World *w, unsigned width, unsigned height) {
    const Beam *b = &w->beam;
    simd_float3x3 axes = simd_matrix3x3(orientation(w));
    return (Frame){.eye = vec(b->eye, b->lit),
                   .forward = vec(b->forward, b->edge),
                   .right = vec(b->right, viewScale(b)),
                   .up = vec(b->up, (float)width / height),
                   .optics = {0, 0, 0, b->core},
                   .vessel = vec(w->boat, w->voyage),
                   .longitudinal = vec(axes.columns[0], 0),
                   .vertical = vec(axes.columns[1], 0),
                   .lateral = vec(axes.columns[2], 0),
                   .signal = vec(beacon, w->charge),
                   .count = {WATER_PARTICLES, 0, WATER_PARTICLES / 870000, height},
                   .weather = {w->sea, w->sector, w->ticks * tick, w->waveID},
                   .raft = vec(w->raft, w->aboard || w->task == Signal ? 0 : 1)};
}
Frame interpolateFrame(Frame start, Frame end, float u, float dt) {
    Frame frame = end;
    float inv = 1.f / fmaxf(tick, dt);
    frame.motion = vec((end.vessel.xyz - start.vessel.xyz) * inv, 0);
    V spin = simd_cross(start.longitudinal.xyz, end.longitudinal.xyz) +
             simd_cross(start.vertical.xyz, end.vertical.xyz) +
             simd_cross(start.lateral.xyz, end.lateral.xyz);
    frame.spin = vec(spin * (.5f * inv), 0);
    frame.vessel = simd_mix(start.vessel, end.vessel, u);
    frame.longitudinal = simd_normalize(simd_mix(start.longitudinal, end.longitudinal, u));
    V y = simd_mix(start.vertical, end.vertical, u).xyz;
    frame.lateral = vec(normalized(simd_cross(frame.longitudinal.xyz, y)), 0);
    frame.vertical = vec(simd_cross(frame.lateral.xyz, frame.longitudinal.xyz), 0);
    return frame;
}
