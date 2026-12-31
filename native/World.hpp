#pragma once
#include <simd/simd.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <vector>
#include <string>
#include <cstdint>

namespace tl {
using V = simd_float3;
using F = simd_float4;
using Q = simd_quatf;
constexpr float pi = 3.141592654f;
constexpr float tick = 1.f / 120.f;
constexpr int sandN = 72;
constexpr int stormRun = 3;
constexpr V beacon{5.12f, 2.53f, -6.45f};
constexpr V fireBase{5.45f, .65f, -5.f};
inline float sat(float f) {
    return std::clamp(f, 0.f, 1.f);
}
inline float sq(float f) {
    return f * f;
}
inline F vec(V p, float w) {
    return {p.x, p.y, p.z, w};
}
inline Q turn(float a, V axis) {
    return simd_quaternion(a, axis);
}
inline V normalized(V p) {
    return p / std::max(1e-6f, simd_length(p));
}
inline V cross(V a, V b) {
    return simd_cross(a, b);
}
inline float dot(V a, V b) {
    return simd_dot(a, b);
}

struct Beam {
    V eye{0, 2.5f, 2.85f}, forward{}, right{}, up{};
    float yaw = 0, pitch = .082f, edge = 0, core = 0;
    bool lit = false, focused = false;
    void orient();
    void aim(V p);
    float rate(V p) const;
};

struct Body {
    V p{}, v{}, omega{}, halfSize{};
    Q q = turn(0, V{1, 0, 0});
    float mass = 1, age = 0;
    V corner(int i) const;
    void impulse(V r, V j);
    void step(float dt);
};

struct Cargo {
    V p{};
    float phase = 0, period = 0;
};
struct Input {
    float strafe = 0, walk = 0;
    bool light = false, focus = false;
};
enum class Phase { Ready, Running, Paused, Impact, Cleared };
struct World {
    Beam beam;
    Phase phase = Phase::Ready;
    int mission = 0;
    float flight = 0, roll = 0, bank = 0, climb = 0, travel = 0;
    V plane{};
    std::array<Cargo, 2> cargo{};
    std::array<Body, 9> debris{};
    std::array<float, 72> reeds{};
    std::array<float, 10> gulls{};
    std::array<float, sandN * sandN> dents{};
    int lastFoot = -1;
    bool sandbox = false, boat = false;
    float charge = 0;
    int level() const { return boat ? stormRun : mission; }
    bool signaling() const { return boat && charge < 1; }
    V wheelhouse() const { return plane + simd_act(orientation(), V{0, 2.07f, 0}); }
    void reset(int index);
    void run();
    void pose();
    Q orientation() const {
        return simd_mul(turn(bank, V{0, 1, 0}), simd_mul(turn(climb, V{0, 0, 1}), turn(roll, V{1, 0, 0})));
    }
    void step(Input input);
    int goal() const;
    V target() const;
    float sand(float x, float z) const;
    float progress() const {
        return boat ? .23f * charge + .77f * sat((plane.x + .5f) / 24.f) : sat((plane.x - .25f) / 28.75f);
    }
    static V reedRoot(int i);
    static V gull(int i, float t);
};

struct Vertex {
    F pos, normal, material, local;
};
static_assert(sizeof(Vertex) == 64);
struct Frame {
    F eye, forward, right, up, fire, plane;
    F longitudinal, vertical, lateral;
    F motion, spin, signal;
    simd_uint4 count;
};
static_assert(sizeof(Frame) == 208);

struct Geometry {
    std::vector<Vertex> vertices, otter, propeller, crate, launch;
    size_t staticVertices = 0;
    void load(const std::string &resources);
    void build(const World &w);
};
} // namespace tl
