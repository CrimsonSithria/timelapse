#include <metal_stdlib>
#include <metal_raytracing>
using namespace metal;
using namespace raytracing;

struct Frame {
    float4 eye, forward, right, up, optics, vessel;
    float4 longitudinal, vertical, lateral;
    float4 motion, spin, signal;
    uint4 count;
    float4 weather, raft;
};
struct Particle {
    // p.w marks bulk water [0,1), airborne spray [1,2) or hull
    // ejecta [2,3). v.w accumulates the particle's own elapsed seconds.
    float4 p, v;
};
struct GridCell {
    atomic_int n, x, y, z, spray;
};
struct Totals {
    int n, x, y, z, spray;
};
static_assert(sizeof(GridCell) == sizeof(Totals) && sizeof(Totals) == WATER_CELL_INTS * sizeof(int),
              "Grid size mismatch");
struct Contact {
    float3 normal;
    float distance;
};
constant float3 waterMin(-19.2, -.48, -21.76);
constant float3 waterDim(WATER_X, WATER_Y, WATER_Z);
constant float cellWidth = .16;
constant float3 waterBox = waterDim * cellWidth;
constant sampler smooth3(coord::normalized, address::clamp_to_edge, filter::linear);
constant sampler border3(coord::normalized, address::clamp_to_zero, filter::linear);

