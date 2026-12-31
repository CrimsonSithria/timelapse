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
                 texture2d<float> env, float lod = 0) {
    Hit h = closest(scene, v, origin, dir, 110.f);
    if (h.mat.w < 0)
        return worldLight(dir, env, lod);
    if (h.mat.w == 4.f)
        return h.mat.rgb * 5.f;
    return h.mat.rgb *
           (float3(.17, .23, .28) * (.74f + .43f * h.n.y) + sunlight * 1.8f * saturate(dot(sunDir, h.n)));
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
              constant Frame &f) {
    n = dot(n, d) > 0 ? -n : n;
    float3 r = reflect(d, n);
    float fres = .0204f + .9796f * fifth(saturate(1 + dot(d, n)));
    float3 refl = reflected(scene, vs, p + n * .022f, r, env, breaker ? 2.6f : 1.8f);
    float tr = 1.f;
    float3 fire = fireRay(p, r, 55, flame, f, tr);
    refl = refl * tr + fire;
    float3 bent = refract(d, n, .75188f);
    Hit sub = closest(scene, vs, p - n * .024f, bent, 6.f);
    float3 base = float3(.002, .018, .025);
    bool lit = !shadow(scene, p + n * .023f, sunDir, 60.f);
    float thickness = 0;
    if (breaker) {
        // Integrate optical thickness towards the sun. A thin edge transmits
        // green-blue light while the core absorbs red almost immediately.
        for (int i = 0; i < 10; i++) {
            float3 q = (p + sunDir * (.115f + i * .267f) - waterMin) / waterBox;
            thickness += .267f * min(1.5f, float(field.sample(border3, q).w) * 1.65f);
        }
        float3 transmitted = exp(-float3(2.8, 1.18, .92) * thickness);
        float crest = smoothstep(.85f, 10.5f, p.y);
        float caustic = .48f + .93f * fractal(p * float3(1.76, .53, 1.32));
        base += float3(.003, .016, .022) * crest;
        if (lit)
            base += float3(.052, .185, .156) * transmitted * caustic * (.15f + crest);
        refl *= .3f + .7f * saturate(.44f + n.y);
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
        base = mix(base, sub.mat.rgb * .51f, exp(-sub.dist * .84f));
    float3 c = mix(base, refl, fres);
    float spec = powr(saturate(dot(r, sunDir)), 1450.f) * 7.1f + .25f * powr(saturate(dot(r, sunDir)), 158.f);
    if (lit)
        c += sunlight * spec;
    float3 bubbles = float3(.36, .472, .515) * (.67f + .31f * n.y);
    if (lit)
        bubbles += sunlight * (.18f + .44f * saturate(dot(n, sunDir))) * exp(-thickness * 1.6f);
    c = mix(c, bubbles, foam);
    return c + localRate(p, f) * (float3(.114, .15, .16) + foam * .42f);
}
float seaDistance(float3 p, texture2d<float> clockMap) {
    float a = clockMap.sample(smooth3, p.xz / 96 + .5f).r;
    return p.y - swell(p.xz, a).x;
}
// Five by seven stencil on the white fuselage stripe.
bool registration(float2 q) {
    if (any(q < 0.f) || q.x >= 35.f || q.y >= 7.f)
        return false;
    const uint rows[] = {30, 17, 17, 30, 20, 18, 17, 31, 16, 16, 30, 16, 16, 31, 15, 16, 16, 14, 1, 1, 30,
                         0,  0,  0,  31, 0,  0,  0,  14, 17, 19, 21, 25, 17, 14, 31, 1,  2,  4,  8, 8, 8};
    uint x = uint(q.x), y = uint(q.y);
    return x % 6 < 5 && (rows[(x / 6) * 7 + y] & (16u >> (x % 6))) != 0;
}
kernel void traceScene(primitive_acceleration_structure scene [[buffer(0)]],
                       device const Vertex *vs [[buffer(1)]], constant Frame &f [[buffer(2)]],
                       texture2d<float> env [[texture(0)]], texture3d<half> field [[texture(1)]],
                       texture3d<half> gas [[texture(2)]], texture2d<float> clockMap [[texture(3)]],
                       texture2d<half, access::read_write> hdr [[texture(4)]],
                       array<texture2d<float>, 6> maps [[texture(5)]],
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
        if (at.y < .47f) {
            // Density deposited at sea level becomes bubbles and mist, so a
            // band of splashes cannot form a solid vertical wall.
            float blend = smoothstep(.1f, .47f, at.y);
            mist += min(1.f, rho) * .016f * (1 - blend);
            rho *= blend * blend;
        }
        float sprayZone =
            smoothstep(-14.8f, -12.9f, at.z) * smoothstep(-5.8f, -3.2f, at.x) * smoothstep(.015f, .17f, at.y);
        if (sprayZone > .01f && rho < sprayZone * 17.f) {
            mist += .019f * rho;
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
        break;
    }
    float3 p = o + d * dist;
    if (breaker || sea) {
        float age = clockMap.sample(smooth3, p.xz / 96 + .5f).r;
        float3 n;
        if (breaker) {
            float3 q = float3(p.x * 2.8f - .63f * p.y, p.y * .97f, p.z * 2.6f);
            float eddy = fractal(q * .62f);
            float3 cascade = q + 2.13f * eddy;
            float a = fractal(cascade), b = fractal(cascade * 3.5f + 3.4f);
            float3 streak = float3(a, b, noise3(cascade * 6.5f)) - .5f;
            n = normalize(waveN + .89f * streak);
            float crust = smoothstep(6.1f, 10.5f, p.y);
            float speed = length(float3(field.sample(border3, (p - waterMin) / waterBox).xyz));
            float peak = smoothstep(.71f, 1.11f, a * .62f + b * .34f + crust * .52f + .041f * (speed - 4));
            float lace = smoothstep(.62f, .86f, a * .49f + eddy * .41f + b * .32f + streak.z * .18f);
            froth =
                saturate(peak + .41f * lace + (.37f + .35f * lace) * (1 - smoothstep(.1f, 1.14f, p.y)) * b);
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
            float wash = 1 - exp(-1.86f * density - .63f * mist);
            float foamNoise = .39f * a + .48f * b + .24f * c;
            froth = smoothstep(.692f - .159f * wash, .814f - .115f * wash, foamNoise) * (.09f + .58f * wash);
            froth += .034f * wash;
        }
        c = liquid(p, d, n, froth, breaker, scene, vs, env, field, gas, f);
    } else if (hit.mat.w < 0)
        c = sky(d, env);
    else {
        float3 n = hit.n, col = hit.mat.rgb;
        int kind = int(hit.mat.w);
        float3 model = hit.model;
        if (kind == 7) {
            float stripe = model.y - .105f * max(0.f, -model.x - .58f);
            float width = .153f - .022f * max(0.f, -model.x - .58f);
            if (abs(stripe) < width + .048f || stripe < -.45f)
                col = float3(.01, .023, .037);
            if (abs(stripe) < width)
                col = float3(.866, .82, .69);
            float2 q = float2(model.x + .125f + stripe * .17f, .094f - stripe) / .027f;
            if (model.z < 0)
                q.x = 35.f - q.x;
            if (registration(q))
                col = float3(.014, .029, .042);
            kind = 1;
        }
        if (kind == 8) {
            float chine = model.y + 1.76f - .103f * sq(max(0.f, model.x - 1.27f));
            if (chine < 0)
                col = float3(.012, .026, .039);
            else if (chine < .037f)
                col = float3(.71, .067, .006);
            kind = 1;
        }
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
            float3 delta = f.fire.xyz + float3(0, 1.32, 0) - p;
            float3 fireLight =
                float3(11, 2.55, .27) * saturate(dot(normalize(delta), n)) / (1 + dot(delta, delta));
            light += fireLight;
            float spot = localRate(p, f);
            if (kind != 6)
                light += float3(3.1, 2.73, 2.15) * spot * (.24f + .76f * saturate(-dot(n, d))) /
                         (1 + dist * dist * .004f);
            float3 direct = sunlight * ndl * 2.08f;
            float3 f0 = float3(.039f);
            rough = kind == 2   ? .102f
                    : kind == 1 ? .126f + .243f * rough
                    : kind == 6 ? .247f + .32f * rough
                                : max(.42f, rough);
            if (kind == 6)
                f0 = mix(float3(.068f), col, .43f);
            c = col * (light + direct);
            if (kind == 2) {
                // View through the windscreen into the cabin.
                Hit inside = closest(scene, vs, p + .02f * d, d, 2.6f);
                float3 interior = inside.mat.w == 2.f ? worldLight(d, env, 1.8f) : inside.mat.rgb * .102f;
                if (inside.mat.w == 7.f)
                    interior = float3(.064, .074, .068);
                c = .52f * col + interior * float3(.106, .162, .21);
            }
            if (kind == 1 || kind == 2 || kind == 6) {
                float3 F = fresnel(kind == 2 ? float3(.236f) : f0, -dot(n, d));
                float3 spec = reflected(scene, vs, p + .016f * n, r, env, rough * 9.5f);
                c = mix(c, spec * (.29f + .71f * ao), F * (1 - .55f * rough));
                c += direct * highlight(n, -d, sunRay, rough, f0);
                c += fireLight * highlight(n, -d, normalize(delta), max(.34f, rough), f0);
            }
        }
    }
    if (dist < 159) {
        float haze = 1 - exp(-max(0.f, dist - 5) * .0038f);
        c = mix(c,
                mix(float3(.212, .302, .392), float3(.79, .513, .316), powr(saturate(dot(d, sunDir)), 12.f)),
                haze);
    }
    c = mix(c, float3(.46, .52, .54), 1.f - exp(-mist * .75f));
    c += sunlight * .075f * exp(-11.f * length(d - sunDir));
    float transmission = 1;
    float3 emitted = fireRay(o, d, dist, gas, f, transmission);
    c = emitted + transmission * c;
    if (f.eye.w > 0) {
        float2 pixel = screen * float2(f.up.w, 1);
        float2 source = float2(.805f, -.64f);
        float s = saturate(dot(pixel, source) / dot(source, source));
        float radius = mix(tan(acos(f.forward.w)) / f.right.w, .076f, s);
        float glow = exp(-sq(length(pixel - s * source) / radius) * 1.98f);
        if (dist > 1)
            c += float3(1, .81, .49) * (.074f + s * .45f) * glow;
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
};
vertex Drop waterPoint(uint id [[vertex_id]], device const Particle *ps [[buffer(0)]],
                       constant Frame &f [[buffer(1)]]) {
    Particle a = ps[id * f.count.z];
    float3 d = a.p.xyz - f.eye.xyz;
    float z = dot(d, f.forward.xyz);
    float scale = float(f.count.w) / max(1.f, z);
    float r = float(scramble(id) >> 8) / 16777216.f;
    float size = scale * (.005f + .027f * r * r);
    float alpha = a.p.w > .82f || a.p.w < .055f ? .59f : .08f;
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
    float3 c = mix(float3(.58, .71, .76), float3(1, .88, .67), uv.x) * (.43f + .6f * r + 5.7f * shine) *
               s.brightness;
    return half4(half3(c), half(s.alpha * (.63f + .37f * r)));
}
