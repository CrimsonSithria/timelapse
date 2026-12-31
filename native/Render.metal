inline float sq(float x) {
    return x * x;
}
struct Vertex {
    float4 pos, normal, material, local;
};
// The sun in Cape Hill is centered on pixel (2463,977). Rotate the world
// about Y once so shadows, glints and the visible disk stay aligned.
constant float3 sunDir(.38275f, .07127f, -.92115f);
constant float3 sunlight(1.f, .693f, .393f);
constant sampler skySampler(coord::normalized, s_address::repeat, t_address::clamp_to_edge, filter::linear,
                            mip_filter::linear);
float3 sky(float3 d, texture2d<float> env, float lod = 0) {
    float2 uv = float2(.60144f + (atan2(d.x, -d.z) - .394f) * .159154943f,
                       .5f - asin(clamp(d.y, -1.f, 1.f)) * .318309886f);
    float3 s = env.sample(skySampler, uv, level(lod)).rgb;
    // Keep the solar disc bright while limiting single-pixel fireflies.
    float peak = max(s.r, max(s.g, s.b));
    s *= min(1.f, 24.f / max(.001f, peak));
    float sunset = powr(saturate(dot(d, sunDir)), 6.f);
    return s * mix(float3(.75, .907, 1.13), float3(.826, .625, .44), sunset);
}
float3 worldLight(float3 d, texture2d<float> env, float lod) {
    float3 sea = float3(.022, .059, .074) * (.66f + .34f * d.y);
    if (d.y < -.1f)
        return sea;
    float3 skyColor = sky(d, env, lod);
    return mix(sea, skyColor, smoothstep(-.1f, .01f, d.y));
}
float fifth(float x) {
    return sq(sq(x)) * x;
}
float3 fresnel(float3 f0, float nv) {
    return f0 + (1 - f0) * fifth(1 - saturate(nv));
}
// GGX normal distribution and height-correlated Smith visibility.
float3 highlight(float3 n, float3 v, float3 l, float rough, float3 f0) {
    float3 h = normalize(v + l);
    float nl = saturate(dot(n, l)), nv = max(.001f, dot(n, v)), nh = saturate(dot(n, h));
    float a2 = sq(sq(rough));
    float D = a2 / max(1e-8f, sq(1.f + sq(nh) * (a2 - 1.f)));
    float vis = .5f / max(.0001f, nl * sqrt(sq(nv) * (1 - a2) + a2) + nv * sqrt(sq(nl) * (1 - a2) + a2));
    return min(float3(16), D * vis * fresnel(f0, dot(v, h)));
}
float2 interval(float3 o, float3 d, float3 lo, float3 hi) {
    float3 inv = 1.f / select(d, float3(.00001f), abs(d) < .00001f);
    float3 a = (lo - o) * inv, b = (hi - o) * inv;
    float3 lower = min(a, b), upper = max(a, b);
    return float2(max(0.f, max(lower.x, max(lower.y, lower.z))), min(upper.x, min(upper.y, upper.z)));
}
struct Hit {
    float dist;
    float3 n;
    float4 mat;
    float3 model;
    uint start;
};
Hit closest(primitive_acceleration_structure scene, device const Vertex *vs, float3 o, float3 d,
            float limit) {
    intersector<triangle_data> query;
    query.assume_geometry_type(geometry_type::triangle);
    auto h = query.intersect(ray(o, d, .013f, limit), scene);
    if (h.type != intersection_type::triangle)
        return {limit, float3(0), float4(0, 0, 0, -1), float3(0), 0};
    uint i = h.primitive_id * 3;
    float2 uv = h.triangle_barycentric_coord;
    float3 n = normalize(vs[i].normal.xyz * (1 - uv.x - uv.y) + vs[i + 1].normal.xyz * uv.x +
                         vs[i + 2].normal.xyz * uv.y);
    return {h.distance, dot(n, d) > 0 ? -n : n, vs[i].material,
            vs[i].local.xyz * (1 - uv.x - uv.y) + vs[i + 1].local.xyz * uv.x + vs[i + 2].local.xyz * uv.y, i};
}
bool shadow(primitive_acceleration_structure scene, float3 origin, float3 dir, float distance) {
    intersector<triangle_data> query;
    query.assume_geometry_type(geometry_type::triangle);
    query.accept_any_intersection(true);
    auto h = query.intersect(ray(origin, dir, .018f, distance), scene);
    return h.type == intersection_type::triangle;
}
// Sample the same base-color maps on secondary rays as on the camera ray.
// The small roughness footprint suppresses shimmer in distant water reflections.
using SurfaceMaps = array<texture2d<float>, SURFACE_COUNT>;
float3 bounceLight(Hit h, SurfaceMaps maps, float lod) {
    if (h.mat.w == 4.f)
        return h.mat.rgb * 5.f;
    int k = int(h.mat.w);
    if (k >= 10 && k <= 18) {
        constexpr sampler reflectedMap(coord::normalized, address::repeat, filter::linear,
                                       mip_filter::linear);
        int tex = k < 13 ? 6 + 3 * (k - 10) : k < 15 ? 15 : k + 1;
        float3 painted = maps[tex].sample(reflectedMap, h.model.xy, level(max(lod, 2.f))).rgb;
        if (k == 13)
            painted *=
                mix(float3(1), float3(.988, .196, .086),
                    smoothstep(.026f, .17f, painted.g - painted.b) * smoothstep(.21f, .59f, painted.r));
        h.mat.rgb = painted;
    }
    return h.mat.rgb *
           (float3(.17, .23, .28) * (.74f + .43f * h.n.y) + sunlight * 1.8f * saturate(dot(sunDir, h.n)));
}
float3 reflected(primitive_acceleration_structure scene, device const Vertex *v, float3 origin, float3 dir,
                 texture2d<float> env, SurfaceMaps maps, float lod = 0) {
    Hit h = closest(scene, v, origin, dir, 110.f);
    if (h.mat.w < 0)
        return worldLight(dir, env, lod);
    return bounceLight(h, maps, lod);
}
// Painted fleet number, in the local plane of each wheelhouse side.
float fleetNumber(float2 p) {
    float2 radius = abs(p - float2(.094f, .14f)) - float2(.065f, .101f);
    float oval = length(max(radius, 0.f)) + min(max(radius.x, radius.y), 0.f);
    float zero = abs(oval - .005f) - .021f;
    float seven = min(max(abs(p.x - .331f) - .095f, abs(p.y - .256f) - .022f),
                      max(abs(p.x - .29f - .43f * p.y) - .025f, abs(p.y - .127f) - .117f));
    return 1.f - smoothstep(-.005f, .005f, min(zero, seven));
}
float3 channelLight(constant Frame &f) {
    return f.signal.w < 1.f ? float3(1, .029, .003) : float3(.02f, 1.f, .27f);
}
float halo(float3 o, float3 d, float limit, float3 lamp, float radius) {
    float3 v = lamp - o;
    float along = dot(v, d);
    if (along < 0 || along > limit + radius * 1.21f)
        return 0;
    float3 offset = v - d * along;
    float r = dot(offset, offset) / (radius * radius);
    return exp(-r * .87f) + .146f * exp(-r * .049f);
}
float3 launchLamps(float3 o, float3 d, float limit, constant Frame &f) {
    float3x3 axes(f.longitudinal.xyz, f.vertical.xyz, f.lateral.xyz);
    float3 deck = f.plane.xyz;
    float3 lamp = deck + axes * float3(1.59f, 3.56f, 0);
    float3 search = normalize(axes * float3(1, -.34f, .25f));
    float3 c = channelLight(f) * halo(o, d, limit, f.signal.xyz, .224f) * (.81f + .32f * f.signal.w);
    c += float3(1, .32f, .026f) * halo(o, d, limit, deck + axes * float3(-.82f, 4.43f, .896f), .23f) * 2.3f;
    c += float3(.82f, .91f, 1) * halo(o, d, limit, lamp, .29f) * 1.82f;
    c +=
        float3(.19f, .84f, .61f) * halo(o, d, limit, deck + axes * float3(1.17f, 3.4f, 1.13f), .113f) * 1.12f;
    // Integrate the finite searchlight cone through sea mist. Intersect
    // only the segment in front of the first visible surface.
    float2 hit = interval(o, d, lamp + float3(-2, -7, -4), lamp + float3(15, 2, 14));
    float end = min(hit.y, limit);
    float light = 0;
    if (end > hit.x) {
        float step = (end - hit.x) / 28.f;
        for (int i = 0; i < 28; ++i) {
            float3 v = o - lamp + d * (hit.x + (i + .5f) * step);
            float z = dot(v, search);
            float3 edge = v - search * z;
            float radius = .192f + .102f * max(0.f, z);
            float cone = exp(-1.58f * dot(edge, edge) / sq(radius));
            light += step * cone * smoothstep(0.f, .26f, z) / (1.f + .143f * z * z);
        }
    }
    return c + float3(.951f, .859f, .67f) * light * .315f;
}
float3 fireRay(float3 o, float3 d, float limit, texture3d<half> gas, constant Frame &f,
               thread float &transmit) {
    if (f.signal.w >= 0)
        return launchLamps(o, d, limit, f);
    float3 lo = flameMin(f);
    float2 range = interval(o, d, lo, lo + fireSize);
    float3 total = 0;
    float end = min(range.y, limit);
    for (float t = range.x + .03f; t < end && transmit > .016f; t += .064f) {
        float3 p = (o + t * d - lo) / fireSize;
        float4 g = float4(gas.sample(border3, p));
        if (g.x + g.y + g.z < .0005f)
            continue;
        float fade = saturate(16.f * min(min(p.x, 1 - p.x), min(p.z, 1 - p.z))) * saturate((1 - p.y) * 7);
        float3 drift = p * fireSize - float3(.29f, 2.8f, 0) * g.a;
        float curl = fractal(drift * float3(2.8, 1.6, 2.8));
        float tendril = fractal(drift * float3(7.4, 3.9, 7.4) + curl * 3.7f);
        float temp = saturate(g.r * (.24f + 1.36f * tendril + .48f * (curl - .5f)));
        float glow = smoothstep(.24f, .86f, temp);
        float soot = max(0.f, g.z) * smoothstep(.21f, .67f, .55f * curl + .45f * tendril) * 5.85f;
        float3 emission = float3(8.15f * glow, 2.85f * glow * sq(sq(temp)), .49f * powr(temp, 10.f));
        float ext = fade * (soot + glow * 3.52f + .17f * g.g);
        float ember = powr(saturate(noise3(drift * float3(29, 10, 29))), 58.f);
        float occlusion = 0;
        if (soot > .025f) {
            for (int i = 1; i <= 4; i++)
                occlusion += float(gas.sample(border3, p + (.26f * i * sunDir) / fireSize).z);
        }
        float3 smokeLight = float3(.015, .021, .029) + sunlight * .12f * exp(-2.f * occlusion);
        smokeLight += float3(.86, .124, .009) * glow;
        float3 light = emission * 1.68f + smokeLight * soot;
        light += float3(38, 8, .5) * ember * saturate(soot + glow + .2f * g.z);
        total += transmit * light * (.064f * fade);
        transmit *= exp(-.064f * ext);
    }
    return total;
}
float3 liquid(float3 p, float3 d, float3 n, float foam, bool breaker, primitive_acceleration_structure scene,
              device const Vertex *vs, texture2d<float> env, texture3d<half> field, texture3d<half> flame,
              SurfaceMaps maps, constant Frame &f) {
    n = dot(n, d) > 0 ? -n : n;
    float3 r = reflect(d, n);
    float fres = .0204f + .9796f * fifth(saturate(1 + dot(d, n)));
    float3 refl = reflected(scene, vs, p + n * .022f, r, env, maps, breaker ? 2.6f : 1.8f);
    float tr = 1.f;
    float3 fire = fireRay(p, r, 55, flame, f, tr);
    refl = refl * tr + fire;
    float3 bent = refract(d, n, .75188f);
    Hit sub = closest(scene, vs, p - n * .024f, bent, 6.f);
    float3 base = float3(.002, .018, .025);
    bool lit = !shadow(scene, p + n * .023f, sunDir, 60.f);
    float thickness = 0;
    float3 through = exp(-sub.dist * float3(1.56f, .86f, .73f));
    if (breaker) {
        // Integrate optical thickness towards the sun. A thin edge transmits
        // green-blue light while the core absorbs red almost immediately.
        for (int i = 0; i < 10; i++) {
            float3 q = (p + sunDir * (.115f + i * .267f) - waterMin) / waterBox;
            thickness += .267f * min(1.5f, float(field.sample(border3, q).w) * 1.65f);
        }
        float3 transmitted = exp(-float3(3.2, 1.62, 1.13) * thickness);
        // March the bent view ray through the finite liquid sheet. Thin
        // sections see the environment beyond the back face. Deep paths
        // converge to scattered ocean light instead of opaque surface color.
        float depth = 0, across = 0;
        for (int i = 0; i < 16; ++i) {
            float step = .088f + .017f * i;
            across += step;
            float3 q = (p + across * bent - waterMin) / waterBox;
            float mass = float(field.sample(border3, q).w);
            depth += step * saturate(mass * 2.75f);
            if (i > 1 && mass < .065f)
                break;
        }
        float3 extinction = exp(-float3(3.7f, 1.79f, 1.49f) * depth);
        through = exp(-float3(3.7f, 1.79f, 1.49f) * min(depth, sub.dist)) * exp(-.21f * sub.dist);
        float crest = smoothstep(.91f, 9.3f, p.y);
        float caustic = .33f + 1.23f * fractal(p * float3(1.89, .58, 1.42));
        float forwardScatter = .22f + .78f * powr(saturate(dot(d, sunDir)), 4.f);
        float3 behind = min(float3(1.66f), worldLight(normalize(mix(d, bent, .64f)), env, 3.5f));
        base = float3(.002, .012, .016) * (1.f + .58f * crest + .74f * caustic);
        base += behind * extinction * float3(.105, .235, .237) * (.45f + .55f * crest);
        if (lit)
            base += float3(.042, .191, .178) * transmitted * caustic * (.08f + crest) * forwardScatter;
        // Foam in the rolling pocket catches skylight only through
        // the overhang. Sample the density above the hit point.
        float shade = 0;
        for (int i = 0; i < 6; ++i) {
            float3 q = (p + float3(-.16f, 1, .18f) * (.29f + i * .87f) - waterMin) / waterBox;
            shade += min(1.f, float(field.sample(border3, q).w) * 2.5f);
        }
        float openness = .34f + .66f * exp(-1.46f * shade);
        refl *= (.196f + .66f * saturate(.27f + n.y)) * openness;
        base *= .55f + .45f * openness;
        foam *= .49f + .51f * openness;
    } else {
        // Integrate the nearby breaking sheet along rays reflected by the ocean.
        float2 span = interval(p, r, waterMin, waterMin + waterBox);
        if (span.x < span.y && r.y > .0f) {
            float step = max(.28f, (span.y - span.x) / 24.f);
            float optical = 0;
            for (float t = span.x + .12f; t < span.y && optical < 2.5f; t += step) {
                optical += step * min(1.f, float(field.sample(border3, (p + t * r - waterMin) / waterBox).w));
            }
            refl = mix(refl, float3(.011, .061, .077), 1 - exp(-2.25f * optical));
        }
    }
    if (sub.mat.w >= 0)
        base = mix(base, bounceLight(sub, maps, 1.42f), through);
    float3 c = mix(base, refl, fres);
    if (f.signal.w >= 0) {
        float3 mark = f.signal.xyz - p;
        float3 lens = f.plane.xyz + f.longitudinal.xyz * 1.59f + f.vertical.xyz * 3.56f - p;
        c += channelLight(f) * (.52f + f.signal.w) *
             (.023f + 5.2f * powr(saturate(dot(normalize(mark), r)), 93.f)) / (1 + dot(mark, mark) * .073f);
        c += float3(1, .82f, .54f) * (.02f + 5.6f * powr(saturate(dot(normalize(lens), r)), 114.f)) /
             (1 + dot(lens, lens) * .12f);
    }
    float spec = powr(saturate(dot(r, sunDir)), 1450.f) * 7.1f + .25f * powr(saturate(dot(r, sunDir)), 158.f);
    if (lit)
        c += sunlight * spec;
    float3 bubbles = float3(.297, .392, .44) * (.64f + .32f * n.y);
    if (lit)
        bubbles += sunlight * (.18f + .44f * saturate(dot(n, sunDir))) * exp(-thickness * 1.6f);
    if (f.signal.w >= 0) {
        bubbles *= float3(.47f, .6f, .72f);
        c *= float3(.59f, .82f, .83f);
    }
    c = mix(c, bubbles, foam);
    return c + localRate(p, f) * (float3(.070, .112, .127) + foam * .34f);
}
float seaDistance(float3 p, texture2d<float> clockMap) {
    float a = clockMap.sample(smooth3, p.xz / 96 + .5f).r;
    return p.y - swell(p.xz, a).x;
}
// Use the actual triangle UV basis. The source maps are OpenGL normal
// maps, with positive tangent Y pointing toward decreasing image rows.
float3 mappedNormal(device const Vertex *v, float3 n, float3 bump) {
    float2 a = v[1].local.xy - v[0].local.xy, b = v[2].local.xy - v[0].local.xy;
    float3 e = v[1].pos.xyz - v[0].pos.xyz, g = v[2].pos.xyz - v[0].pos.xyz;
    float det = a.x * b.y - a.y * b.x;
    float3 tangent = (e * b.y - g * a.y) * sign(det);
    tangent -= n * dot(n, tangent);
    if (dot(tangent, tangent) < 1.e-17f)
        return n;
    tangent = normalize(tangent);
    float3 bitangent = cross(n, tangent);
    bitangent *= sign(dot(bitangent, (e * b.x - g * a.x) * sign(det)));
    return normalize(n * max(.19f, bump.z) + tangent * bump.x + bitangent * bump.y);
}
float mistSample(texture3d<half> lattice, float3 q) {
    constexpr sampler tile(coord::normalized, address::repeat, filter::linear);
    float3 u = fract(q);
    return float(lattice.sample(tile, (floor(q) + .5f + u * u * (3 - 2 * u)) / float(lattice.get_width())).x);
}
kernel void traceScene(primitive_acceleration_structure scene [[buffer(0)]],
                       device const Vertex *vs [[buffer(1)]], constant Frame &f [[buffer(2)]],
                       texture2d<float> env [[texture(0)]], texture3d<half> field [[texture(1)]],
                       texture3d<half> gas [[texture(2)]], texture2d<float> clockMap [[texture(3)]],
                       texture2d<half, access::read_write> hdr [[texture(4)]],
                       array<texture2d<float>, SURFACE_COUNT> maps [[texture(5)]],
                       texture3d<half> foamHistory [[texture(5 + SURFACE_COUNT)]],
                       texture3d<half> phases [[texture(6 + SURFACE_COUNT)]],
                       texture3d<half> mistNoise [[texture(7 + SURFACE_COUNT)]],
                       uint2 gid [[thread_position_in_grid]]) {
    uint sampleId = f.count.y;
    float2 jitter = fract(.5f + float2(.75487767f, .56984029f) * float(sampleId));
    float2 uv = (float2(gid) + jitter) / float2(hdr.get_width(), hdr.get_height());
    float2 screen = float2(uv.x * 2 - 1, 1 - uv.y * 2);
    float3 o = f.eye.xyz;
    float3 d = normalize(f.forward.xyz + f.right.xyz * screen.x * f.up.w * f.right.w +
                         f.up.xyz * screen.y * f.right.w);
    float angle = float(sampleId) * 2.39996323f;
    float2 disk = float2(cos(angle), sin(angle)) * sqrt(float(sampleId) / float(STILL_SAMPLES));
    // Trace a thin lens focused on the aircraft. The first sample is always centered.
    float3 lens = .00156f * (f.right.xyz * disk.x + f.up.xyz * disk.y);
    d = normalize(d - lens * dot(d, f.forward.xyz) / 14.f);
    o += lens;
    float3 sunRay = normalize(sunDir + .00465f * float3(.935f * disk.x, disk.y, .347f * disk.x));
    Hit hit = closest(scene, vs, o, d, 160.f);
    float dist = hit.dist;
    float3 c = 0;
    bool sea = false;
    if (d.y < -.001f) {
        float nearT = (.18f - o.y) / d.y, farT = (-.18f - o.y) / d.y;
        if (nearT < dist) {
            // Bracket the first crossing, then refine. A single flat-plane
            // lookup shears the reflected shoreline at glancing angles.
            float t = nearT;
            float step = (farT - nearT) / 10.f;
            for (int k = 0; k < 10; k++) {
                t += step;
                if (seaDistance(o + t * d, clockMap) < 0)
                    break;
            }
            nearT = t - step;
            for (int k = 0; k < 5; k++) {
                float mid = .5f * (nearT + t);
                if (seaDistance(o + d * mid, clockMap) > 0)
                    nearT = mid;
                else
                    t = mid;
            }
            if (t < dist) {
                dist = t;
                sea = true;
            }
        }
    }
    // Trace coherent water and entrained spray independently. At a float
    // or the wing the same ray can see mist, a sheet and the aircraft behind it.
    float2 span = interval(o, d, waterMin, waterMin + waterBox);
    bool breaker = false;
    float mist = 0, sunMist = 0;
    float3 waveN = 0;
    float froth = 0;
    constexpr float iso = .118f;
    constexpr float step = .101f;
    for (float t = span.x; t < min(span.y, dist); t += step) {
        float3 at = o + d * t;
        float3 q = (at - waterMin) / waterBox;
        float2 mass = float2(phases.sample(border3, q).xy);
        if (mass.x + mass.y < .0008f)
            continue;
        float above = smoothstep(.04f, .49f, at.y);
        float rho = mass.x * above;
        if (rho < iso) {
            float haze = min(.72f, mass.y) * .56f + min(.24f, mass.x) * .37f;
            if (haze > .003f) {
                float age = float(foamHistory.sample(border3, q).y);
                float3 air = at - float3(1.36f, -.86f, 1.42f) * age;
                float3 billow = air * float3(3.82f, 2.7f, 3.31f);
                float wisps = .57f * mistSample(mistNoise, billow) +
                              .27f * mistSample(mistNoise, billow * 2.14f + 7.23f) +
                              .16f * mistSample(mistNoise, billow * 4.4f - 3.12f);
                float lace = mistSample(mistNoise, air * float3(12.4f, 7.12f, 15.3f) + wisps * 4.9f);
                float vapor = smoothstep(.32f, .79f, .67f * wisps + .33f * lace);
                float depth = step * haze * (.074f + 2.47f * vapor * vapor) * (.2f + .8f * above);
                float shadowMass = float(phases.sample(border3, q + sunDir * .34f / waterBox).x) +
                                   float(phases.sample(border3, q + sunDir * 1.14f / waterBox).x);
                mist += depth;
                sunMist += depth * exp(-3.51f * shadowMass);
            }
            continue;
        }
        float prior = t - step, hi = t;
        for (int k = 0; k < 4; k++) {
            float mid = (prior + hi) * .5f;
            float3 m = o + d * mid;
            float r = float(phases.sample(border3, (m - waterMin) / waterBox).x);
            if (r * smoothstep(.04f, .49f, m.y) > iso)
                hi = mid;
            else
                prior = mid;
        }
        dist = hi;
        breaker = true;
        q = (o + d * hi - waterMin) / waterBox;
        for (int k = 0; k < 3; k++) {
            float3 h = 0;
            h[k] = .94f / waterDim[k];
            waveN[k] = float(phases.sample(border3, q - h).x) - float(phases.sample(border3, q + h).x);
        }
        waveN = normalize(waveN - d * .034f);
        break;
    }
    float3 p = o + d * dist;
    if (breaker || sea) {
        float age = clockMap.sample(smooth3, p.xz / 96 + .5f).r;
        float3 n;
        if (breaker) {
            float3 location = (p - waveN * .084f - waterMin) / waterBox;
            float2 air = float2(foamHistory.sample(border3, location).xy);
            float3 flow = float3(field.sample(border3, location).xyz);
            float3 exposed = p - flow * min(air.y, .52f) * .34f;
            float3 q = float3(exposed.x * 2.71f - .56f * exposed.y, exposed.y * .92f, exposed.z * 2.56f);
            q.x += .65f * sin(.92f * p.y + .52f * p.z);
            float eddy = fractal(q * .62f);
            float3 cascade = q + 2.13f * eddy;
            float a = fractal(cascade), b = fractal(cascade * 3.5f + 3.4f);
            float fine = noise3(cascade * 12.1f + 2.57f * b);
            float3 streak = float3(a, b, fine) - .5f;
            float3 rippled = q * float3(5.16f, 2.8f, 4.41f) + (5.f * eddy + 2.34f * b);
            float3 detail =
                float3(noise3(rippled + 2.51f), noise3(rippled - 3.86f), noise3(rippled * 2.13f)) - .5f;
            n = normalize(waveN + streak * (.52f + .67f * air.x) + detail * (.37f + .39f * air.x));
            float crust = smoothstep(6.42f, 10.58f, p.y);
            float strands = .47f * a + .34f * b + .19f * fine;
            float crest = smoothstep(.77f, 1.14f, strands + .32f * crust + .18f * air.x);
            float lace = smoothstep(.612f, .778f, .61f * strands + .39f * eddy + .125f * air.x);
            float veins = smoothstep(.54f, .85f, b * .72f + fine * .28f) * smoothstep(.42f, .78f, eddy);
            float whitewater = smoothstep(.008f, .218f, float(phases.sample(border3, location).y));
            float rush = smoothstep(2.1f, 6.74f, -flow.y);
            float streaks = smoothstep(.48f, .73f, .49f * b + .29f * fine + .22f * eddy);
            froth =
                saturate(.77f * crest + .39f * lace + .27f * veins + whitewater * (.14f + .59f * streaks) +
                         rush * (.045f + .31f * streaks) + .66f * (1 - smoothstep(.05f, 1.31f, p.y)) * b);
            froth = saturate(froth * (.51f + .71f * fine));
        } else {
            float2 xz = p.xz;
            float2 slope = swell(xz, age).yz;
            float3 q = float3(xz * float2(1.8, 4.2), age * .54f);
            float a = fractal(q);
            float3 ripples = q * 2.12f + 3.2f * a;
            float b = fractal(ripples);
            float c = fractal(ripples * 2.63f + 3.f * b);
            float attenuation = 1.f - .93f * smoothstep(13.f, 76.f, dist);
            float2 capillary = float2(noise3(ripples * 5.41f + 3.1f), noise3(ripples * 5.41f - 1.19f)) - .5f;
            slope += float2(.42f * (b - .5f) + .14f * (c - .5f), .65f * (a - .5f) + .42f * (c - .5f)) *
                         attenuation +
                     capillary * .175f;
            n = normalize(float3(-slope.x * attenuation, 1, -slope.y * attenuation));
            float3 q0 = (float3(p.x, .14, p.z) - waterMin) / waterBox;
            float density = float(field.sample(border3, q0).w);
            float bubbles = float(foamHistory.sample(border3, q0).x);
            float plume = float(phases.sample(border3, q0).y);
            float wash = 1 - exp(-1.72f * density - .53f * mist - 1.17f * bubbles - 5.35f * plume);
            float foamNoise = .39f * a + .48f * b + .24f * c;
            froth = smoothstep(.692f - .159f * wash, .814f - .115f * wash, foamNoise) * (.09f + .58f * wash);
            froth += (.043f + .33f * smoothstep(.47f, .68f, b)) * wash;
            if (f.signal.w >= 0) {
                float2 offset = (float2(a, b) - .5f) * 1.16f;
                float wake = clockMap.sample(smooth3, (xz + offset) / 96 + .5f).y;
                float streak = smoothstep(.33f, .71f, .46f * foamNoise + .54f * c);
                froth = saturate(froth + wake * (.24f + .78f * streak));
                n = normalize(n + float3(offset.x, .21f, offset.y) * wake);
            }
        }
        c = liquid(p, d, n, froth, breaker, scene, vs, env, field, gas, maps, f);
    } else if (hit.mat.w < 0)
        c = sky(d, env);
    else {
        float3 n = hit.n, col = hit.mat.rgb;
        int kind = int(hit.mat.w);
        float3 model = hit.model;
        float rough = .52f, metal = 0;
        bool marine = kind >= 22 && kind <= 25;
        if (marine) {
            // Salt streaks and fine scratches follow the moving hull.
            float beads = fractal(model * float3(21.2f, 5.9f, 19.6f));
            float dirt = fractal(model * float3(3.76f, 12.6f, 3.71f));
            float chips = noise3(model * 96.3f);
            float seal = kind == 23 ? 1.f : 0.f;
            rough = kind == 25 ? .143f : kind == 24 ? .075f : .114f + .174f * beads + .17f * seal;
            metal = kind == 25 ? .94f : kind == 22 ? .153f : .015f;
            // Contrasting diagonal rescue flashes on the bow.
            if (kind == 22 && model.y < 1.32f && abs(model.z) > 1.11f && model.x > 1.6f) {
                float slash = model.x - .53f * model.y;
                if (slash > 1.9f && slash < 2.94f)
                    col =
                        slash < 2.05f || slash > 2.8f ? float3(.86f, .82f, .69f) : float3(.93f, .076f, .019f);
            }
            if (kind == 22 && abs(model.z) > 1.19f && abs(model.z) < 1.32f && model.y > 1.18f &&
                model.y < 1.76f) {
                float2 uv = float2(model.x * sign(model.z) + .37f, model.y - 1.25f) / 1.57f;
                col = mix(col, float3(.93f, .94f, .89f), fleetNumber(uv));
            }
            float wear = smoothstep(.6f, .82f, .37f * beads + .42f * dirt + .21f * chips);
            col *= .76f + .36f * chips + .18f * dirt - .28f * wear;
            float3 wrinkle = float3(beads - .5f, chips - .5f, dirt - .5f);
            n = normalize(n + wrinkle * (kind == 24 ? .065f : .111f));
        }
        bool scanned = kind >= 10 && kind <= 12;
        bool aircraft = kind >= 13 && kind <= 18;
        constexpr sampler assets(coord::normalized, address::repeat, filter::linear, mip_filter::linear);
        if (scanned) {
            int base = 6 + (kind - 10) * 3;
            float lod = clamp(log2(max(.5f, dist * (kind == 11   ? .043f
                                                    : kind == 10 ? .28f
                                                                 : .84f))),
                              0.f, 6.f);
            float3 arm = maps[base + 2].sample(assets, model.xy, level(lod)).rgb;
            col = maps[base].sample(assets, model.xy, level(lod)).rgb * mix(.28f, 1.f, arm.r);
            float3 bump = maps[base + 1].sample(assets, model.xy, level(lod)).rgb * 2 - 1;
            n = mappedNormal(vs + hit.start, n, bump);
            float wetness = 1.f - smoothstep(.07f, .62f, p.y + noise3(p * 4.7f) * .28f);
            col *= 1.f - .54f * wetness;
            metal = arm.b;
            rough = mix(max(.24f, arm.g), .128f, wetness);
        }
        if (aircraft) {
            int tex = kind <= 14 ? 15 : kind + 1;
            float lod = clamp(log2(max(.35f, dist * .068f)), 0.f, 5.f);
            col = maps[tex].sample(assets, model.xy, level(lod)).rgb;
            float wear = fractal(float3(model.xy * 252.f, model.z * .53f));
            float grain = noise3(float3(model.xy * 1394.f, 19.f));
            rough = kind == 15 ? .47f : kind == 13 ? .142f + wear * .24f : .355f;
            metal = kind == 15 ? .66f : kind == 13 ? .12f : .18f;
            if (kind == 13) {
                // Preserve the lettering and pinstripes while warming the
                // original yellow paint to high visibility rescue orange.
                float enamel = smoothstep(.026f, .17f, col.g - col.b) * smoothstep(.21f, .59f, col.r);
                col *= mix(float3(1), float3(.988, .196, .086), enamel);
                // Riveted panel seams and worn edges follow the rigid body.
                float3 delta = p - f.plane.xyz;
                float3 local = float3(dot(delta, f.longitudinal.xyz), dot(delta, f.vertical.xyz),
                                      dot(delta, f.lateral.xyz));
                float2 sheet = abs(local.z) > 1.05f && local.y > .41f ? local.zx : local.xy;
                float seam = abs(fract(sheet.x / .67f + .224f) - .5f);
                float rivet = length(float2(seam - .035f, (fract(sheet.y * 13.f) - .5f) * .115f));
                float joint = 1.f - smoothstep(.003f, .014f, seam);
                float stud = 1.f - smoothstep(.006f, .017f, rivet);
                float salt = fractal(local * float3(3.1f, 11.4f, 4.13f));
                col *= .92f + .14f * salt - .38f * joint - .33f * stud;
                col = mix(col, float3(.67, .64, .59),
                          .25f * stud + .36f * joint * smoothstep(.65f, .82f, salt));
                float3 tangent = abs(local.z) > 1.05f && local.y > .41f ? f.lateral.xyz : f.longitudinal.xyz;
                n = normalize(n + tangent * (joint * .095f + stud * .14f + .016f * (salt - .5f)));
                rough = clamp(rough + .19f * (salt - .5f) - .095f * stud, .14f, .59f);
                // Water on enamel darkens the pigment. Vary the film with
                // the local spray and break up its specular reflection.
                float3 wet = (p + .104f * n - waterMin) / waterBox;
                float2 splash = float2(phases.sample(border3, wet).xy);
                float film = 1 - exp(-6.f * splash.x - 15.f * splash.y);
                float rivulet = fractal(local * float3(17.1f, 4.31f, 19.56f) + 2.9f * salt);
                rough = mix(rough, .073f + .081f * rivulet, film);
                n = normalize(n + tangent * film * (rivulet - .5f) * .36f);
                col *= 1.f - .21f * film;
            }
            col *= .81f + .22f * wear + .14f * grain;
            n = mappedNormal(vs + hit.start, n, float3(wear - .5f, grain - .5f, 16.f));
        }
        if (kind == 19)
            kind = 2;
        if (kind == 3 || kind == 6 || kind == 1) {
            float3 absN = abs(n);
            float3 tangent = absN.x > absN.z ? float3(0, 0, 1) : float3(1, 0, 0);
            float3 bitangent = normalize(cross(n, tangent));
            tangent = cross(bitangent, n);
            float2 st = absN.y > .63f ? model.xz : absN.x > absN.z ? model.zy : model.xy;
            st *= kind == 6 ? 4.3f : kind == 3 ? .47f : .55f;
            float lod = clamp(log2(max(.5f, dist * .46f)), 0.f, 5.f);
            constexpr sampler surf(coord::normalized, address::repeat, filter::linear, mip_filter::linear);
            float3 albedo;
            float3 bump;
            if (kind == 3) {
                albedo = maps[0].sample(surf, st, level(lod)).rgb;
                bump = maps[1].sample(surf, st, level(lod)).rgb * 2 - 1;
                rough = maps[2].sample(surf, st, level(lod)).r;
                col = mix(col, albedo, .88f);
            } else {
                albedo = maps[3].sample(surf, st, level(lod)).rgb;
                bump = maps[4].sample(surf, st, level(lod)).rgb * 2 - 1;
                rough = maps[5].sample(surf, st, level(lod)).r;
                float wear = saturate(.26f + 1.8f * (rough - .55f));
                col = mix(col, albedo, wear * (kind == 6 ? .54f : .28f));
            }
            n = normalize(n + (tangent * bump.x + bitangent * bump.y) * (kind == 3 ? .97f : .62f));
        }
        float finishNoise = noise3(model * (kind == 6 ? 620.f : 66.f));
        float worn = fractal(model * float3(5, 22, 6));
        if (kind == 1 || kind == 6) {
            float3 grain = float3(finishNoise - .5f, noise3(model * 91) - .5f, noise3(model * 42) - .5f);
            n = normalize(n + .078f * grain);
            col *= .81f + finishNoise * .13f + worn * .18f;
        }
        float3 r = reflect(d, n);
        if (kind == 3)
            col *= .78f + .4f * noise3(model * float3(3, 46, 12));
        if (kind == 5)
            col *= .75f + .45f * noise3(p * 34.f);
        if (kind == 4)
            c = col * 4.8f;
        else {
            float ndl = saturate(dot(n, sunRay));
            if (ndl > 0 && shadow(scene, p + n * .012f, sunRay, 120.f))
                ndl = 0;
            float3 tangent = normalize(cross(n, abs(n.x) < .85f ? float3(1, 0, 0) : float3(0, 1, 0)));
            float3 bitangent = cross(n, tangent);
            // Cosine-weighted irradiance with short occlusion and one diffuse bounce.
            float3 indirect = 0;
            float ao = 0;
            for (int k = 0; k < 5; ++k) {
                float az = k * 2.399963f + angle;
                float r2 = (k + .5f) * .2f;
                float3 hemi = n * sqrt(1 - r2) + sqrt(r2) * (tangent * cos(az) + bitangent * sin(az));
                Hit bounce = closest(scene, vs, p + n * .012f, hemi, kind == 6 ? .32f : 2.4f);
                if (bounce.mat.w < 0) {
                    indirect += min(float3(.84, .75, .74), worldLight(hemi, env, 7.3f));
                    ao += .2f;
                } else {
                    indirect += bounce.mat.rgb * (.058f + .25f * saturate(dot(sunDir, bounce.n)));
                }
            }
            float3 light = indirect * .368f + float3(.029, .044, .055) * (.34f + .66f * ao);
            if (aircraft) {
                float bounce = .14f + .86f * saturate(dot(n, normalize(float3(-.22f, .76f, .81f))));
                light += float3(.249f, .219f, .183f) * bounce * (.28f + .72f * ao);
            }
            float3 delta = f.fire.xyz + float3(0, 1.32, 0) - p;
            float3 fireLight =
                float3(11, 2.55, .27) * saturate(dot(normalize(delta), n)) / (1 + dot(delta, delta));
            if (f.signal.w >= 0) {
                delta = f.signal.xyz - p;
                fireLight = channelLight(f) * (1.8f + f.signal.w) * saturate(dot(n, normalize(delta))) /
                            (1 + dot(delta, delta));
                if (marine) {
                    float3 overhead = float3(1.59f, 3.48f, 1.2f * sign(model.z)) - model;
                    float warm = .28f / (.4f + dot(overhead, overhead));
                    light += float3(.111f, .139f, .162f) + float3(1, .62f, .28f) * warm;
                }
            }
            light += fireLight;
            float spot = localRate(p, f) * exp(-mist * 1.32f);
            if (kind != 6)
                light += float3(3.1, 2.73, 2.15) * spot * (.24f + .76f * saturate(-dot(n, d))) /
                         (1 + dist * dist * .004f);
            float3 direct = (f.signal.w >= 0 ? float3(.58f, .72f, .89f) : sunlight * 2.08f) * ndl;
            float3 f0 = mix(float3(.039f), col, metal);
            rough = scanned || aircraft || marine ? rough
                    : kind == 2                   ? .102f
                    : kind == 1                   ? .126f + .243f * rough
                    : kind == 6                   ? .247f + .32f * rough
                                                  : max(.42f, rough);
            if (kind == 6)
                f0 = mix(float3(.068f), col, .43f);
            c = col * (light + direct) * (1.f - .61f * metal);
            if (kind == 2) {
                // View through the windscreen into the cabin.
                Hit inside = closest(scene, vs, p + .02f * d, d, 2.6f);
                float3 interior = inside.mat.w == 19.f ? worldLight(d, env, 1.8f) : inside.mat.rgb * .102f;
                if (inside.mat.w >= 15.f && inside.mat.w <= 18.f)
                    interior =
                        maps[int(inside.mat.w) + 1].sample(assets, inside.model.xy, level(1.f)).rgb * .43f;
                c = .52f * col + interior * float3(.178, .236, .245);
            }
            if (kind == 1 || kind == 2 || kind == 6 || aircraft || scanned || marine) {
                float3 F = fresnel(kind == 24 ? float3(.29f) : kind == 2 ? float3(.117f) : f0, -dot(n, d));
                float3 spec = reflected(scene, vs, p + .016f * n, r, env, maps, rough * 9.5f);
                if (kind == 2) {
                    // A slightly curved, wet pane scatters the horizon at its edges.
                    float wet = fractal(float3(model.xy * 224.f, model.z * .74f));
                    spec *= .76f + .41f * wet;
                }
                if (kind == 24) {
                    float glare = smoothstep(.38f, .68f, fractal(model * float3(4, 2, 4)));
                    c += float3(.153f, .061f, .008f) * glare;
                    spec *= .42f + .6f * glare;
                }
                if (aircraft || kind == 2 || marine) {
                    float rim = fifth(saturate(1 + dot(n, d)));
                    float edge = saturate(dot(n, sunDir) + .24f);
                    c += sunlight * rim * edge * (.52f + .48f * ao);
                }
                c = mix(c, spec * (.29f + .71f * ao), F * (1 - .55f * rough));
                c += direct * highlight(n, -d, sunRay, rough, f0);
                c += fireLight * highlight(n, -d, normalize(delta), max(.34f, rough), f0);
            }
        }
    }
    if (f.signal.w >= 0) {
        if (dist > 159)
            c *= float3(.36f, .46f, .51f);
        else if (hit.mat.w != 4 || sea || breaker)
            c *= float3(.86f, .93f, 1.04f);
        float fog = 1 - exp(-.012f * max(0.f, dist - 7.f));
        c = mix(c, float3(.062f, .102f, .144f), fog * .52f);
    } else if (dist < 159) {
        float haze = 1 - exp(-max(0.f, dist - 5) * .0038f);
        c = mix(c,
                mix(float3(.212, .302, .392), float3(.79, .513, .316), powr(saturate(dot(d, sunDir)), 12.f)),
                haze);
    }
    if (mist > .0001f) {
        float sun = powr(saturate(dot(d, sunDir)), 8.f);
        float3 cloud = float3(.172f, .209f, .235f) + sunlight * (.116f + .63f * sun) * sunMist / mist;
        if (f.signal.w >= 0)
            cloud *= float3(.49f, .64f, .81f);
        cloud +=
            f.eye.w * float3(.38f, .33f, .28f) * smoothstep(f.forward.w, f.fire.w, dot(d, f.forward.xyz));
        c = mix(c, cloud, 1.f - exp(-mist));
    }
    if (f.signal.w < 0)
        c += sunlight * .087f * exp(-9.f * length(d - sunDir));
    float transmission = 1;
    float3 emitted = fireRay(o, d, dist, gas, f, transmission);
    c = emitted + transmission * c;
    if (f.eye.w > 0) {
        float2 pixel = screen * float2(f.up.w, 1);
        float2 source = float2(.805f, -.64f);
        float s = saturate(dot(pixel, source) / dot(source, source));
        float radius = mix(tan(acos(f.forward.w)) / f.right.w, .076f, s);
        float glow = exp(-sq(length(pixel - s * source) / radius) * 1.98f);
        if (dist > 1) {
            float path = 1.f - exp(-.146f * min(20.f, dist));
            c += float3(1, .81, .49) * (.026f + s * .227f) * glow * path;
        }
    }
    c = clamp(c, 0.f, 32.f);
    if (sampleId)
        c = mix(float3(hdr.read(gid).rgb), c, 1.f / (1 + sampleId));
    hdr.write(half4(float4(c, dist)), gid);
}

