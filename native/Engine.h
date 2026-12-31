#pragma once
#include <simd/simd.h>
#include <math.h>
#include <stdint.h>
#include <stdbool.h>
#include <stddef.h>
#include "Sizes.h"

typedef simd_float3 V;
typedef simd_float4 F;
typedef simd_quatf Q;
static const float kPi = 3.141592654f;
enum { HZ = 120, SHIFT_SECONDS = 900, SHIFT_TICKS = SHIFT_SECONDS * HZ, QUOTA = 24, MAX_GPU_TICKS = 5 };
static const float tick = 1.f / (float)HZ;
static const V beacon = {5.12f, 2.53f, -6.45f};
static inline float sat(float x) {
    return fminf(1.f, fmaxf(0.f, x));
}
static inline float sq(float x) {
    return x * x;
}
static inline float clampf(float x, float a, float b) {
    return fmaxf(a, fminf(x, b));
}
static inline V normalized(V v) {
    return v / fmaxf(.000001f, simd_length(v));
}
static inline F vec(V p, float w) {
    return (F){p.x, p.y, p.z, w};
}
static inline Q turn(float a, V axis) {
    return simd_quaternion(a, axis);
}
typedef struct {
    V eye, forward, right, up;
    float yaw, pitch, edge, core, zoom;
    bool lit, focused;
} Beam;
static inline float viewScale(const Beam *b) {
    return .51f - .252f * b->zoom;
}
typedef struct {
    float strafe, walk, yaw, pitch;
    bool light, focus;
} Input;
typedef enum { Ready, Running, Paused, Complete } Phase;
typedef enum { Signal, Search, Outbound, Recover, Inbound, Deliver, Crest } Objective;
typedef struct {
    Beam beam;
    Phase phase;
    Objective task;
    uint32_t ticks, rescues, saved, sector, score, streak, missed, waveID;
    uint32_t passengers, eventTick, deadline;
    float progress, charge, voyage, bank, roll, climb;
    float load, rate, sea, raftTime, transit, remaining;
    V boat, raft, origin, destination, station;
    bool aboard, late;
} World;
typedef struct {
    F pos, normal, material, local;
} Vertex;
typedef struct {
    F eye, forward, right, up, optics, vessel;
    F longitudinal, vertical, lateral;
    F motion, spin, signal;
    simd_uint4 count;
    F weather, raft;
} Frame;
_Static_assert(sizeof(Vertex) == 64 && sizeof(Frame) == 240, "Metal layout mismatch");
typedef struct {
    Vertex *data;
    size_t size, capacity;
} Mesh;
typedef struct {
    Mesh world, launch, buoy[2], lamp[2], raft;
    size_t fixed;
} Scene;
void resetGame(World *w);
void beginGame(World *w);
void pauseGame(World *w);
void stepGame(World *w, Input input);
void orient(Beam *b);
void aim(Beam *b, V p);
float rateAt(const Beam *b, V p);
Q orientation(const World *w);
V wheelhouse(const World *w);
V objective(const World *w);
const char *instruction(const World *w);
const char *sectorName(const World *w);
const char *targetName(const World *w);
Frame makeFrame(const World *w, unsigned width, unsigned height);
Frame interpolateFrame(Frame start, Frame end, float u, float dt);
bool loadScene(Scene *s, const char *dir);
void freeScene(Scene *s);
bool buildScene(Scene *s, const World *w);
