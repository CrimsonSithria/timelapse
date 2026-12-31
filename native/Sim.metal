#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace raytracing;

struct Frame {
    float4 eye, forward, right, up, fire, plane;
    float4 longitudinal, vertical, lateral;
    uint4 count;
};
struct Particle {
    float4 p, v;
};
struct GridCell {
    atomic_int n, x, y, z;
};
constant float3 waterMin(-19.2, -.48, -21.76);
constant float3 waterDim(WATER_X, WATER_Y, WATER_Z);
constant float cellWidth = .16;
constant float3 waterBox = waterDim * cellWidth;
constant float3 fireDim(FIRE_X, FIRE_Y, FIRE_Z);
constant float3 fireSize = fireDim * .05;
constant sampler smooth3(coord::normalized, address::clamp_to_edge, filter::linear);
constant sampler border3(coord::normalized, address::clamp_to_zero, filter::linear);

float localRate(float3 p, constant Frame &f) {
    float3 d = p - f.eye.xyz;
    float z = dot(d, f.forward.xyz);
    return f.eye.w * smoothstep(f.forward.w, f.fire.w, z * rsqrt(max(1e-6f, dot(d, d)))) *
           saturate((70.f - z) / 24.f);
}
uint scramble(uint a) {
    a ^= a >> 16;
    a *= 0x7feb352du;
    a ^= a >> 15;
    a *= 0x846ca68bu;
    a ^= a >> 16;
    return a;
}
float random01(thread uint &state) {
    state = scramble(state + 0x9e3779b9u);
    return float(state >> 8) / 16777216.f;
}
float noise3(float3 p) {
    float3 i = floor(p), u = fract(p);
    u = u * u * (3 - 2 * u);
    uint h = as_type<uint>(int(i.x) + 157 * int(i.y) + 113 * int(i.z));
    float4 a = float4(scramble(h), scramble(h + 1), scramble(h + 157), scramble(h + 158)) / 4294967296.f;
    h += 113;
    float4 b = float4(scramble(h), scramble(h + 1), scramble(h + 157), scramble(h + 158)) / 4294967296.f;
    float4 c = mix(a, b, u.z);
    return mix(mix(c.x, c.y, u.x), mix(c.z, c.w, u.x), u.y);
}
float fractal(float3 p) {
    return .57f * noise3(p) + .27f * noise3(p * 2.14f + 7.23f) + .16f * noise3(p * 4.4f - 3.12f);
}
float3 flameMin(constant Frame &f) {
    return f.fire.xyz - float3(fireSize.x * .5f, .06f, fireSize.z * .5f);
}

