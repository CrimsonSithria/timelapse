#include "World.hpp"
namespace tl {
void Beam::orient() {
    forward = {sinf(yaw) * cosf(pitch), sinf(pitch), -cosf(yaw) * cosf(pitch)};
    right = {cosf(yaw), 0, sinf(yaw)};
    up = cross(right, forward);
    float radius = focused ? .089f : .2182f;
    edge = cosf(radius);
    core = cosf(radius * .58f);
}
void Beam::aim(V p) {
    V d = normalized(p - eye);
    yaw = atan2f(d.x, -d.z);
    pitch = asinf(std::clamp(d.y, -1.f, 1.f));
    orient();
}
float Beam::rate(V p) const {
    if (!lit)
        return 0;
    V d = p - eye;
    float z = dot(d, forward);
    if (z < .04f || z >= 70)
        return 0;
    float a = sat((z / simd_length(d) - edge) / (core - edge));
    return a * a * (3 - 2 * a) * sat((70 - z) / 24);
}
V Body::corner(int i) const {
    return simd_act(q, halfSize * V{i & 1 ? 1.f : -1.f, i & 2 ? 1.f : -1.f, i & 4 ? 1.f : -1.f});
}
void Body::impulse(V r, V j) {
    v += j / mass;
    const V h = halfSize * halfSize;
    const V inertia = mass / 3.f * V{h.y + h.z, h.x + h.z, h.x + h.y};
    omega += simd_act(q, simd_act(simd_inverse(q), cross(r, j)) / inertia);
}
void Body::step(float h) {
    if (h == 0)
        return;
    age += h;
    v.y -= 9.81f * h;
    // Integrate buoyancy and water drag at eight separate points to generate torque.
    for (int i = 0; i < 8; i++) {
        V r = corner(i), c = p + r;
        float wave = .135f * sinf(c.z * 1.8f + .51f * c.x - age * 2);
        float depth = sat((wave - c.y) / (.8f * halfSize.y));
        if (depth <= 0)
            continue;
        V u = v + cross(omega, r);
        impulse(r, (V{.22f, 22.f, 0} - u * 5.f) * (mass * h * depth / 8.f));
    }
    v *= expf(-.04f * h);
    omega *= expf(-.25f * h);
    p += v * h;
    float speed = simd_length(omega);
    if (speed > 1e-6f)
        q = simd_normalize(simd_mul(turn(speed * h, omega / speed), q));
}
static float channel(float x) {
    return -10.5f + 2.7f * sinf((x - .25f) * .245f);
}
void World::pose() {
    if (boat) {
        float t = flight, dx = 3.25f * t + .148f * t * t;
        float heave = expf(-.39f * t);
        float bend = sqrtf(sq(dx - 2.f) + 1.f);
        float z = -11.26f + 1.93f * sinf(.393f * dx) - .275f * (dx - 2.f + bend);
        plane = {dx - .5f, .19f + .49f * heave * cosf(t * 3.1f) + .125f * sinf(6.1f * t), z};
        bank = -atanf(.7585f * cosf(.393f * dx) - .275f * (1 + (dx - 2.f) / bend));
        roll = -.136f * cosf(t * 2.92f) * heave + .062f * sinf(t * 4.137f);
        climb = .052f + .194f * heave * cosf(t * 2.84f) + .037f * sinf(5.46f * t);
        return;
    }
    float t = flight, x = .25f + 2.7f * t + .021f * t * t * t;
    float rise = std::max(0.f, x - 17.f);
    plane = {x, 3.88f + .28f * sinf(t * 1.5f) + rise * rise * .042f,
             channel(std::min(17.f, x)) - .34f * rise};
    roll = -.142f * cosf(t * 1.1f);
    bank = -.183f * expf(-t * .8f) - atanf(.6615f * cosf(std::min(16.75f, x - .25f) * .245f));
    climb = -.147f * cosf(t * 1.45f) + std::min(.5f, rise * .06f);
}
void World::reset(int index) {
    *this = World{};
    boat = index == stormRun;
    mission = boat ? 0 : std::clamp(index, 0, 2);
    if (boat) {
        beam.pitch = .033f;
        beam.eye = {0, 1.89f, 1.28f};
    }
    beam.orient();
    pose();
    for (int i = 0; i < mission; i++) {
        float x = mission == 1 ? 8.f : 7.f + 8.f * i;
        cargo[i] = {{x, 3.55f, channel(x)}, 0, i ? 4.6f : 5.4f};
    }
    for (int i = 0; i < int(debris.size()); i++) {
        auto &b = debris[i];
        float sign = i % 2 ? 1.f : -1.f, k = float(i);
        b.p = {sign * (3.7f + .95f * k), .62f + fmodf(k, 3.f) * 1.2f, -3.f - .26f * k - .1f * k * k};
        if (i == 1)
            b.p = {2.84f, .55f, -5.96f};
        b.v = {sign * .55f, .15f * k, .42f};
        b.omega = {1.2f * sign, .63f, k * .26f};
        b.q = turn(k * .57f, normalized(V{1, .4f, .6f}));
        if (i % 3 == 0)
            b.q = simd_mul(b.q, turn(-.21f, V{0, 1, 0}));
        b.halfSize = i % 3 == 0 ? V{.788f, .31f, .357f} : V{.83f, .074f, .19f};
        b.mass = i % 3 == 0 ? 9.f : 3.f;
    }
}
void World::run() {
    if (phase == Phase::Cleared)
        reset(boat ? stormRun : (mission + 1) % 3);
    if (phase == Phase::Impact)
        reset(level());
    phase = Phase::Running;
}
int World::goal() const {
    for (int i = 0; i < mission; i++)
        if (cargo[i].p.y < 7.8f && plane.x < cargo[i].p.x + 2.6f)
            return i;
    return -1;
}
V World::target() const {
    if (boat)
        return signaling() ? beacon : wheelhouse();
    int g = goal();
    return g < 0 ? plane : cargo[g].p;
}
V World::reedRoot(int i) {
    float k = i;
    return {(i % 2 ? 1.f : -1.f) * (3.81f + .92f * sinf(k * 45.f)), .59f,
            7.82f + 4.f * fabsf(cosf(k * 8.1f))};
}
V World::gull(int i, float t) {
    return {22.f * sinf(4.32f * i + t * .16f), 7 + 3 * sinf(i * 11.8f) + sinf(2 * t),
            -21 + 6 * cosf(i * 2.f + t * .31f)};
}
float World::sand(float x, float z) const {
    int i = std::clamp(int((x + 6) * 6), 0, sandN - 1), j = std::clamp(int((z - 6) * 6), 0, sandN - 1);
    return .76f + .051f * sinf(x * 2 + z) + .04f * cosf(3.3f * z) - dents[j * sandN + i] -
           .8f * sat(fabsf(x) - 4.5f) - sat(7.34f - z);
}
void World::step(Input in) {
    if (phase != Phase::Running)
        return;
    beam.lit = in.light;
    beam.focused = in.focus;
    beam.orient();
    V motion = beam.right * in.strafe + V{sinf(beam.yaw), 0, -cosf(beam.yaw)} * in.walk;
    V old = beam.eye;
    beam.eye += normalized(motion) * tick * 3.6f;
    beam.eye.z = std::clamp(beam.eye.z, .75f, 15.5f);
    float side = beam.eye.z < 7.65f ? 2.74f : 4.52f;
    beam.eye.x = std::clamp(beam.eye.x, -side, side);
    bool shore = beam.eye.z > 8.64f;
    travel += simd_length(beam.eye - old);
    if (shore && int(travel / .56f) != lastFoot) {
        lastFoot = int(travel / .56f);
        V shoe = beam.eye + beam.right * (lastFoot % 2 ? .13f : -.13f);
        for (int j = 0; j < sandN; j++)
            for (int i = 0; i < sandN; i++) {
                V d = V{i / 6.f - 6, shoe.y, j / 6.f + 6} - shoe;
                float r = sq(dot(d, beam.right) / .126f) +
                          sq(dot(d, V{sinf(beam.yaw), 0, -cosf(beam.yaw)}) / .263f);
                dents[j * sandN + i] = std::max(dents[j * sandN + i], .075f * expf(-r));
            }
    }
    beam.eye.y = (boat ? 1.03f : 1.64f) + (shore ? sand(beam.eye.x, beam.eye.z) : .86f);
    if (!in.light)
        return;
    for (auto &b : debris)
        b.step(tick * beam.rate(b.p));
    for (int i = 0; i < int(reeds.size()); i++)
        reeds[i] += tick * beam.rate(reedRoot(i) + V{0, .4f, 0});
    for (int i = 0; i < int(gulls.size()); i++)
        gulls[i] += tick * beam.rate(gull(i, gulls[i]));
    if (sandbox)
        return;
    if (boat) {
        // The launch holds position until the channel light is steady.
        if (signaling()) {
            charge = sat(charge + tick * beam.rate(beacon) / 1.18f);
        } else {
            flight += tick * std::max(beam.rate(plane), beam.rate(wheelhouse()));
            pose();
        }
        if (plane.x >= 23.5f) {
            phase = Phase::Cleared;
            beam.lit = false;
        }
        return;
    }
    V engine = plane + simd_act(orientation(), V{3.41f, 0, 0});
    flight += tick * std::max(beam.rate(plane), beam.rate(engine));
    pose();
    for (int i = 0; i < mission; i++) {
        auto &c = cargo[i];
        c.phase += tick * beam.rate(c.p);
        c.p.y = 3.55f + 3.5f * (1 - cosf(2 * pi * c.phase / c.period));
        if (fabsf(c.p.x - plane.x) < 2.6f && c.p.y < 7.8f)
            phase = Phase::Impact;
    }
    if (plane.x >= 29)
        phase = Phase::Cleared;
    if (phase != Phase::Running)
        beam.lit = false;
}
} // namespace tl
