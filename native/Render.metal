inline float sq(float x) {
    return x * x;
}
struct Vertex {
    float4 pos, normal, material, local;
};
constant float3 sunDir(.364f, .161f, -.9174f);
constant float3 sunlight(1.f, .655f, .322f);
constant sampler skySampler(coord::normalized, address::repeat, filter::linear);
float3 sky(float3 d, texture2d<float> env) {
    float h = saturate(d.y);
    float2 uv = float2(.555f + atan2(d.x, -d.z) * .159155f, .511f + asin(h) * .355f);
    uv.y = 1.f - uv.y;
    float3 s = env.sample(skySampler, uv).rgb;
    float lum = dot(s, float3(.31, .58, .11));
    float3 storm = mix(float3(.009, .034, .056), float3(.57, .78, .91), powr(max(lum, .001f), 1.53f));
    float3 c = mix(storm, s * float3(1.45, .96, .68), smoothstep(.026f, .64f, s.r - s.b));
    c *= mix(float3(1), float3(.39, .61, .68), smoothstep(.12f, .6f, h));
    float r = length(d - sunDir);
    c += sunlight *
         (.038f / (.032f + 5 * r * r) + .86f * exp(-18 * r) + 6 * (1 - smoothstep(.021f, .023f, r)));
    float az = atan2(d.x, -d.z);
    for (int i = 2; i >= 0; i--) {
        float a = az + i * .65f;
        float hill = .021f + .068f * i + .043f * abs(sin(9 * a)) + .019f * abs(sin(21 * a)) +
                     .011f * sin(58 * a) + .003f * sin(370 * a);
        hill +=
            .032f * fractal(float3(d.xz * 23.4f, float(i))) + .007f * noise3(float3(d.xz * 459.f, float(i)));
        hill *= 1.f - .82f * exp(-sq(abs(az - .51f) * 3.7f));
        c = mix(c, (float3(.032, .066, .079) + i * float3(.066, .076, .086)) * (.68f + .57f * noise3(d * 51)),
                1 - smoothstep(hill - .002f, hill + .002f, h));
    }
    return c;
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
};
Hit closest(primitive_acceleration_structure scene, device const Vertex *vs, float3 o, float3 d,
            float limit) {
    intersector<triangle_data> query;
    query.assume_geometry_type(geometry_type::triangle);
    auto h = query.intersect(ray(o, d, .013f, limit), scene);
    if (h.type != intersection_type::triangle)
        return {limit, float3(0), float4(0, 0, 0, -1), float3(0)};
    uint i = h.primitive_id * 3;
    float2 uv = h.triangle_barycentric_coord;
    float3 n = normalize(vs[i].normal.xyz * (1 - uv.x - uv.y) + vs[i + 1].normal.xyz * uv.x +
                         vs[i + 2].normal.xyz * uv.y);
    return {h.distance, dot(n, d) > 0 ? -n : n, vs[i].material,
            vs[i].local.xyz * (1 - uv.x - uv.y) + vs[i + 1].local.xyz * uv.x + vs[i + 2].local.xyz * uv.y};
}
bool shadow(primitive_acceleration_structure scene, float3 origin, float3 dir, float distance) {
    intersector<triangle_data> query;
    query.assume_geometry_type(geometry_type::triangle);
    query.accept_any_intersection(true);
    auto h = query.intersect(ray(origin, dir, .018f, distance), scene);
    return h.type == intersection_type::triangle;
}
float3 reflected(primitive_acceleration_structure scene, device const Vertex *v, float3 origin, float3 dir,
                 texture2d<float> env) {
    Hit h = closest(scene, v, origin, dir, 110.f);
    if (h.mat.w < 0)
        return dir.y < -.03f ? float3(.006, .076, .092) : sky(dir, env);
    float diffuse = saturate(dot(sunDir, h.n));
    return h.mat.rgb * (h.mat.w == 4.f ? 4.f : .26f + 2.05f * diffuse);
}
float3 fireRay(float3 o, float3 d, float limit, texture3d<half> gas, constant Frame &f,
               thread float &transmit) {
    float3 lo = flameMin(f);
    float2 range = interval(o, d, lo, lo + fireSize);
    float3 total = 0;
    float end = min(range.y, limit);
    for (float t = range.x + .03f; t < end && transmit > .016f; t += .064f) {
        float3 p = (o + t * d - lo) / fireSize;
        float4 g = float4(gas.sample(border3, p));
        float fade = saturate(16.f * min(min(p.x, 1 - p.x), min(p.z, 1 - p.z))) * saturate((1 - p.y) * 7);
        float3 drift = p * fireSize - float3(0, 2.8f * g.a, 0);
        float tendril = fractal(drift * float3(6.5, 3.3, 6.5));
        float temp = saturate(g.r * (.42f + .96f * tendril));
        float glow = smoothstep(.16f, 1.f, temp);
        float soot = max(0.f, g.z) * (.34f + 4.52f * tendril);
        float3 emission = float3(4.8f * glow, 1.94f * glow * powr(temp, 3.f), .51f * powr(temp, 9.f));
        float ext = fade * (soot + glow * 3.36f + .17f * g.g);
        float ember = powr(saturate(noise3(drift * float3(21, 9, 21))), 32.f);
        float3 light = emission * 1.42f + (float3(.032, .035, .038) + float3(.24, .054, .007) * glow) * soot;
        light += float3(38, 10, 1.2) * ember * saturate(soot + glow);
        total += transmit * light * (.064f * fade);
        transmit *= exp(-.064f * ext);
    }
    return total;
}
float3 liquid(float3 p, float3 d, float3 n, float foam, primitive_acceleration_structure scene,
              device const Vertex *vs, texture2d<float> env, texture3d<half> flame, constant Frame &f) {
    n = dot(n, d) > 0 ? -n : n;
    float3 r = reflect(d, n);
    float fres = .046f + .88f * powr(saturate(1 + dot(d, n)), 4.2f);
    float3 refl = reflected(scene, vs, p + n * .023f, r, env);
    float tr = 1;
    float3 fire = fireRay(p, r, 55, flame, f, tr);
    refl = refl * tr + fire;
    float3 bent = refract(d, n, .75188f);
    Hit sub = closest(scene, vs, p - n * .035f, bent, 6.f);
    float3 base =
        mix(float3(.002, .014, .023), float3(.011, .103, .113), saturate(.43f + n.y * .16f + p.y * .065f));
    if (sub.mat.w >= 0)
        base = mix(base, sub.mat.rgb * .61f, exp(-sub.dist * .84f));
    float spec = 4 * powr(saturate(dot(r, sunDir)), 255.f);
    float3 c = mix(base, refl, fres) + sunlight * spec;
    c = mix(c, float3(.71, .85, .87) * (.8f + .21f * n.y), foam);
    if (shadow(scene, p + .046f * n, sunDir, 45.f))
        c *= float3(.51, .61, .72);
    float scatter = saturate(p.y * .105f) * (.41f + .59f * saturate(n.y));
    c += float3(.009, .135, .139) * scatter;
    return c + localRate(p, f) * float3(.14, .21, .21);
}
kernel void traceScene(primitive_acceleration_structure scene [[buffer(0)]],
                       device const Vertex *vs [[buffer(1)]], constant Frame &f [[buffer(2)]],
                       texture2d<float> env [[texture(0)]], texture3d<half> field [[texture(1)]],
                       texture3d<half> gas [[texture(2)]], texture2d<float> clockMap [[texture(3)]],
                       texture2d<half, access::write> hdr [[texture(4)]],
                       array<texture2d<float>, 6> maps [[texture(5)]],
                       uint2 gid [[thread_position_in_grid]]) {
    float2 uv = (float2(gid) + .5f) / float2(hdr.get_width(), hdr.get_height());
    float2 screen = float2(uv.x * 2 - 1, 1 - uv.y * 2);
    float3 o = f.eye.xyz;
    float3 d = normalize(f.forward.xyz + f.right.xyz * screen.x * f.up.w * f.right.w +
                         f.up.xyz * screen.y * f.right.w);
    Hit hit = closest(scene, vs, o, d, 160.f);
    float dist = hit.dist;
    float3 c = 0;
    bool sea = false;
    if (d.y < -.001f) {
        float t = -o.y / d.y;
        if (t < dist) {
            float3 p = o + d * t;
            float a = clockMap.sample(smooth3, p.xz / 96 + .5f).r;
            float height =
                .114f * sin(p.z * 1.8f + p.x * .51f - a * 2) + .064f * sin(p.x * 2.4f - p.z * 2.2f - a);
            t = (height - o.y) / d.y;
            if (t < dist) {
                dist = t;
                sea = true;
            }
        }
    }
    // Ray march the same grid used by pressure transfer, including a sub-cell
    // refinement of the first liquid surface. Thin mist is drawn as droplets later.
    float2 span = interval(o, d, waterMin, waterMin + waterBox);
    bool breaker = false;
    float mist = 0;
    float3 waveN = 0;
    float froth = 0;
    for (float t = span.x; t < min(span.y, dist); t += .108f) {
        float3 q = (o + d * t - waterMin) / waterBox;
        float rho = float(field.sample(border3, q).w);
        // Sparse spray by the floats is translucent and rendered as points.
        float3 at = o + d * t;
        float sprayZone =
            smoothstep(-14.8f, -12.9f, at.z) * smoothstep(-5.8f, -3.2f, at.x) * smoothstep(.09f, .48f, at.y);
        if (sprayZone > .01f && rho < sprayZone * 17.f) {
            mist += .004f * rho;
            continue;
        }
        if (rho < .239f) {
            mist += .054f * rho;
            continue;
        }
        float prior = t - .108f;
        float hi = t;
        for (int k = 0; k < 3; k++) {
            float mid = (prior + hi) * .5f;
            if (field.sample(border3, (o + d * mid - waterMin) / waterBox).w > .239h)
                hi = mid;
            else
                prior = mid;
        }
        dist = hi;
        breaker = true;
        q = (o + d * hi - waterMin) / waterBox;
        for (int k = 0; k < 3; k++) {
            float3 h = 0;
            h[k] = 1.41f / waterDim[k];
            waveN[k] = float(field.sample(border3, q - h).w) - float(field.sample(border3, q + h).w);
        }
        waveN = normalize(waveN - d * .185f);
        float height = o.y + d.y * dist;
        froth =
            smoothstep(.74f, 1.25f,
                       .072f * height + fractal((o + dist * d) * 3.15f) * .54f + .18f * (1 - saturate(rho)));
        break;
    }
    float3 p = o + d * dist;
    if (breaker || sea) {
        float age = clockMap.sample(smooth3, p.xz / 96 + .5f).r;
        float3 pattern = float3(p.x * 2.1f, p.z * 3.2f - age, p.y * 1.57f - age * .73f);
        float3 b = float3(fractal(pattern), fractal(pattern + 42.2f), noise3(pattern * 6.6f)) - .5f;
        float3 n =
            breaker
                ? normalize(waveN + .58f * b)
                : normalize(float3(.32f * b.x + .086f * cos(p.x * 2.4f - p.z * 2.2f - age), 1,
                                   .62f * b.y + .14f * b.z - .15f * cos(1.8f * p.z + .51f * p.x - age * 2)));
        if (!breaker)
            froth = .7f * smoothstep(.19f, .46f, b.x + b.y * .39f + b.z * .13f);
        c = liquid(p, d, n, froth, scene, vs, env, gas, f);
    } else if (hit.mat.w < 0)
        c = sky(d, env);
    else {
        float3 n = hit.n, col = hit.mat.rgb;
        int kind = int(hit.mat.w);
        float3 model = hit.model;
        float rough = .52f;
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
                float wear = saturate(.16f + 1.6f * (rough - .55f));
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
            float seam = abs(fract((model.x + .1f) * 1.6f) - .5f);
            float rivet = length(float2(seam, abs(fract(model.y * 12) - .5f) * .16f));
            if (abs(model.z) < 1.f && abs(model.y) < .76f && kind == 1) {
                col *= .73f + .27f * smoothstep(.004f, .012f, seam);
                if (rivet < .022f)
                    col *= .4f;
            }
            float2 badge = abs(model.xy - float2(-4.29f, 1.34f));
            if (model.x < -3.64f && abs(model.z) < .12f && min(badge.x, badge.y) < .071f &&
                max(badge.x, badge.y) < .267f)
                col = float3(.9, .84, .69);
        }
        float3 r = reflect(d, n);
        if (kind == 3)
            col *= .78f + .4f * noise3(model * float3(3, 46, 12));
        if (kind == 5)
            col *= .75f + .45f * noise3(p * 34.f);
        if (kind == 4)
            c = col * 4.8f;
        else {
            float sun = max(0.f, dot(n, sunDir));
            if (sun > 0 && shadow(scene, p + n * .014f, sunDir, 120.f))
                sun = 0;
            float3 warm = normalize(float3(-.46, .68, .82));
            float ao = 0;
            float3 tangent = normalize(cross(n, abs(n.x) < .85f ? float3(1, 0, 0) : float3(0, 1, 0)));
            float3 bitangent = cross(n, tangent);
            for (int k = 0; k < 5; k++) {
                float angle = k * 2.39996f;
                float3 hemi = normalize(n * .93f + tangent * cos(angle) + bitangent * sin(angle));
                ao += shadow(scene, p + n * .016f, hemi, kind == 6 ? .25f : 1.67f) ? .2f : 0.f;
            }
            float3 light = float3(.217, .285, .39) * (.76f + .48f * n.y) + sunlight * sun * 3.68f;
            light += float3(.83, .72, .57) * saturate(dot(n, warm));
            light *= 1.f - .87f * ao;
            float3 delta = f.fire.xyz + float3(0, 1.32f, 0) - p;
            light += float3(10, 2.55, .27) * saturate(dot(normalize(delta), n)) / (1 + dot(delta, delta));
            float spot = localRate(p, f);
            if (kind != 6)
                light += float3(3.1, 2.73, 2.15) * spot * (.24f + .76f * saturate(-dot(n, d))) /
                         (1 + dist * dist * .004f);
            c = col * light;
            if (kind == 1 || kind == 2 || kind == 6) {
                float gloss = kind == 2
                                  ? .52f
                                  : .023f + .049f * (1.f - rough) + .38f * powr(saturate(1 + dot(n, d)), 3.f);
                c = mix(c, reflected(scene, vs, p + n * .018f, r, env), gloss);
                if (kind == 6) {
                    float rim = powr(saturate(1 + dot(n, d)), 3.f);
                    c += float3(.54, .34, .12) * rim * saturate(dot(n, sunDir) + .52f);
                }
                float exponent = kind == 2 ? 164.f : 18.f + 129.f * sq(1.f - rough) + 62.f * worn;
                c += sunlight * powr(saturate(dot(r, sunDir)), exponent) * sun * 5.3f;
                c += float3(.62, .82, .97) * powr(saturate(dot(r, warm)), exponent * .65f) *
                     (.92f - .73f * ao);
            }
        }
    }
    if (dist < 159) {
        float haze = 1 - exp(-max(0.f, dist - 5) * .0051f);
        c = mix(c, mix(float3(.255, .384, .476), float3(.82, .57, .35), powr(saturate(dot(d, sunDir)), 12.f)),
                haze);
    }
    c = mix(c, float3(.48, .655, .71), 1.f - exp(-mist));
    c += sunlight * .135f * exp(-9.f * length(d - sunDir));
    float transmission = 1;
    float3 emitted = fireRay(o, d, dist, gas, f, transmission);
    c = emitted + transmission * c;
    if (f.eye.w > 0) {
        float2 pixel = screen * float2(f.up.w, 1);
        float2 source = float2(.83f, -.583f);
        float s = saturate(dot(pixel, source) / dot(source, source));
        float radius = mix(tan(acos(f.forward.w)) / f.right.w, .076f, s);
        float glow = exp(-sq(length(pixel - s * source) / radius) * 1.98f);
        if (dist > 1)
            c += float3(1, .81, .49) * (.074f + s * .45f) * glow;
    }
    hdr.write(half4(float4(max(c, 0.f), dist)), gid);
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
        bloom += max(float3(hdr.sample(smooth3, uv).rgb) - 1.22f, 0.f);
    }
    float2 edge = s.uv - .5f;
    c = (c + .018f * bloom) * (1.03f - .73f * dot(edge, edge));
    c *= float3(.93f, .948f, .988f);
    c = saturate(c * (2.51f * c + .03f) / (c * (2.43f * c + .59f) + .14f));
    return half4(half3(c), 1);
}
struct Drop {
    float4 pos [[position]];
    float size [[point_size]];
    float range, brightness, alpha;
};
vertex Drop waterPoint(uint id [[vertex_id]], device const Particle *ps [[buffer(0)]],
                       constant Frame &f [[buffer(1)]]) {
    Particle a = ps[id * f.count.z];
    float3 d = a.p.xyz - f.eye.xyz;
    float z = dot(d, f.forward.xyz);
    float scale = float(f.count.w) / max(1.f, z);
    float r = float(scramble(id) >> 8) / 16777216.f;
    float size = scale * (.005f + .03f * r * r);
    float alpha = a.p.w > .82f || a.p.w < .055f ? .45f : .04f;
    float4 p = float4(dot(d, f.right.xyz) / (f.right.w * f.up.w), dot(d, f.up.xyz) / f.right.w, z * .5f, z);
    if (a.p.y < .06f || z < .21f)
        p = float4(-2, -2, 0, 1);
    return {p, clamp(size, 1.f, 9.f), length(d), .75f + localRate(a.p.xyz, f), alpha * min(1.f, size)};
}
fragment half4 spray(Drop s [[stage_in]], float2 pc [[point_coord]], texture2d<half> hdr [[texture(0)]],
                     constant Frame &f [[buffer(0)]]) {
    float2 uv = s.pos.xy / float2(float(f.count.w) * f.up.w, f.count.w);
    float depth = float(hdr.sample(smooth3, uv).a);
    float2 p = pc * 2 - 1;
    float r = dot(p, p);
    if (r > 1 || depth < s.range - .07f)
        discard_fragment();
    float shine = powr(saturate(1 - length(p - float2(.32, -.32))), 4.f);
    float3 c =
        mix(float3(.34, .69, .79), float3(1, .9, .7), uv.x) * (.47f + .61f * r + 3.7f * shine) * s.brightness;
    return half4(half3(c), half(s.alpha * (.63f + .37f * r)));
}