struct Screen {
    float4 pos [[position]];
    float2 uv;
};
vertex Screen fullscreen(uint id [[vertex_id]]) {
    float2 p = float2((id << 1) & 2, id & 2);
    return {float4(p * float2(2, -2) + float2(-1, 1), 0, 1), p};
}
fragment half4 finish(Screen s [[stage_in]], texture2d<half> hdr [[texture(0)]]) {
    float3 c = float3(hdr.sample(smooth3, s.uv).rgb);
    float2 texel = 1.f / float2(hdr.get_width(), hdr.get_height());
    float3 left = float3(hdr.sample(smooth3, s.uv - float2(texel.x, 0)).rgb);
    float3 right = float3(hdr.sample(smooth3, s.uv + float2(texel.x, 0)).rgb);
    float3 down = float3(hdr.sample(smooth3, s.uv - float2(0, texel.y)).rgb);
    float3 up = float3(hdr.sample(smooth3, s.uv + float2(0, texel.y)).rgb);
    float edgeContrast = length(left - right) + length(up - down);
    c = mix(c, (left + right + up + down) * .25f, .32f * smoothstep(.08f, .64f, edgeContrast));
    float3 bloom = 0;
    for (int j = 0; j < 10; j++) {
        float a = 2.4f * j;
        float2 uv = s.uv + float2(cos(a), sin(a) * 1.63f) * (.002f + .00148f * j);
        bloom += clamp(float3(hdr.sample(smooth3, uv).rgb) - 1.22f, 0.f, 2.5f);
    }
    float2 edge = s.uv - .5f;
    c = (c + .008f * bloom) * (1.03f - .73f * dot(edge, edge));
    c *= float3(.923f, .902f, .9f);
    float luminance = dot(c, float3(.2126, .7152, .0722));
    c = mix(c, float3(luminance), .113f + .12f * smoothstep(1.f, 5.f, luminance));
    c = saturate(c * (2.51f * c + .03f) / (c * (2.43f * c + .59f) + .14f));
    return half4(half3(c), 1);
}
struct Drop {
    float4 pos [[position]];
    float size [[point_size]];
    float range, brightness, alpha;
    float2 stretch;
    float radius;
    float2 glint;
};
vertex Drop waterPoint(uint id [[vertex_id]], device const Particle *ps [[buffer(0)]],
                       constant Frame &f [[buffer(1)]], texture3d<half> phases [[texture(0)]]) {
    Particle a = ps[id * f.count.z];
    float3 d = a.p.xyz - f.eye.xyz;
    float z = dot(d, f.forward.xyz);
    float4 p = float4(dot(d, f.right.xyz) / (f.right.w * f.up.w), dot(d, f.up.xyz) / f.right.w, z * .5f, z);
    float3 q = (a.p.xyz - waterMin) / waterBox;
    float2 mass = float2(phases.sample(border3, q, level(0)).xy);
    float dispersed = a.p.w >= 1.f ? 1.f : 1.f - smoothstep(.034f, .19f, mass.x);
    if (a.p.y < .058f || z < .21f || dispersed < .004f)
        return {float4(-2, -2, 0, 1), 1.f, 0, 0, 0, float2(0), 1.f, float2(0)};
    float scale = float(f.count.w) / max(1.f, z);
    uint state = id + 147;
    float r = float(scramble(id * f.count.z + 147) >> 8) / 16777216.f;
    float size = scale * (.0041f + .0121f * r * r + .022f * powr(r, 16.f));
    float2 velocity = float2(dot(a.v.xyz, f.right.xyz), -dot(a.v.xyz, f.up.xyz));
    float light = localRate(a.p.xyz, f);
    float2 stretch = velocity * (.071f + .113f * light);
    float diameter = clamp(size * (1.f + .56f * length(stretch)), 1.f, 11.f);
    float sun = powr(saturate(dot(normalize(d), sunDir)), 8.f);
    float shadow = float(phases.sample(border3, q + sunDir * .67f / waterBox, level(0)).x);
    float sparkle = (.29f + .88f * sun) * exp(-2.76f * shadow) * (.19f + 4.12f * powr(random01(state), 6.f));
    float gain = .217f + sparkle + light * .69f;
    if (f.signal.w >= 0)
        gain *= .59f;
    float alpha = dispersed * (a.p.w >= 2.f ? .87f : .71f) * min(1.f, size) / (1.f + 2.18f * mass.y);
    float2 glint = float2(dot(sunDir, f.right.xyz), -dot(sunDir, f.up.xyz));
    return {p,     diameter, length(d), gain,
            alpha, stretch,  diameter,  normalize(glint + float2(.01f, -.12f)) * .59f};
}
fragment half4 spray(Drop s [[stage_in]], float2 pc [[point_coord]], texture2d<half> hdr [[texture(0)]],
                     constant Frame &f [[buffer(0)]]) {
    float2 uv = s.pos.xy / float2(float(f.count.w) * f.up.w, f.count.w);
    float depth = float(hdr.sample(smooth3, uv).a);
    float2 p = pc * 2 - 1;
    float2 axis = normalize(s.stretch + float2(.0001f, 0));
    float2 minor = float2(-axis.y, axis.x);
    p += minor * dot(p, minor) * min(1.73f, length(s.stretch));
    float r = dot(p, p);
    if (r > 1 || depth < s.range - .023f)
        discard_fragment();
    float facing = sqrt(saturate(1 - r));
    float2 offset = p * (s.radius * 1.7f / float(f.count.w));
    float3 refracted = float3(hdr.sample(smooth3, uv - offset).rgb);
    float3 bent = refracted / (.53f + refracted);
    float shine = exp(-14.f * dot(p - s.glint, p - s.glint));
    float3 color =
        float3(.61f, .68f, .76f) * (.39f + .51f * sq(1 - facing)) + sunlight * (.17f + 4.24f * shine);
    float3 c = .46f * bent + color * s.brightness;
    return half4(half3(c), half(s.alpha * smoothstep(0.f, .29f, facing)));
}