float localRate(float3 p, constant Frame &f) {
    float3 d = p - f.eye.xyz;
    float z = dot(d, f.forward.xyz);
    return f.eye.w * smoothstep(f.forward.w, f.optics.w, z * rsqrt(max(1e-6f, dot(d, d)))) *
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
Contact roundedHull(float3 q, float3 halfSize, float radius) {
    float3 d = abs(q) - halfSize;
    float3 outer = max(d, 0.f);
    float r = length(outer);
    float side = max(d.x, max(d.y, d.z));
    float3 axis = side == d.y ? float3(0, 1, 0) : side == d.x ? float3(1, 0, 0) : float3(0, 0, 1);
    float3 normal = (r > .00001f ? outer / r : axis) * select(float3(-1), float3(1), q >= 0.f);
    return {normal, r + min(0.f, side) - radius};
}
void nearer(thread Contact &a, Contact b) {
    if (b.distance < a.distance)
        a = b;
}
Contact rescueHull(float3 q) {
    float u = saturate((q.x + 5.14f) / 10.52f);
    float a = saturate((u - .48f) / .52f);
    float breadth = (1.81f + .11f * sin(u * 3.14159f)) * (1.f - .985f * powr(a, 2.45f));
    float top = .98f + .53f * powr(u, 4.5f);
    float keel = -.85f + 1.82f * powr(u, 6.f);
    float height = .5f * (top - keel);
    float taper = smoothstep(keel, top * .45f, q.y);
    float flank = max(.12f, breadth * (.26f + .74f * taper));
    Contact hit =
        roundedHull(q - float3(.12f, top - height, 0), float3(5.15f, height - .11f, flank - .11f), .11f);
    // Normal of the flared bow redirects water outward and upward.
    hit.normal =
        normalize(hit.normal + abs(hit.normal.z) * float3(.85f * powr(a, 1.45f), .36f * (1 - taper), 0));
    nearer(hit, roundedHull(q - float3(-.58f, 2.07f, 0), float3(2.13f, 1.02f, 1.13f), .112f));
    return hit;
}
void strike(thread float3 &p, thread float3 &v, thread float &tag, constant Frame &f, uint id) {
    float3 rel = p - f.vessel.xyz;
    if (dot(rel, rel) > 68.f)
        return;
    float3x3 axes(f.longitudinal.xyz, f.vertical.xyz, f.lateral.xyz);
    float3 q = rel * axes;
    if (q.y > 3.43f || q.y < -1.94f || q.x > 5.66f || q.x < -5.66f)
        return;
    Contact h = rescueHull(q);
    if (h.distance >= 0.f)
        return;
    float3 n = axes * h.normal;
    p += (.003f - h.distance) * n;
    float3 frameVelocity = f.motion.xyz + cross(f.spin.xyz, rel);
    float3 relative = v - frameVelocity;
    float speed = -dot(relative, n);
    if (speed <= 0)
        return;
    uint state = id ^ 0x3bed52abu;
    float r = random01(state), theta = 6.2831853f * random01(state);
    float3 tangent = relative + speed * n;
    // An oblique hit skims along the surface. Faster normal impacts eject
    // some liquid into a fan in the local tangent plane.
    if (speed > 1.25f && r < smoothstep(1.25f, 7.6f, speed) * .87f) {
        float3 t = normalize(cross(n, abs(n.y) > .82f ? float3(1, 0, 0) : float3(0, 1, 0)));
        float3 fan = cos(theta) * t + sin(theta) * cross(n, t);
        float3 eject =
            .72f * tangent + speed * ((.16f + .54f * r) * n + (.28f + .48f * random01(state)) * fan);
        v = frameVelocity + eject * min(1.f, length(relative) / max(.01f, length(eject)));
        tag = 2.f + r;
    } else {
        v = frameVelocity + .94f * tangent + .095f * speed * n;
    }
}

// Initial condition of a plunging breaker. Each crest section has its own
// overturning angle. Sparse spindrift rides above the denser rolling sheet.
kernel void seedWater(device Particle *drops [[buffer(0)]], constant Frame &f [[buffer(1)]],
                      uint id [[thread_position_in_grid]]) {
    uint s = id + 3371 + (uint(f.weather.w) - 1u) * 7649u;
    float u = random01(s), t = random01(s), v = random01(s), j = random01(s), k = random01(s);
    // A SIMD group starts in the same patch, with independent jitter.
    // Nearby particles tend to enter or leave the flashlight cone together,
    // so the GPU can skip whole groups without lowering the particle count.
    uint patch = id >> 5;
    uint tile = scramble(patch + 559u);
    u = (float(tile & 15u) + u) / 16.f;
    t = (float((tile >> 6) & 15u) + t) / 16.f;
    k = (float((patch * 719u + 127u) & 1023u) + k) / 1024.f;
    float3 pos, vel;
    float tag = k;
    if (k < .13f) {
        // The incoming swell feeds the rear wall of the barrel. Its deeper
        // layers carry upward momentum while the lip falls toward the sea.
        float x = -12.72f + 16.61f * u;
        float mask = smoothstep(-12.76f, -10.6f, x) * (1.f - smoothstep(.36f, 3.96f, x));
        float crest = fractal(float3(x * .72f, 1.41f, 8.17f));
        float y = t * mask * (8.78f + .93f * sin(x * .51f) + 1.63f * (crest - .5f));
        float fold = fractal(float3(x * 1.56f, y * .72f, 1.67f));
        y *= .61f;
        float z = -20.46f - .25f * x + .412f * (crest - .5f) + 1.97f * (fold - .5f) +
                  .064f * (y - 4.95f) * (y - 4.95f) + (.87f + .24f * mask) * (v - .5f);
        pos = float3(x, y, z);
        vel = float3(.91f, 2.61f + 2.76f * fold, 1.68f + 2.2f * t);
    } else if (k < .142f) {
        // Backtrace a falling sheet just before impact on the wheelhouse.
        float span = -.83f + 4.39f * u;
        float ridge = fractal(float3(1.96f * span, 1.12f, .53f));
        float chop = fractal(float3(6.82f * span, t * 5.1f, 2.17f));
        float3x3 axes(f.longitudinal.xyz, f.vertical.xyz, f.lateral.xyz);
        float3 end = f.vessel.xyz + axes * float3(-2.96f + 2.71f * u, 3.21f, .84f * (v - .5f) + chop);
        float fall = t * (.47f + .19f * ridge);
        float3 speed = float3(1.44f + 1.52f * chop, -7.25f - 2.78f * ridge, 3.41f + 2.17f * chop);
        pos = end - speed * fall - float3(0, 4.905f * fall * fall, 0);
        pos += float3(chop - .5f, j - .5f, .47f - ridge) * (.18f + .43f * t);
        vel = speed + float3(0, 9.81f * fall, 0);
    } else if (k < .154f) {
        // Spindrift streaming off the lip, silhouetted against the barrel.
        float x = -9.8f + 7.74f * u;
        float comb = fractal(float3(x * 3.71f, 1.76f, 2.8f));
        float life = t * (.52f + .67f * comb);
        float3 start = float3(x, 6.29f + 1.36f * sin(x * .62f) + comb, -9.85f - .35f * x);
        float3 wind = float3(.32f + 2.65f * comb, -1.14f - 3.17f * v, .51f + 2.8f * j);
        pos = start + wind * life - float3(0, 4.905f * life * life, 0);
        vel = wind - float3(0, 9.81f * life, 0);
        tag = 1.f + k;
    } else if (k < .854f) {
        bool blown = k >= .767f;
        bool lip = k >= .626f;
        float x = lip && ((tile >> 10) & 255u) < 143u ? -7.6f + 9.45f * u : -18.85f + 24.8f * u;
        float heightMask = smoothstep(-19.1f, -14.f, x) * (1.f - smoothstep(-.72f, 5.85f, x));
        float breakZone = exp(-.16f * (x + 2.45f) * (x + 2.45f));
        float wind = fractal(float3(.67f * x, 1.3f, 7.2f)) - .5f;
        float chop = fractal(float3(2.17f * x, 6.43f, 5)) - .5f;
        heightMask *= .68f + .067f * (f.weather.x - .68f);
        breakZone *= 1.29f;
        float height = .21f + heightMask * (11.35f + .98f * sin(.52f * x + .75f) + 2.3f * wind);
        float curl = 3.98f + 1.04f * breakZone + .28f * sin(.85f * x) + .76f * wind + .46f * chop;
        if (lip)
            t = .74f + .26f * t;
        float theta = t * curl;
        float grit = fractal(float3(1.41f * x, 8.7f * t, .71f)) - .5f;
        float riffle = fractal(float3(4.57f * x, 28.f * t, grit * 1.22f)) - .5f;
        float billow = smoothstep(.43f, 1.f, t);
        float roll = heightMask * (.37f + .82f * billow);
        float thickness = mix(1.36f, .27f, smoothstep(.15f, .98f, t));
        float width = ((v - .5f) * thickness + roll * (grit + .61f * riffle)) * (.1f + .9f * heightMask);
        float radius = (4.82f + .58f * wind) * heightMask;
        float reach = radius * sin(theta);
        float crest = -14.61f - .297f * x + .68f * wind + .32f * sin(x * 1.27f);
        crest += 1.16f - 1.38f * smoothstep(-4.f, .9f, x);
        float lift = .5f * height * (1 - cos(theta));
        float fray = blown ? (.24f + 2.39f * random01(s)) * (.3f + .68f * random01(s) + grit) : 0.f;
        pos = float3(x + roll * (.58f * grit + .34f * riffle) + .62f * fray,
                     lift - width * cos(theta) + roll * riffle + fray * (1.51f - .67f * fray),
                     crest - reach - width * sin(theta) + roll * grit + fray);
        float plunge = smoothstep(3.18f, 4.95f, theta);
        vel = float3(1.27f + 2.35f * billow + 1.64f * grit, 1.14f + 5.1f * sin(theta) - plunge * 3.45f,
                     .91f + t * 3.94f - 1.4f * cos(theta)) +
              float3(riffle, grit, -riffle) * 2.54f;
        // Strips tear away at different points along the lip. Carry them
        // forward on ballistic paths before the first playable instant.
        float shred = fractal(float3(x * 3.77f, 1.71f, 8.42f));
        float strip = fractal(float3(x * 9.94f, 3.91f, .82f));
        float trail = smoothstep(.843f, 1.f, t) * (.33f + .82f * breakZone);
        float age = trail * (.025f + .23f * shred + .106f * strip + .182f * v);
        vel += float3(.72f, 1.42f * shred - 1.f, .6f * strip) * trail;
        pos += vel * age - float3(0, 4.905f * age * age, 0);
        vel.y -= 9.81f * age;
        float atomized = smoothstep(.017f, .162f, age + .034f * (.5f - strip));
        if (blown || random01(s) < atomized) {
            float3 eddy = float3(random01(s), random01(s), random01(s)) - .5f;
            pos += eddy * (.24f + .94f * trail);
            vel += eddy * 3.5f;
            tag = 1.f + k;
        }
    } else if (k < .936f) {
        // Droplets already in flight at the instant the game freezes.
        float side = ((tile >> 14) & 255u) < 49u ? -1.f : 1.f;
        float jet = fractal(float3(19.f * u, side, 2.67f));
        float tooth = fractal(float3(72.f * u, side, 3.82f));
        float3x3 axes(f.longitudinal.xyz, f.vertical.xyz, f.lateral.xyz);
        // Paired bow fans. Start at the flare, where the displaced
        // sheet is rolled sideways and out along either chine.
        float bow = .26f + 4.76f * u;
        float flank = 1.91f * (1.f - .92f * powr(u, 2.45f));
        float3 root = float3(bow, -.49f + u * u * .64f, side * flank);
        root.y -= .49f * bow * .48f;
        float3 launch =
            axes * float3(-3.16f + jet * 1.84f, 2.04f + 6.39f * jet * jet, side * (1.19f + 3.71f * jet));
        float age = t * (.38f + .61f * tooth);
        launch.x += 3.1f * (tooth - .5f);
        launch.z += (tooth - .5f) * 5.2f;
        launch += float3(random01(s) - .5f, random01(s) - .5f, random01(s) - .5f) * (.47f + 3.08f * v * v);
        pos = f.vessel.xyz + axes * root + age * launch - float3(0, 4.905f * age * age, 0);
        vel = launch - float3(0, 9.81f * age, 0);
        tag = 1.f + k;
    } else {
        // Entrained air and upward splash at the foot of the collapsing barrel.
        float shore = -9.5f + 10.1f * u;
        float force = fractal(float3(shore * 1.37f, v * 1.67f, .23f));
        float stripe = fractal(float3(shore * 6.51f, 2.63f, 1.15f));
        float age = t * .83f;
        float3 launch = float3(.53f + 4.83f * stripe + 1.54f * j, .71f + 7.97f * force,
                               1.21f + 4.17f * v + 2.41f * (stripe - .5f));
        pos = float3(shore, .021f, -12.18f - .23f * shore + 1.12f * (v - .5f) + 1.27f * (force - .5f)) +
              age * launch - float3(0, 4.905f * age * age, 0);
        vel = launch - float3(0, 9.81f * age, 0);
        tag = 1.f + k;
    }
    pos.y = max(.01f, pos.y);
    strike(pos, vel, tag, f, id);
    drops[id] = {float4(pos, tag), float4(vel, 0)};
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
void addToCell(device GridCell *cells, int id, int count, int3 v, int dispersed) {
    if (id < 0)
        return;
    device GridCell &c = cells[id];
    if (dispersed)
        atomic_fetch_add_explicit(&c.spray, dispersed, memory_order_relaxed);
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
    addToCell(cells, gridAddress(p.p.xyz), 1, momentum(p.v.xyz), int(p.p.w >= 1.f));
}
kernel void normalizeGrid(device const Totals *sums [[buffer(0)]], constant Frame &f [[buffer(1)]],
                          texture3d<half, access::write> field [[texture(0)]],
                          texture3d<half, access::write> phases [[texture(1)]],
                          uint3 i [[thread_position_in_grid]]) {
    Totals c = sums[(i.z * WATER_Y + i.y) * WATER_X + i.x];
    float3 velocity = float3(c.x, c.y, c.z) / (256.f * max(1, c.n));
    float rest = max(1.f, float(f.count.x) * .000014f);
    float2 mass = float2(c.n - c.spray, c.spray);
    if (all(i > 0u) && all(i + 1u < uint3(WATER_X, WATER_Y, WATER_Z))) {
        uint k = (i.z * WATER_Y + i.y) * WATER_X + i.x;
        int2 adjacent = 0;
        for (int j = 0; j < 3; ++j) {
            uint stride = j == 0 ? 1 : j == 1 ? WATER_X : WATER_X * WATER_Y;
            Totals a = sums[k - stride], b = sums[k + stride];
            int spray = a.spray + b.spray;
            adjacent += int2(a.n + b.n - spray, spray);
        }
        mass = .34f * mass + .11f * float2(adjacent);
    }
    // Dispersed droplets keep their mass and momentum, but are too
    // far apart to exert the bulk pressure of a continuous liquid.
    phases.write(half4(half2(mass / rest), 0, 0), i);
    field.write(half4(float4(velocity, (mass.x + .15f * mass.y) / rest)), i);
}
// Integrate attenuation from each illuminated grid cell toward the light.
// Without depth falloff, shining through the whole barrel at once shears
// out a circular plug. Mist attenuates the beam less than solid water.
kernel void waterLight(constant Frame &f [[buffer(0)]], texture3d<half> phases [[texture(0)]],
                       texture3d<half, access::write> light [[texture(1)]],
                       uint3 i [[thread_position_in_grid]]) {
    float3 q = (float3(i) + .5f) / waterDim;
    float3 p = waterMin + q * waterBox;
    float3 toEye = normalize(f.eye.xyz - p);
    if (dot(-toEye, f.forward.xyz) < f.forward.w - .009f) {
        light.write(half4(1), i);
        return;
    }
    float depth = 0;
    for (int k = 0; k < 22 && depth < 5.5f; ++k) {
        float step = .137f + .024f * k;
        float distance = (.137f + .012f * k) * (k + .5f);
        float2 mass = float2(phases.sample(border3, q + distance * toEye / waterBox).xy);
        depth += step * dot(min(mass, float2(1.34f)), float2(9.48f, 2.12f));
    }
    light.write(half4(.027f + .973f * exp(-depth)), i);
}
// Weakly compressible particle-in-cell pressure and velocity exchange. Each particle
// retains its own velocity, even where several particles share a frozen grid cell.
kernel void advanceWater(device Particle *drops [[buffer(0)]], device GridCell *cells [[buffer(1)]],
                         constant Frame &f [[buffer(2)]], texture3d<half> field [[texture(0)]],
                         texture3d<half> light [[texture(1)]], uint id [[thread_position_in_grid]]) {
    Particle a = drops[id];
    float3 p = a.p.xyz, v = a.v.xyz;
    float dt = localRate(p, f) * (1.f / 120.f);
    if (dt == 0.f)
        return;
    float3 uv = (p - waterMin) / waterBox, h = 1.f / waterDim;
    if (all(uv >= 0.f) && all(uv <= 1.f))
        dt *= float(light.sample(smooth3, uv).x);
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
    if (a.p.w >= 1.f) {
        // Air drag affects airborne droplets much more than the bulk water.
        float3 wind = float3(1.46f, 0, .83f);
        float size = float(scramble(id + 147) >> 8) / 16777216.f;
        float drag = .075f + 2.34f * (1.f - size) * (1.f - size);
        v += (wind - v) * min(.36f, dt * length(wind - v) * drag);
    }
    v = clamp(v, -25.f, 25.f);
    p += v * dt;
    float tag = a.p.w;
    // A fragmented, fast, falling sheet tears into individual droplets.
    // This transition is local and one way until impact with the ocean.
    if (tag < 1.f && sample.w < .31f && v.y < -3.5f && p.y > .31f) {
        uint state = id ^ uint(a.v.w * 120.f);
        float breakup = (1.f - smoothstep(.046f, .31f, sample.w)) * smoothstep(3.5f, 8.5f, -v.y);
        if (random01(state) < 14.f * dt * breakup) {
            tag += 1.f;
            v += (float3(random01(state), random01(state), random01(state)) - .5f) * 1.92f;
        }
    }
    float surface = p.y < .19f ? swell(p.xz, a.v.w).x : 0.f;
    if (p.y < surface) {
        p.y = surface + .001f;
        uint state = id ^ 0x5193a77bu;
        float energy = -v.y;
        if (energy > 3.2f && random01(state) < .56f) {
            float a0 = 6.2831853f * random01(state);
            float splash = energy * (.24f + .53f * random01(state));
            v = float3(.56f * v.x + .51f * splash * cos(a0), .73f * splash,
                       .56f * v.z + .51f * splash * sin(a0));
            tag = 1.f + random01(state);
        } else {
            v.y = abs(v.y) * .096f;
            v.xz *= exp(-3.5f * dt);
        }
    }
    strike(p, v, tag, f, id);
    int wasSpray = int(a.p.w >= 1.f), spray = int(tag >= 1.f);
    int origin = gridAddress(a.p.xyz), target = gridAddress(p);
    if (origin == target)
        addToCell(cells, origin, 0, momentum(v) - momentum(a.v.xyz), spray - wasSpray);
    else {
        addToCell(cells, origin, -1, -momentum(a.v.xyz), -wasSpray);
        addToCell(cells, target, 1, momentum(v), spray);
    }
    drops[id] = {float4(p, tag), float4(v, a.v.w + dt)};
}
// Surface aeration is a transported scalar, independent of the visual noise.
// Entrained air builds in shearing jets, decays in calmer water and freezes
// exactly beyond the beam. The second channel is local time for foam filaments.
kernel void aerate(constant Frame &f [[buffer(0)]], texture3d<half> field [[texture(0)]],
                   texture3d<half> prev [[texture(1)]], texture3d<half, access::write> next [[texture(2)]],
                   texture3d<half> light [[texture(3)]], uint3 i [[thread_position_in_grid]]) {
    float3 uv = (float3(i) + .5f) / waterDim;
    float3 p = waterMin + waterBox * uv;
    bool seed = f.count.y == 0;
    float dt = seed ? 0.f : localRate(p, f) * float(light.read(i).x) / 120.f;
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
    float3 p = float3(xz.x, 0, xz.y);
    bool seed = f.count.y == 0;
    float2 old = seed ? float2(0) : ages.read(i).xy;
    float dt = seed ? 0.f : localRate(p, f) / 120.f;
    float wake = old.y;
    if (seed || dt > 0) {
        float3 local = (p - f.vessel.xyz) * float3x3(f.longitudinal.xyz, f.vertical.xyz, f.lateral.xyz);
        float width = abs(local.z);
        float trail = 1.81f - .046f * local.x * max(0.f, local.x) + .39f * max(0.f, -local.x - 2.f);
        float distance = (width - trail) * 1.56f;
        float crossing = 1 - smoothstep(.55f, 1.47f, abs(local.y));
        float foam = exp(-distance * distance) * smoothstep(-9.f, -1.f, local.x) *
                     (1 - smoothstep(2.9f, 5.4f, local.x));
        foam += exp(-.26f * width * width) * smoothstep(-10.5f, -5.f, local.x) *
                (1 - smoothstep(-5.f, -3.9f, local.x));
        float injection = saturate(foam * crossing);
        wake =
            seed ? injection
                 : mix(old.y * exp(-.81f * dt), 1.f, 1.f - exp(-dt * injection * 8.f * length(f.motion.xyz)));
    }
    ages.write(float4(old.x + dt, wake, 0, 0), i);
}
// The launch travels farther than the breaker grid. A second droplet pool
// follows the hull, emitting sheets from each chine as the bow hits chop.
// Existing droplets stay in world coordinates, including after a turn.
kernel void bowWake(device Particle *wake [[buffer(0)]], constant Frame &f [[buffer(1)]],
                    uint id [[thread_position_in_grid]]) {
    if (!f.count.y) {
        wake[id] = {float4(0, -1, 0, -1), float4(0)};
        return;
    }
    Particle drop = wake[id];
    float3 p = drop.p.xyz, v = drop.v.xyz;
    if (drop.p.w > 0.f) {
        float dt = localRate(p, f) / 120.f;
        if (dt == 0.f)
            return;
        float3 wind = float3(1.27f * f.weather.x, 0, .54f);
        v += (wind - v) * min(.21f, dt * length(wind - v) * (.052f + .58f * drop.v.w));
        v.y -= 9.81f * dt;
        p += v * dt;
        drop.p.w -= dt;
        if (p.y < .014f)
            drop.p.w = -1;
        wake[id] = {float4(p, drop.p.w), float4(v, drop.v.w)};
        return;
    }
    float speed = length(f.motion.xz);
    if (speed < .31f)
        return;
    uint seed = scramble(id + uint(f.vessel.w * 120.f) * 109109u);
    if (random01(seed) > .009f * saturate(.26f * speed))
        return;
    float along = random01(seed);
    float side = (id & 1u) ? 1.f : -1.f;
    float3x3 basis(f.longitudinal.xyz, f.vertical.xyz, f.lateral.xyz);
    float x = 1.08f + 3.36f * along;
    float width = 1.86f * (1.f - .95f * powr((x + .09f) / 5.47f, 2.45f));
    float3 r = basis * float3(x, 0, side * width);
    p = f.vessel.xyz + r;
    float chop = sin(f.vessel.w * 8.7f + along * 4.6f + side);
    p.y = .102f + .051f * chop;
    if (localRate(p, f) < .01f)
        return;
    float slam = saturate(.41f - .31f * (f.motion.y + cross(f.spin.xyz, r).y) + .21f * chop);
    float drag = random01(seed);
    float burst = (.44f + .24f * speed) * (.8f + .32f * f.weather.x) * (.51f + .76f * slam);
    float air = random01(seed);
    v = f.motion.xyz + basis * float3(-1.44f - 1.72f * air, burst * (1.03f + 3.74f * air * air),
                                      side * burst * (1.38f + 2.84f * drag));
    wake[id] = {float4(p, .7f + .54f * air), float4(v, drag * drag)};
}