// A spread of wave numbers keeps the grazing highlights irregular. Return
// displacement and its two analytic derivatives so reflected rays follow the
// same surface the camera intersected.
float3 swell(float2 xz, float age) {
    const float4 kx0 = float4(.51f, 1.71f, -1.28f, .19f);
    const float4 kz0 = float4(1.8f, -.72f, -2.19f, 3.37f);
    const float4 kx1 = float4(-2.62f, 3.415f, 1.38f, -4.15f);
    const float4 kz1 = float4(1.02f, 1.14f, 4.82f, 3.07f);
    const float4 amp0 = float4(.054f, .023f, .021f, .019f);
    const float4 amp1 = float4(.018f, .016f, .014f, .012f);
    float4 a = kx0 * xz.x + kz0 * xz.y - age * float4(2, 1.7, 2.42, 2.9);
    float4 b = kx1 * xz.x + kz1 * xz.y - age * float4(2.67, 2.91, 3.36, 3.68);
    float4 u = cos(a) * amp0, v = cos(b) * amp1;
    return float3(dot(sin(a), amp0) + dot(sin(b), amp1), dot(kx0, u) + dot(kx1, v),
                  dot(kz0, u) + dot(kz1, v));
}
kernel void seedWater(device Particle *drops [[buffer(0)]], uint id [[thread_position_in_grid]]) {
    uint s = id + 3371;
    float u = random01(s), t = random01(s), v = random01(s), j = random01(s), k = random01(s);
    float3 pos, vel;
    if (k < .82f) {
        // Seed a breaking sheet with finite thickness, a curling lip and airborne foam.
        float x = -17.9f + 21.8f * u;
        // Cross sections roll forward through the lip. The angle, thickness
        // and point of collapse vary along the crest.
        float swell = smoothstep(-18.f, -12.7f, x) * (1 - smoothstep(-4.18f, 4.03f, x));
        float wind = fractal(float3(.52f * x, 1.3f, 7.2f)) - .5f;
        float height = .135f + swell * (10.92f + .78f * sin(.36f * x - 2.8f) + 1.8f * wind);
        float jet = k < .055f ? j * j : 0.f;
        if (jet > 0)
            t = .84f + .16f * t;
        float theta = t * (4.14f + .42f * sin(.48f * x) + .85f * wind);
        float grit = fractal(float3(.87f * x, 3.f * t, .2f)) - .5f;
        float width = (v - .5f) * (1.96f - 1.62f * t) * (.11f + .89f * swell);
        float along = (3.86f + width) * sin(theta) * swell;
        float lift = .5f * height * (1 - cos(theta));
        float tumble = (.25f + 1.68f * t * t) * grit;
        float feather = jet * (.57f + 2.13f * random01(s)) * (.98f + .97f * grit);
        float spill = smoothstep(.25f, 1.f, t) * swell;
        float hook = spill * (3.67f + 1.79f * wind);
        float ribbon = fractal(float3(3.2f * x, t * 5.7f, tumble)) - .5f;
        pos = float3(x - .64f * along + hook + feather * .73f + tumble + ribbon * spill,
                     lift - .12f + width * cos(theta) * .61f + tumble + feather * (1.36f - .69f * feather) +
                         .56f * spill * ribbon,
                     -14.65f - .94f * along - .13f * x + width * .43f + tumble + .38f * wind + feather +
                         spill * ribbon);
        vel = float3(.9f + t * 2.6f, 1.55f + 4.17f * sin(theta) - feather, 1.1f + t * 4.f);
    } else {
        // A fan of spray rises off each pontoon, with thinner, faster jets at the edge.
        float r = random01(s), side = u < .5f ? -1.f : 1.f;
        float x = -3.7f + 4.9f * v;
        float jet = fractal(float3(13.f * v, 4.6f * r, 1.7f * side));
        float power = (.48f + 1.51f * (1 - v) + .4f * sin(18 * v)) * (.34f + 1.25f * jet);
        float plume = t * t * (.67f + 1.71f * r) * power;
        float spread = .88f + r * r * 2.2f + .31f * plume;
        pos = float3(x - side * .59f * spread + .31f * sin(j * 14) - .33f * plume, .026f + plume,
                     -10.66f + x * .73f + side * .85f * spread + .49f * cos(j * 14));
        vel = float3((v - .5f) * 4.f, j * 8.f - 2.f, side * (.35f + t * 2.7f));
        if (k > .891f) {
            // Curved fans peel off the two pontoon steps. Each filament
            // starts at a slightly different speed, height and tangent.
            float3 longitudinal = float3(.719f, 0, .695f);
            float3 outward = side * float3(-.695f, 0, .719f);
            float comb = fractal(float3(25.f * v, side, 3.77f));
            float fan = smoothstep(0.f, .18f, v) * (1 - smoothstep(.36f, 1.f, v));
            float jetHeight = (.25f + fan * (1.3f + 1.74f * comb)) * (.81f + .45f * r);
            float h = jetHeight * sin(t * 1.56f);
            float width = (1.35f + .64f * t * t + (j - .5f) * (.102f + .6f * t));
            pos = float3(.25f, .036f + h, -10.5f) + longitudinal * (-3.52f + 5.94f * v - 1.1f * t * t) +
                  outward * width;
            vel = outward * (1.2f + t) + longitudinal * (-1.7f) + float3(0, 5.8f - 5.f * t, 0);
        }
    }
    drops[id] = {float4(pos, k), float4(vel, 0)};
}
// The integer grid is persistent. Apply only the difference in cell mass
// and quantized momentum for each advancing particle. This is equivalent to
// rebuilding the grid, without visiting frozen particles for a second pass.
int gridAddress(float3 p) {
    int3 i = int3(floor((p - waterMin) / cellWidth));
    if (any(i < 0) || any(i >= int3(waterDim)))
        return -1;
    return (i.z * WATER_Y + i.y) * WATER_X + i.x;
}
int3 momentum(float3 v) {
    return int3(clamp(v, -30.f, 30.f) * 256.f);
}
void addToCell(device GridCell *cells, int id, int count, int3 v) {
    if (id < 0)
        return;
    device GridCell &c = cells[id];
    if (count)
        atomic_fetch_add_explicit(&c.n, count, memory_order_relaxed);
    if (v.x)
        atomic_fetch_add_explicit(&c.x, v.x, memory_order_relaxed);
    if (v.y)
        atomic_fetch_add_explicit(&c.y, v.y, memory_order_relaxed);
    if (v.z)
        atomic_fetch_add_explicit(&c.z, v.z, memory_order_relaxed);
}
kernel void deposit(device const Particle *drops [[buffer(0)]], device GridCell *cells [[buffer(1)]],
                    uint id [[thread_position_in_grid]]) {
    Particle p = drops[id];
    addToCell(cells, gridAddress(p.p.xyz), 1, momentum(p.v.xyz));
}
kernel void normalizeGrid(device const int4 *sums [[buffer(0)]], constant Frame &f [[buffer(1)]],
                          texture3d<half, access::write> field [[texture(0)]],
                          uint3 i [[thread_position_in_grid]]) {
    int4 c = sums[(i.z * WATER_Y + i.y) * WATER_X + i.x];
    float3 velocity = float3(c.yzw) / (256.f * max(1, c.x));
    float rest = max(1.f, float(f.count.x) * .000014f);
    float density = float(c.x);
    if (all(i > 0u) && all(i + 1u < uint3(WATER_X, WATER_Y, WATER_Z))) {
        uint k = (i.z * WATER_Y + i.y) * WATER_X + i.x;
        int adjacent = sums[k + 1].x + sums[k - 1].x + sums[k + WATER_X].x + sums[k - WATER_X].x +
                       sums[k + WATER_X * WATER_Y].x + sums[k - WATER_X * WATER_Y].x;
        density = .34f * density + .11f * float(adjacent);
    }
    field.write(half4(float4(velocity, density / rest)), i);
}
// Weakly compressible particle-in-cell pressure and velocity exchange. Each particle
// retains its own velocity, even where several particles share a frozen grid cell.
kernel void advanceWater(device Particle *drops [[buffer(0)]], device GridCell *cells [[buffer(1)]],
                         constant Frame &f [[buffer(2)]], texture3d<half> field [[texture(0)]],
                         uint id [[thread_position_in_grid]]) {
    Particle a = drops[id];
    float3 p = a.p.xyz, v = a.v.xyz;
    float dt = localRate(p, f) * (1.f / 120.f);
    if (dt == 0.f)
        return;
    float3 uv = (p - waterMin) / waterBox, h = 1.f / waterDim;
    float4 sample = float4(field.sample(border3, uv));
    float3 grad = 0.f;
    for (uint axis = 0; axis < 3; axis++) {
        float3 d = 0;
        d[axis] = h[axis];
        float lo = float(field.sample(border3, uv - d).w), hi = float(field.sample(border3, uv + d).w);
        grad[axis] = (max(hi - 1.f, 0.f) - max(lo - 1.f, 0.f)) / (2.f * cellWidth);
    }
    float3 pressure = -5.8f * grad / max(sample.w, .85f);
    float3 visc = (sample.xyz - v) * 4.35f * saturate(sample.w);
    v += dt * (clamp(pressure, -51.f, 51.f) + visc + float3(0, -9.81f, 0));
    v = clamp(v, -25.f, 25.f);
    p += v * dt;
    float surface = p.y < .19f ? swell(p.xz, a.v.w).x : 0.f;
    if (p.y < surface) {
        p.y = surface + .001f;
        v.y = abs(v.y) * .19f;
        v.xz *= exp(-2.75f * dt);
    }
    // Oriented capsule colliders follow the fuselage and the two floats.
    float3 rel = p - f.plane.xyz;
    if (dot(rel, rel) < 42.f) {
        float3 axis = f.longitudinal.xyz;
        float x = dot(rel, axis);
        float3 delta = rel - clamp(x, -2.3f, 3.23f) * axis;
        float radius = .72f;
        if (dot(rel, f.vertical.xyz) < -.79f) {
            float side = dot(rel, f.lateral.xyz) < 0 ? -1.f : 1.f;
            delta =
                rel - clamp(x, -4.63f, 3.56f) * axis + 1.38f * f.vertical.xyz - side * 1.52f * f.lateral.xyz;
            radius = .323f;
        }
        float r = length(delta);
        if (r < radius && r > .0001f) {
            float3 normal = delta / r;
            p += normal * (radius - r);
            v -= 1.37f * min(0.f, dot(v, normal)) * normal;
        }
    }
    int origin = gridAddress(a.p.xyz), target = gridAddress(p);
    if (origin == target)
        addToCell(cells, origin, 0, momentum(v) - momentum(a.v.xyz));
    else {
        addToCell(cells, origin, -1, -momentum(a.v.xyz));
        addToCell(cells, target, 1, momentum(v));
    }
    drops[id] = {float4(p, a.p.w), float4(v, a.v.w + dt)};
}
// Surface aeration is a transported scalar, independent of the visual noise.
// Entrained air builds in shearing jets, decays in calmer water and freezes
// exactly beyond the beam. The second channel is local time for foam filaments.
kernel void aerate(constant Frame &f [[buffer(0)]], texture3d<half> field [[texture(0)]],
                   texture3d<half> prev [[texture(1)]], texture3d<half, access::write> next [[texture(2)]],
                   uint3 i [[thread_position_in_grid]]) {
    float3 uv = (float3(i) + .5f) / waterDim;
    float3 p = waterMin + waterBox * uv;
    bool seed = f.count.y == 0;
    float dt = localRate(p, f) / 120.f;
    if (!seed && dt == 0) {
        next.write(prev.read(i), i);
        return;
    }
    float4 cell = float4(field.read(i));
    float2 history = seed ? float2(0) : float2(prev.sample(border3, uv - cell.xyz * dt / waterBox).xy);
    float foam = 0.f;
    if (cell.w > .004f) {
        float3 h = 1.f / waterDim;
        float3 dx = float3(field.sample(border3, uv + float3(h.x, 0, 0)).xyz -
                           field.sample(border3, uv - float3(h.x, 0, 0)).xyz);
        float3 dy = float3(field.sample(border3, uv + float3(0, h.y, 0)).xyz -
                           field.sample(border3, uv - float3(0, h.y, 0)).xyz);
        float3 dz = float3(field.sample(border3, uv + float3(0, 0, h.z)).xyz -
                           field.sample(border3, uv - float3(0, 0, h.z)).xyz);
        float vortex = length(float3(dy.z - dz.y, dz.x - dx.z, dx.y - dy.x)) / (2 * cellWidth);
        float edge = smoothstep(.009f, .143f, cell.w) * (1.f - smoothstep(.36f, 1.75f, cell.w));
        float crest = smoothstep(4.1f, 10.1f, p.y);
        float impact = saturate(-cell.y * .23f) * (1 - smoothstep(.15f, 1.35f, p.y));
        foam = saturate(edge * (.4f + crest * .93f) * smoothstep(.84f, 12.f, vortex) + impact + .22f * crest);
    }
    float amount = seed ? foam : mix(history.x * exp(-dt * .84f), 1.f, 1.f - exp(-foam * dt * 4.8f));
    next.write(half4(amount, seed ? 0.f : history.y + dt, 0, 0), i);
}
kernel void oceanClock(texture2d<float, access::read_write> ages [[texture(0)]],
                       constant Frame &f [[buffer(0)]], uint2 i [[thread_position_in_grid]]) {
    float2 xz = (float2(i) + .5f) / SEA_SIDE * 96.f - 48.f;
    float age = f.count.y == 0 ? 0.f : ages.read(i).r;
    ages.write(float4(f.count.y == 0 ? 0.f : age + localRate(float3(xz.x, 0, xz.y), f) / 120.f), i);
}

