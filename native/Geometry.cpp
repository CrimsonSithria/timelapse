#include "World.hpp"
#include <random>

namespace tl {
namespace {
F paint(uint32_t hex, float type = 0) {
    auto linear = [](unsigned v) { return powf(float(v & 255) / 255, 2.2f); };
    return F{linear(hex >> 16), linear(hex >> 8), linear(hex), type};
}
const F orange = paint(0xff510e, 1), navy = paint(0x172a35, 1), glass = paint(0x132c36, 2),
        white = paint(0xfff1d4, 1), iron = paint(0x495665, 1), steel = paint(0xbbc9c7, 1),
        black = paint(0x171e22), gold = paint(0xffba28, 1), amber = paint(0xffb834, 4),
        red = paint(0xea3417, 1), wood = paint(0x876147, 3), flame = paint(0xff6614, 4);
const V X{1, 0, 0}, Y{0, 1, 0}, Z{0, 0, 1};
struct Builder {
    std::vector<Vertex> &buffer;
    V origin{0, 0, 0};
    Q q = turn(0, X);
    V point(V a) { return origin + simd_act(q, a); }
    void vertex(V p, V n, F m) { buffer.push_back({vec(point(p), 1), vec(simd_act(q, n), 0), m, vec(p, 0)}); }
    void tri(V a, V b, V c, F m) {
        V n = normalized(cross(b - a, c - a));
        vertex(a, n, m);
        vertex(b, n, m);
        vertex(c, n, m);
    }
    void quad(V a, V b, V c, V d, F m) {
        tri(a, b, c, m);
        tri(a, c, d, m);
    }
    void box(V p, V h, F m) {
        V x = h.x * X, y = h.y * Y, z = h.z * Z;
        for (float s : {-1.f, 1.f}) {
            V c = p + s * z;
            quad(c - x - y, c + x - y, c + x + y, c - x + y, m);
            c = p + s * y;
            quad(c - x - z, c + x - z, c + x + z, c - x + z, m);
            c = p + s * x;
            quad(c - z - y, c + z - y, c + z + y, c - z + y, m);
        }
    }
    void tube(V a, V b, float r, F m, float r2 = -1, int count = 10, bool caps = true) {
        if (r2 < 0)
            r2 = r;
        V axis = normalized(b - a), u = normalized(cross(axis, fabsf(axis.x) < .85f ? X : Z)),
          v = cross(axis, u);
        float slope = (r - r2) / std::max(.0001f, simd_length(b - a));
        V d = u;
        for (int i = 1; i <= count; i++) {
            float t = 2 * pi * i / count;
            V e = cosf(t) * u + sinf(t) * v, n = normalized(d + axis * slope),
              o = normalized(e + axis * slope);
            V l = a + r * d, h = a + r * e, k = b + r2 * e, j = b + r2 * d;
            vertex(l, n, m);
            vertex(h, o, m);
            vertex(k, o, m);
            vertex(l, n, m);
            vertex(k, o, m);
            vertex(j, n, m);
            if (caps) {
                tri(a, l, h, m);
                tri(b, j, k, m);
            }
            d = e;
        }
    }
    void wing(float z1, float z2, F m) {
        auto edge = [](float a, float z) {
            return V{.22f + 1.05f * cosf(a), 1.39f + .13f * sinf(a) * (1 + .47f * cosf(a)), z};
        };
        for (int i = 0; i < 20; i++) {
            float t = i * pi / 10, b = t + pi / 10;
            quad(edge(t, z1), edge(b, z1), edge(b, z2), edge(t, z2), m);
            tri(V{.22f, 1.39f, z2}, edge(b, z2), edge(t, z2), m);
        }
    }
    void aircraft(const World &w) {
        origin = w.plane;
        q = simd_mul(turn(w.bank, Y), simd_mul(turn(w.climb, Z), turn(w.roll, X)));
        V a{-4.7f, .4f, 0}, b{-.85f, 0, 0};
        tube(a, b, .147f, orange, .789f, 32);
        tube(b, V{1.5f, 0, 0}, .79f, orange, .79f, 32);
        tube(V{1.49f, 0, 0}, 2.31f * X, .789f, orange, .676f, 32);
        tube(2.2f * X, 2.34f * X, .718f, navy, .718f, 32);
        tube(2.32f * X, 2.91f * X, .702f, orange, .676f, 32);
        tube(2.91f * X, 2.97f * X, .676f, steel, .65f, 32);
        tube(2.97f * X, 3.f * X, .63f, black, .63f, 32);
        tube(3 * X, 3.24f * X, .178f, iron);
        tube(3.22f * X, 3.61f * X, .24f, steel, .04f, 24);
        for (int i = 0; i < 3; i++) {
            float a = w.flight * 39 + 2 * pi * i / 3 + .17f;
            V root = 3.16f * X, dir = cosf(a) * Y + sinf(a) * Z, wide = cross(X, dir) * .119f;
            quad(root - wide, root + wide, root + dir * 1.46f + wide, root + dir * 1.46f - wide, black);
            quad(root + dir * 1.46f - wide, root + dir * 1.46f + wide, root + dir * 1.62f + wide * .8f,
                 root + dir * 1.62f - wide * .8f, gold);
        }
        for (int i = 0; i < 16; i++) {
            float a = i * pi / 8;
            V spoke = cosf(a) * Y + sinf(a) * Z;
            tube(3.013f * X + .28f * spoke, 3.013f * X + .531f * spoke, .04f, iron, .066f, 8);
            tube(2.983f * X + .59f * spoke, 3.032f * X + .59f * spoke, .021f, steel, -1, 6);
        }
        box(V{.05f, .8f, 0}, V{.97f, .41f, .48f}, black);
        box(V{.04f, 1.24f, 0}, V{1.03f, .059f, .72f}, orange);
        for (float s : {1.f, -1.f}) {
            V side = Z * s;
            for (int i = 0; i < 3; i++) {
                float x = -1.01f + .75f * i;
                V f = V{x, .41f, .751f * s}, t = V{x + .04f, 1.32f, .62f * s};
                V g = f + .755f * X, h = t + .755f * X;
                quad(f, g, h, t, glass);
                tube(f, g, .04f, navy);
                tube(f, t, .033f, navy);
                if (i == 2) {
                    tube(g, h, .037f, orange);
                    quad(g, V{1.94f, .41f, 0}, V{1.29f, 1.3f, 0}, h, glass);
                    tube(V{1.94f, .41f, 0}, V{1.29f, 1.31f, 0}, .04f, orange);
                }
            }
            for (int i = 0; i < 3; i++) {
                float x1[] = {-4.5f, -.85f, 1.5f, 2.22f}, ys[] = {.38f, 0, 0, 0},
                      width[] = {.2f, .805f, .805f, .72f};
                V n{x1[i], ys[i], s * width[i]}, k{x1[i + 1], ys[i + 1], s * width[i + 1]};
                quad(n - .14f * Y, k - .14f * Y, k + .14f * Y, n + .14f * Y, white);
                tube(n - .168f * Y, k - .168f * Y, .03f, navy);
                tube(n + .164f * Y, k + .164f * Y, .016f, navy);
            }
            for (int i = 0; i < 5; i++)
                box(V{1.61f + .095f * i, -.22f, (.768f - i * .016f) * s}, V{.022f, .09f, .021f}, black);
            box(V{.023f, .23f, s * .778f}, V{.133f, .021f, .03f}, steel);
            tube(V{1.92f, -.42f, s * .54f}, V{1.48f, -.89f, s * .63f}, .103f, iron);
            for (int i = 0; i < 8; i++) {
                float z = s * (1.2f + .7f * i);
                tube(V{-.73f, 1.326f, z}, V{1.13f, 1.344f, z}, .012f, navy, -1, 6, false);
                box(V{-.63f, 1.31f, z}, V{.158f, .043f, .029f}, iron);
            }
            tube(V{1.26f, 1.39f, s * 2.8f}, V{1.33f, 1.39f, s * 2.8f}, .081f, paint(0xffefa3, 4));
            V foot = side * 1.33f - 1.7f * Y;
            tube(foot - 2.82f * X + .14f * Y, foot - .85f * X, .09f, white, .3f, 20);
            tube(foot - .85f * X, foot + 1.68f * X, .305f, white, .32f, 20);
            tube(foot + 1.68f * X, foot + 2.85f * X + .38f * Y, .32f, white, .07f, 20);
            tube(foot - .91f * X - .11f * Y, foot + 1.67f * X - .11f * Y, .271f, navy, .28f, 20);
            for (float x : {-.91f, 1.24f}) {
                tube(x * X - .33f * Y + .54f * side, foot + x * X, .075f, iron);
                tube(x * X - 1.62f * Y, foot + x * X, .056f, steel);
                tube(x * X - .32f * Y + .69f * side, x * .45f * X + 1.38f * Y + 4.27f * side, .056f,
                     x < 0 ? navy : white);
            }
            tube(-.91f * X - .41f * Y + .61f * side, foot + 1.24f * X, .033f, iron);
            wing(0, s * 4.58f, orange);
            wing(s * 4.58f, s * 5.1f, white);
            wing(s * 5.1f, s * 5.38f, navy);
            wing(s * 5.38f, s * 5.84f, white);
            wing(s * 5.84f, s * 6.74f, orange);
            tube(V{.7f, 1.39f, s * 6.74f}, V{.7f, 1.39f, s * 6.88f}, .092f,
                 s > 0 ? flame : paint(0x4fffc1, 4));
            box(V{-4.02f, .52f, s * 1.1f}, V{.55f, .05f, 1.1f}, orange);
            quad(V{-4.59f, .4f, s * .09f}, V{-4.99f, 2.4f, s * .09f}, V{-4.14f, 2.39f, s * .09f},
                 V{-3.14f, .4f, s * .09f}, orange);
            box(V{-4.37f, 1.88f, s * .095f}, V{.55f, .105f, .01f}, white);
        }
        tube(V{-4.7f, 2.41f, 0}, V{-1.37f, 1.22f, 0}, .009f, navy);
        tube(V{-1.37f, 1.22f, 0}, V{-1.33f, .61f, 0}, .03f, navy);
        q = turn(0, X);
        origin = V{0, 0, 0};
    }
    void crane(V load) {
        V base{load.x, 0, load.z - 8};
        for (float s : {-1.f, 1.f}) {
            for (float k : {-1.f, 1.f}) {
                tube(base + .66f * (s * X + k * Z), base + .66f * (s * X + k * Z) + 16 * Y, .116f, gold);
                tube(load + V{s * 1.53f, 1.14f, k * 1.42f}, load + 2.64f * Y, .042f, black);
                box(load + V{s * 1.56f, 0, k * 1.48f}, V{.084f, 1.13f, .08f}, navy);
            }
            for (int i = 0; i < 15; i++) {
                float x = i % 2 ? .65f : -.65f;
                tube(base + V{x, float(i), s * .65f}, base + V{-x, i + 1.f, s * .65f}, .074f, gold, -1, 6);
            }
            box(load + 1.06f * s * Y, V{1.65f, .12f, 1.56f}, gold);
            for (int i = -5; i <= 5; i++)
                box(load + V{i * .28f, 1.06f * s, 1.56f}, V{.072f, .125f, .02f}, black);
        }
        box(base, V{2, .78f, 2}, iron);
        box(base + V{0, 14, 3}, V{.7f, .22f, 6.46f}, navy);
        tube(base + 16 * Y, base + V{0, 14, 9}, .1f, iron);
        tube(load + 2.62f * Y, V{load.x, 14, load.z}, .054f, black);
        box(load, V{1.53f, 1.05f, 1.48f}, paint(0xa3330a));
        for (int k = -6; k <= 6; k++) {
            box(load + .237f * k * X, V{.083f, 1, 1.53f}, orange);
            box(load + .217f * k * Z, V{1.563f, 1, .067f}, orange);
        }
        box(load + 1.56f * Z, V{.56f, .54f, .04f}, gold);
        for (float s : {-1.f, 1.f})
            tube(load + V{0, .26f, 1.61f}, load + V{s * .35f, -.14f, 1.61f}, .092f, black);
    }
    void harbor(const World &w) {
        for (int j = 0; j < 22; j++)
            box(V{0, .75f, .32f + j * .4f}, V{3.28f, .11f, .193f}, wood);
        for (float x : {-3.17f, 3.17f}) {
            for (int j = 0; j <= 3; j++) {
                V a{x, 0, .42f + 2.64f * j};
                tube(a - Y, a + 1.92f * Y, .168f, wood);
                tube(a + 1.77f * Y, a + 1.95f * Y, .183f, iron);
                if (j == 3)
                    continue;
                for (int i = 0; i < 8; i++) {
                    auto pt = [a](int k) { return a + V{0, 1.51f - .3f * sinf(k * pi / 8), .33f * k}; };
                    tube(pt(i), pt(i + 1), .04f, paint(0xa48358), -1, 6, false);
                }
            }
        }
        auto ground = [&](int i, int j) {
            float x = i / 6.f - 6, z = j / 6.f + 6;
            return V{x, w.sand(x, z), z};
        };
        for (int i = 1; i < sandN; i++)
            for (int j = 1; j < sandN; j++)
                quad(ground(i - 1, j - 1), ground(i, j - 1), ground(i, j), ground(i - 1, j),
                     paint(0xc4a67a, 5));
        for (int i = 0; i < int(w.reeds.size()); i++) {
            V p = World::reedRoot(i);
            for (int k = 0; k < 5; k++) {
                float a = 1.81f * k + .61f * i;
                V dir = cosf(a) * X + sinf(a) * Z, side = cross(dir, Y);
                V mid = p + dir * .19f + Y * .31f,
                  tip = p + .42f * dir + Y * (.61f + .24f * cosf(a)) + .25f * X * sinf(w.reeds[i] * 3 + a);
                F m = paint(k % 2 ? 0x8b9439 : 0x5c762c);
                quad(p - .025f * side, p + .025f * side, mid + .051f * side, mid - .051f * side, m);
                tri(mid + .051f * side, mid - .051f * side, tip, m);
            }
        }
        std::mt19937 rng(502);
        auto rand = [&]() { return float(rng() % 10000) * .0001f; };
        V cape{-46, 0, -64};
        for (int j = 0; j < 69; j++) {
            float x = rand() * 31 - 15.5f;
            V p = cape + V{x, -2, rand() * 16 - 8};
            tube(p, p + V{rand() * 3, 6 + rand() * 5 - fabsf(x) * .31f, rand() * 2}, rand() * 4 + 2,
                 paint(j % 2 ? 0x3b4850 : 0x29343b), 1 + rand() * 2, 6);
        }
        for (int i = 0; i < 90; i++) {
            float x = rand() * 33.f - 17.f;
            float z = rand() * 9.f - 9.f;
            V p = cape + V{x, 5.f - .12f * fabsf(x), z};
            float size = 1.4f + 2.f * rand();
            for (int j = 0; j < 4; j++) {
                V a = p + size * Y * (j * .4f);
                tube(a, a + size * Y, (.43f - .068f * j) * size, paint(0x173733), .021f, 7, false);
            }
        }
        for (int i = 0; i < 5; i++)
            tube(cape + Y * (7 + 3.23f * i), cape + Y * (10.23f + 3.23f * i), 2.44f - .2f * i,
                 i % 2 ? red : white, 2.24f - .2f * i, 28);
        tube(cape + 23 * Y, cape + 24 * Y, 1.68f, black, 2.46f, 24);
        for (int j = 0; j < 4; j++) {
            tube(cape + V{.1f, 8.41f + j * 3.23f, 0}, cape + V{.1f, 8.41f + j * 3.23f, 2.51f - .19f * j},
                 .33f, black);
        }
        for (int j = 0; j < 32; j++) {
            auto rail = [&](int k) {
                return cape + 25.f * Y + 2.43f * (cosf(k * pi / 16) * X + sinf(k * pi / 16) * Z);
            };
            tube(rail(j), rail(j + 1), .039f, navy, -1, 5, false);
            tube(rail(j), rail(j) - Y, .035f, navy, -1, 5, false);
        }
        tube(cape + 24 * Y, cape + 26 * Y, 1.31f, amber, 1.31f, 20);
        tube(cape + 26 * Y, cape + 27.7f * Y, 1.9f, red, .13f, 24);
        for (int i = 0; i < 10; i++) {
            V p = cape + 1.33f * (cosf(i * pi / 5) * X + sinf(i * pi / 5) * Z);
            tube(p + 24 * Y, p + 26 * Y, .083f, black);
        }
        for (int i = 0; i < 10; i++) {
            auto a = World::gull(i, w.gulls[i]);
            for (float s : {1.f, -1.f}) {
                V j = a + V{s * .42f, .28f * sinf(w.gulls[i] * 6 + i), 0};
                tri(a - .1f * Z, j, a + .12f * Z, white);
                tri(j + .07f * Z, j - .08f * Z, j + V{.36f * s, -.19f, 0}, navy);
            }
        }
        for (int i = 0; i < w.mission; i++)
            crane(w.cargo[i].p);
        box(fireBase - .51f * Y, V{1.48f, .49f, 1.19f}, navy);
        box(fireBase - .09f * Y, V{1.54f, .12f, 1.22f}, orange);
        for (float k : {-1.f, 1.f}) {
            V a = fireBase + .63f * k * X;
            tube(a, a + .68f * Y, .36f, red);
            tube(a + .23f * Y, a + .37f * Y, .368f, white);
        }
        for (auto &b : w.debris) {
            origin = b.p;
            q = b.q;
            box(V{0, 0, 0}, b.halfSize, wood);
            for (float s : {1.f, -1.f}) {
                box(X * (b.halfSize.x * .74f * s), V{.038f, b.halfSize.y + .012f, b.halfSize.z + .012f},
                    iron);
                if (b.halfSize.y > .2f) {
                    for (float k : {1.f, -1.f}) {
                        box(V{0, k * .37f, s * .44f}, V{.445f, .047f, .036f}, wood);
                        box(V{.407f * k, 0, s * .436f}, V{.04f, .405f, .03f}, wood);
                    }
                    for (int j = 0; j < 4; j++)
                        box(V{0, -.3f + j * .2f, .442f * s}, V{.362f, .097f, .013f}, wood);
                    tube(V{-.36f, -.35f, s * .456f}, V{.36f, .35f, s * .456f}, .051f, wood, -1, 4);
                }
            }
        }
        origin = V{0, 0, 0};
        q = turn(0, X);
    }
    void flashlight(const Beam &b) {
        V o = b.eye + .489f * b.right - .341f * b.up + .521f * b.forward;
        V axis = normalized(b.forward - .51f * b.right + .34f * b.up);
        auto part = [&](float z, float h, float r, F m, float tip = -1) {
            m.w = 6;
            tube(o + z * axis, o + (z + h) * axis, r, m, tip, 32);
        };
        part(-.27f, .34f, .061f, black);
        part(.04f, .037f, .067f, gold);
        part(.075f, .1f, .069f, iron, .093f);
        for (int i = 0; i < 6; i++)
            part(.12f + .012f * i, .007f, .086f + .002f * i, navy);
        part(.185f, .105f, .095f, navy);
        part(.24f, .032f, .098f, gold);
        part(.288f, .02f, .103f, steel);
        part(.308f, .029f, .104f, black);
        for (int j = 0; j < 30; j++) {
            float t = 2 * pi * j / 30;
            V ridge = .094f * (cosf(t) * b.up + sinf(t) * normalized(cross(axis, b.up)));
            ridge -= axis * dot(ridge, axis);
            tube(o + .194f * axis + ridge, o + .232f * axis + ridge, .0061f, paint(0x48545b, 6), -1, 6);
        }
        for (int j = 0; j < 7; j++)
            part(.005f - .018f * j, .008f, .068f, iron);
        for (int i = 0; i < 4; i++) {
            V p = o + .042f * b.right + axis * (.02f - .049f * i);
            tube(p - .058f * b.up, p + .065f * b.up, .046f, paint(0x222527, 6), .037f);
        }
        tube(o + .069f * b.up, o + .069f * b.up + .051f * axis, .009f, paint(b.lit ? 0xffac11 : 0x38e7c6, 4));
    }
};
} // namespace
void Geometry::build(const World &w) {
    vertices.clear();
    Builder b{vertices};
    b.aircraft(w);
    b.harbor(w);
    b.flashlight(w.beam);
}
} // namespace tl
