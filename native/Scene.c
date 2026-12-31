#include "Engine.h"
#include <stdlib.h>
#include <stdio.h>
#include <string.h>

// Baked local geometry is immutable. Per-frame updates only transform
// moving models and leave the large photogrammetry buffers untouched.
static FILE *asset(const char *dir, const char *name) {
    char path[4096];
    int n = snprintf(path, sizeof(path), "%s/%s", dir, name);
    return n > 0 && (size_t)n < sizeof(path) ? fopen(path, "rb") : NULL;
}
static bool readModel(Mesh *mesh, const char *dir, const char *name) {
    FILE *file = asset(dir, name);
    if (!file)
        return false;
    fseek(file, 0, SEEK_END);
    long n = ftell(file);
    rewind(file);
    if (n <= 0 || n > 32 * 1024 * 1024 || n % (3 * sizeof(Vertex))) {
        fclose(file);
        return false;
    }
    mesh->data = malloc(n);
    mesh->capacity = mesh->size = n / sizeof(Vertex);
    bool ok = mesh->data && fread(mesh->data, 1, n, file) == (size_t)n;
    fclose(file);
    return ok;
}
static bool scan(Mesh *mesh, const char *dir, const char *name, unsigned material) {
    FILE *file = asset(dir, name);
    if (!file)
        return false;
    uint32_t header[2];
    bool ok = false;
    if (fread(header, 8, 1, file) != 1 || memcmp(header, "TLM1", 4) || header[1] == 0 || header[1] > 100000)
        goto done;
    mesh->data = malloc(header[1] * 3 * sizeof(Vertex));
    if (!mesh->data)
        goto done;
    mesh->size = mesh->capacity = header[1] * 3;
    for (unsigned i = 0; i < header[1]; i++) {
        struct {
            uint32_t slot;
            float v[3][8];
        } face;
        if (fread(&face, 100, 1, file) != 1 || face.slot != material)
            goto done;
        for (int j = 0; j < 3; j++) {
            float *v = face.v[j];
            V p = {v[0], v[1], v[2]}, n = {v[3], v[4], v[5]};
            if (!isfinite(simd_length(p) + simd_length(n) + v[6] + v[7]) || simd_length(n) < .01f)
                goto done;
            mesh->data[3 * i + j] = (Vertex){
                vec(p, 1), vec(normalized(n), 0), {.19f, .15f, .11f, material}, {v[6], v[7], v[0], 0}};
        }
    }
    ok = true;
done:
    fclose(file);
    return ok;
}
static bool place(Mesh *dst, Mesh src, V center, simd_float3x3 axes, V scale) {
    if (src.size > dst->capacity - dst->size)
        return false;
    Vertex *out = dst->data + dst->size;
    for (size_t i = 0; i < src.size; i++) {
        Vertex v = src.data[i];
        V p = center + simd_mul(axes, scale * v.pos.xyz);
        V n = normalized(simd_mul(axes, v.normal.xyz / scale));
        out[i] = (Vertex){vec(p, 1), vec(n, 0), v.material, v.local};
    }
    dst->size += src.size;
    return true;
}
static simd_float3x3 yaw(float a) {
    return simd_matrix3x3(turn(a, (V){0, 1, 0}));
}
static const V one = {1, 1, 1}, zero = {0, 0, 0};
void freeScene(Scene *s) {
    free(s->world.data);
    free(s->launch.data);
    free(s->raft.data);
    for (int i = 0; i < 2; i++) {
        free(s->buoy[i].data);
        free(s->lamp[i].data);
    }
    *s = (Scene){0};
}
// A braided floating heaving line pays out to the raft. The ring then
// travels back along the line with the recovery, in local beam time.
enum { Sections = 32, Sides = 8, TowVertices = Sections * Sides * 6 };
static bool heavingLine(Mesh *m, const World *w) {
    if (m->capacity - m->size < TowVertices)
        return false;
    Q q = orientation(w);
    V relative = simd_act(simd_inverse(q), w->raft - w->boat);
    V anchor =
        w->boat + simd_act(q, (V){clampf(relative.x, -3.9f, 2.7f), 1.24f, copysignf(1.81f, relative.z)});
    V toBoat = anchor - w->raft;
    toBoat.y = 0;
    V end = w->raft + normalized(toBoat) * 1.48f + (V){0, .57f, 0};
    V span = end - anchor, axis = normalized(span);
    V right = normalized(simd_cross(axis, (V){0, 1, 0})), up = simd_cross(right, axis);
    float extend = sat(w->progress * 5);
    float ring = 1 - sat((w->progress - .2f) * 1.25f);
    Vertex prev[Sides];
    for (int i = 0; i <= Sections; i++) {
        float u = extend * i / Sections;
        V center = anchor + span * u;
        center.y -= 4 * u * (1 - u) * (.41f + .17f * sinf(w->progress * 7));
        float floatation = sat(1 - fabsf(u - ring) * 15.f);
        float width = .031f + .164f * floatation;
        F color = floatation > .1f ? (F){.92f, .103f, .009f, 22} : (F){.94f, .57f, .041f, 1};
        Vertex current[Sides];
        for (int j = 0; j < Sides; j++) {
            float theta = 2 * kPi * j / Sides;
            V n = right * cosf(theta) + up * sinf(theta);
            V pos = center + n * width;
            current[j] = (Vertex){vec(pos, 1), vec(n, 0), color, vec(pos, 0)};
        }
        if (i > 0) {
            for (int j = 0; j < Sides; j++) {
                int k = (j + 1) % Sides;
                Vertex face[] = {prev[j], prev[k], current[j], current[j], prev[k], current[k]};
                memcpy(m->data + m->size, face, sizeof face);
                m->size += 6;
            }
        }
        memcpy(prev, current, sizeof prev);
    }
    return true;
}