// Fire scalar channels are temperature, fuel, soot and local age. The flow field
// stores metres per second and the divergence before pressure projection.
kernel void seedFlame(texture3d<half, access::write> gas [[texture(0)]],
                      texture3d<half, access::write> velocity [[texture(1)]],
                      uint3 i [[thread_position_in_grid]]) {
    float3 q = (float3(i) + .5f) / fireDim;
    float3 p = (q - float3(.5, 0, .5)) * fireSize;
    float3 qn = p * float3(1.42, .79, 1.42);
    float n = fractal(qn + 2.4f * fractal(qn * 1.8f));
    float height = p.y;
    float2 plume = p.xz - float2(.12f * height + .26f * sin(2.51f * height), .17f * cos(3.6f * height));
    float r = length(float2(abs(plume.x) - .53f * saturate(1 - .31f * height), plume.y));
    float mask = 1 - smoothstep(.12f, 1.06f, r + .105f * height - 2.47f * (n - .5f));
    float hot = mask * saturate(1.36f - .255f * height + 1.33f * (n - .5f));
    float soot = saturate(1.07f + .083f * height - r + 1.74f * (n - .5f)) * smoothstep(1.18f, 2.93f, height) *
                 (1 - smoothstep(5.72f, 7.17f, height)) * (.58f + 1.23f * n);
    gas.write(half4(float4(hot, mask * exp(-p.y), soot, 0)), i);
    velocity.write(half4(float4(.43f * mask, 3.31f * hot + soot, 0, 0)), i);
}
kernel void burn(constant Frame &f [[buffer(0)]], texture3d<half> gas [[texture(0)]],
                 texture3d<half> vel [[texture(1)]], texture3d<half, access::write> next [[texture(2)]],
                 texture3d<half, access::write> flow [[texture(3)]], uint3 i [[thread_position_in_grid]]) {
    float3 uv = (float3(i) + .5f) / fireDim, world = flameMin(f) + uv * fireSize;
    float dt = localRate(world, f) / 120.f;
    half4 old = gas.read(i), previous = vel.read(i);
    if (dt == 0.f) {
        next.write(old, i);
        flow.write(previous, i);
        return;
    }
    float3 back = uv - float3(previous.xyz) * dt / fireSize;
    float3 adv = float3(gas.sample(border3, back).xyz);
    float3 v = float3(vel.sample(border3, back).xyz);
    float3 p = world - f.fire.xyz;
    float age = float(old.w) + dt;
    // A pair of leaking drums at the base continuously feed the flame.
    float r = length(float2(abs(p.x) - .6f, p.z));
    float source = (1 - smoothstep(.26f, .7f, r)) * (1 - smoothstep(.41f, .88f, p.y));
    float fuel = min(1.5f, adv.y + source * dt * 14);
    float reaction = min(fuel, dt * 6.5f * smoothstep(.19f, .66f, adv.x + source));
    float heat = clamp(adv.x + reaction * 1.33f + dt * (source * 4.f - .84f * adv.x - .21f), 0.f, 1.58f);
    float smoke = min(1.5f, (adv.z + reaction * .58f) * exp(-.43f * dt));
    float3 eddy = float3(sin(4 * p.z + 3 * age) + cos(5 * p.y - 6 * age), sin(6 * p.x + 4 * p.z),
                         cos(5 * p.x - 2 * age) + sin(4 * p.y - 3 * age));
    v += dt * (float3(1.3f, 10.8f * heat - 1.02f * smoke, 0) + eddy * (2 + 5 * heat) - v * 1.15f);
    next.write(half4(float4(heat, fuel - reaction, smoke, age)), i);
    flow.write(half4(float4(clamp(v, -7.f, 7.f), 0)), i);
}
kernel void divergence(texture3d<half> flow [[texture(0)]], texture3d<half, access::write> div [[texture(1)]],
                       texture3d<half, access::write> pressure [[texture(2)]],
                       uint3 i [[thread_position_in_grid]]) {
    float3 uv = (float3(i) + .5f) / fireDim;
    float d = 0;
    for (uint k = 0; k < 3; k++) {
        float3 h = 0;
        h[k] = 1.f / fireDim[k];
        d += float(flow.sample(smooth3, uv + h)[k]) - float(flow.sample(smooth3, uv - h)[k]);
    }
    div.write(half4(.5h * half(d)), i);
    pressure.write(half4(0), i);
}
kernel void jacobi(texture3d<half> p [[texture(0)]], texture3d<half> div [[texture(1)]],
                   texture3d<half, access::write> q [[texture(2)]], uint3 i [[thread_position_in_grid]]) {
    uint3 hi = uint3(FIRE_X - 1, FIRE_Y - 1, FIRE_Z - 1);
    half sum = 0;
    for (uint k = 0; k < 3; k++) {
        uint3 a = i, b = i;
        a[k] = i[k] ? i[k] - 1 : 0;
        b[k] = min(hi[k], i[k] + 1);
        sum += p.read(a).x + p.read(b).x;
    }
    q.write(half4((sum - div.read(i).x) / 6.h), i);
}
kernel void projectFlow(constant Frame &f [[buffer(0)]], texture3d<half> predicted [[texture(0)]],
                        texture3d<half> p [[texture(1)]],
                        texture3d<half, access::write> velocity [[texture(2)]],
                        uint3 i [[thread_position_in_grid]]) {
    float3 uv = (float3(i) + .5f) / fireDim;
    float rate = localRate(flameMin(f) + uv * fireSize, f);
    half4 v = predicted.read(i);
    if (rate > 0) {
        for (uint k = 0; k < 3; k++) {
            float3 h = 0;
            h[k] = 1.f / fireDim[k];
            v[k] -= half(.5f * rate) * (p.sample(smooth3, uv + h).r - p.sample(smooth3, uv - h).r);
        }
    }
    velocity.write(v, i);
}