bool loadScene(Scene *s, const char *dir) {
    Mesh cliff = {0}, rock = {0}, pier = {0};
    bool ok = false;
    *s = (Scene){0};
    if (!readModel(&s->launch, dir, "launch.mesh") || !readModel(&s->raft, dir, "raft.mesh") ||
        !readModel(&s->buoy[0], dir, "red.mesh") || !readModel(&s->buoy[1], dir, "green.mesh") ||
        !readModel(&s->lamp[0], dir, "lamp.mesh") || !readModel(&s->lamp[1], dir, "lit.mesh") ||
        !readModel(&pier, dir, "pier.mesh") || !scan(&cliff, dir, "coastal_cliff_02.tlm", 11) ||
        !scan(&rock, dir, "coast_rocks_05.tlm", 10))
        goto done;
    Mesh *m = &s->world;
    m->capacity = TowVertices + 2 * cliff.size + 3 * rock.size + pier.size + s->launch.size + s->raft.size +
                  (size_t)fmax(s->lamp[0].size, s->lamp[1].size) +
                  (size_t)fmax(s->buoy[0].size, s->buoy[1].size);
    m->data = malloc(m->capacity * sizeof(Vertex));
    if (!m->data)
        goto done;
    ok = place(m, cliff, (V){-46, -1.5f, -64}, yaw(.43f), (V){1.9f, 1.34f, 2.1f}) &&
         place(m, cliff, (V){56, -4.8f, -45}, yaw(-.92f), (V){2, 1.5f, 1.95f}) &&
         place(m, rock, (V){-9.16f, -.64f, -5.1f}, yaw(.61f), (V){1.38f, 1.29f, 1.38f}) &&
         place(m, rock, (V){10.72f, -.25f, -5.68f}, yaw(-1.62f), (V){1.14f, 1.38f, 1.14f}) &&
         place(m, rock, (V){-7.6f, -.47f, 8.4f}, yaw(1.81f), (V){1.67f, 2, 1.67f}) &&
         place(m, pier, zero, yaw(0), one);
    s->fixed = m->size;
done:
    free(cliff.data);
    free(rock.data);
    free(pier.data);
    if (!ok)
        freeScene(s);
    return ok;
}
bool buildScene(Scene *s, const World *w) {
    Mesh *m = &s->world;
    m->size = s->fixed;
    const Beam *b = &w->beam;
    simd_float3x3 camera = {.columns = {b->right, b->up, -b->forward}};
    bool lit = w->charge >= 1;
    if (!place(m, s->launch, w->boat, simd_matrix3x3(orientation(w)), one) ||
        !place(m, s->buoy[lit], zero, yaw(0), one) || !place(m, s->lamp[b->lit], b->eye, camera, one))
        return false;
    if (w->aboard || w->task == Signal)
        return true;
    if (!place(m, s->raft, w->raft, yaw(.31f * w->raftTime), one))
        return false;
    return w->task != Recover || w->progress <= 0 || heavingLine(m, w);
}
