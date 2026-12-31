// Optional offline art exporter. The C game reads the baked meshes directly.
// xcrun clang++ -std=c++20 -O2 tools/bake_launch.cpp -o dist/bake-launch
// dist/bake-launch
#include "../native/Engine.h"
#include <algorithm>
#include <array>
#include <fstream>
#include <stdexcept>
#include <vector>

static V cross(V x, V y) { return simd_cross(x, y); }
static float dot(V x, V y) { return simd_dot(x, y); }
F paint(uint32_t hex, float type = 0) {
  auto linear = [](unsigned v) { return powf(float(v & 255) / 255, 2.2f); };
  return F{linear(hex >> 16), linear(hex >> 8), linear(hex), type};
}
const F orange = paint(0xff510e, 1), navy = paint(0x172a35, 1),
        white = paint(0xfff1d4, 1), iron = paint(0x495665, 1),
        steel = paint(0xbbc9c7, 1), black = paint(0x171e22),
        gold = paint(0xffba28, 1), amber = paint(0xffb834, 4),
        red = paint(0xea3417, 1), wood = paint(0x876147, 3);
const V X{1, 0, 0}, Y{0, 1, 0}, Z{0, 0, 1};
struct Builder {
  std::vector<Vertex> &buffer;
  V origin{0, 0, 0};
  Q q = turn(0, X);
  V point(V a) { return origin + simd_act(q, a); }
  void vertex(V p, V n, F m) {
    buffer.push_back({vec(point(p), 1), vec(simd_act(q, n), 0), m, vec(p, 0)});
  }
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
  void tube(V a, V b, float r, F m, float r2 = -1, int count = 10,
            bool caps = true) {
    if (r2 < 0)
      r2 = r;
    V axis = normalized(b - a),
      u = normalized(cross(axis, fabsf(axis.x) < .85f ? X : Z)),
      v = cross(axis, u);
    float slope = (r - r2) / std::max(.0001f, simd_length(b - a));
    V d = u;
    for (int i = 1; i <= count; i++) {
      float t = 2 * kPi * i / count;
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
  // Hull stations and deck fittings are built once in metres, in the
  // same local frame as the boat collision surfaces in Sim.metal.
  void rescueLaunch() {
    const F shell = paint(0xee4c0f, 22), bottom = paint(0x832920, 22),
            hull = paint(0x102b3a, 22);
    const F chine = paint(0x181c21, 23), glass = paint(0x0f2832, 24),
            trim = paint(0xdedbcd, 22);
    const F alloy = paint(0x9cadb8, 25), seal = paint(0x101418, 23),
            lamp = paint(0xffecb6, 4);
    auto shape = [](float u) {
      float a = sat((u - .48f) / .52f);
      return (1.81f + .11f * sinf(u * kPi)) * (1.f - .985f * powf(a, 2.45f));
    };
    auto waterline = [](float u) { return .98f + .53f * powf(u, 4.5f); };
    auto gunwale = [&](float u, float side, float y = 0.f) {
      return V{-5.14f + 10.52f * u, waterline(u) + y, side * shape(u)};
    };
    for (float side : {-1.f, 1.f}) {
      auto station = [&](float u) {
        V a = gunwale(u, side);
        float z = a.z, y = a.y;
        float keel = -.85f + 1.82f * powf(u, 6.f);
        return std::array<V, 10>{
            V{a.x - .56f * u, keel, 0},
            V{a.x - .38f * u, keel * .58f + .13f * y, .68f * z},
            V{a.x - .25f * u, keel * .31f + .24f * y, .87f * z},
            V{a.x - .22f * u, keel * .25f + .29f * y, .93f * z},
            V{a.x - .15f * u, keel * .18f + .4f * y, .935f * z},
            V{a.x - .06f * u, .77f * y, z},
            a,
            a - .09f * side * Z,
            a - .14f * side * Z - .105f * Y,
            V{a.x, a.y - .105f, 0}};
      };
      F sections[] = {bottom, bottom, trim,  hull, hull,
                      shell,  chine,  shell, iron};
      auto prev = station(0);
      V center{-5.14f, .06f, 0};
      for (size_t j = 1; j < prev.size(); ++j)
        tri(center, prev[j - 1], prev[j], hull);
      for (int i = 1; i <= 72; ++i) {
        float u = float(i) / 72, v = float(i - 1) / 72;
        auto next = station(u);
        for (size_t j = 1; j < prev.size(); ++j)
          quad(prev[j - 1], prev[j], next[j], next[j - 1], sections[j - 1]);
        for (float h : {-.26f, -.058f}) {
          V a = gunwale(v, side, h), b = gunwale(u, side, h);
          tube(a, b, h < -.12f ? .113f : .072f, chine, -1, 12, false);
        }
        for (float h : {.31f, .66f}) {
          auto rail = [&](float w) {
            V a = gunwale(w, side, h);
            a.z *= .91f;
            return a;
          };
          tube(rail(v), rail(u), .022f, alloy, -1, 8, false);
          if (i % 6 == 0) {
            V a = rail(u);
            tube(a - .74f * Y, a, .026f, alloy);
            tube(a - .68f * Y, a - .6f * Y, .053f, steel);
          }
        }
        if (i % 3 == 0) {
          V a = gunwale(u, side, -.26f);
          tube(a, a + side * .125f * Z, .027f, alloy, -1, 8);
        }
        prev = next;
      }
      for (float x : {-4.56f, -3.37f, 2.32f, 3.28f}) {
        V a = gunwale((x + 5.14f) / 10.52f, side, .024f) - .21f * side * Z;
        tube(a, a + .093f * Y, .045f, steel);
        tube(a - .14f * X + .093f * Y, a + .14f * X + .093f * Y, .032f, alloy);
      }
      // Cabin sides. Each pane has an independent gasket, metal
      // surround, sill and fasteners in the sloped cabin wall.
      auto sidewall = [&](float x, float y, float out = 0.f) {
        return V{x, y, side * (1.317f - .101f * (y - 1.f) + out)};
      };
      auto panel = [&](float x0, float x1, float y0, float y1, float out,
                       F mat) {
        quad(sidewall(x0, y0, out), sidewall(x1, y0, out),
             sidewall(x1, y1, out), sidewall(x0, y1, out), mat);
      };
      panel(-2.84f, 1.47f, .86f, 3.06f, 0, shell);
      panel(-2.84f, 1.47f, 1.07f, 1.146f, .01f, trim);
      panel(-2.74f, 1.41f, 1.79f, 1.844f, .015f, seal);
      for (int i = 0; i < 4; ++i) {
        float l = -2.7f + i * 1.036f, r = l + .958f;
        panel(l, r, 1.944f, 2.94f, .012f, seal);
        panel(l + .037f, r - .037f, 1.99f, 2.89f, .024f, alloy);
        panel(l + .056f, r - .056f, 2.016f, 2.865f, .037f, glass);
        for (float x : {l + .024f, r - .024f})
          for (float y : {1.985f, 2.87f}) {
            V p = sidewall(x, y, .024f);
            tube(p, p + side * .016f * Z, .019f, alloy, -1, 6);
          }
      }
      auto front = [&](float z, float y, float off = 0.f) {
        return V{1.47f + .215f * (y - 1.87f) + off, y, z};
      };
      quad(sidewall(1.47f, 1.87f), sidewall(1.47f, 3.06f),
           front(side * 1.11f, 3.06f), front(side * 1.224f, 1.87f), shell);
      auto windscreen = [&](float l, float r, float down, float up, float off,
                            F m) {
        quad(front(l * side, down, off), front(r * side, down, off),
             front(r * side, up, off), front(l * side, up, off), m);
      };
      windscreen(0, 1.14f, 1.87f, 3.06f, .002f, shell);
      windscreen(.027f, 1.072f, 1.935f, 2.962f, .011f, seal);
      windscreen(.086f, 1.029f, 1.976f, 2.912f, .025f, glass);
      tube(front(side * .62f, 2.95f, .051f), front(side * .415f, 2.39f, .057f),
           .017f, seal);
      tube(front(side * .18f, 2.18f, .07f), front(side * .76f, 2.54f, .07f),
           .021f, chine);
      for (float x : {-2.61f, 1.29f}) {
        V p = sidewall(x, 1.24f, .112f);
        tube(p, p + .55f * Y, .022f, steel);
        for (float y : {0.f, .55f})
          tube(p + y * Y, p + y * Y - side * .17f * Z, .023f, alloy);
      }
      V a{1.17f, 3.26f, 1.12f * side};
      box(a, {.231f, .122f, .104f}, seal);
      tube(a + .1f * Y, a + .18f * Y, .088f,
           paint(side > 0 ? 0x25f486 : 0xff2411, 4));
      // Lifering, reflective bands and grab line on the back bulkhead.
      V centerRing{-2.96f, 1.49f, side * .735f};
      for (int k = 0; k < 36; k++) {
        auto ring = [&](int j, float r) {
          return centerRing +
                 r * (cosf(j * kPi / 18) * Y + sinf(j * kPi / 18) * Z);
        };
        tube(ring(k, .361f), ring(k + 1, .361f), .079f,
             k % 9 < 2 ? trim : shell, -1, 10, false);
        tube(ring(k, .458f), ring(k + 1, .458f), .013f, trim, -1, 6, false);
      }
      for (float x : {-2.68f, 1.56f}) {
        V a{x, 3.27f, side * .98f};
        box(a, {.16f, .076f, .135f}, seal);
        box(a + X * .164f, {.009f, .051f, .108f}, lamp);
      }
      // Tie rubber fenders under the guard rail. End caps and the
      // knot use different materials to pick up highlights in spray.
      for (float x : {-3.63f, -1.94f, 1.27f}) {
        V a = gunwale((x + 5.14f) / 10.52f, side, .55f);
        V hang = a + V{.105f, -.38f, side * .209f};
        tube(a - .09f * side * Z, hang, .019f, trim);
        tube(a - .09f * side * Z, hang - .06f * X, .016f, trim);
        tube(hang, hang - .112f * Y, .052f, chine, .156f, 16);
        tube(hang - .112f * Y, hang - .602f * Y, .156f, chine, -1, 16);
        tube(hang - .599f * Y, hang - .694f * Y, .156f, chine, .061f, 16);
        for (int j = 0; j < 9; j++) {
          V rib = hang - (.118f + .059f * j) * Y;
          tube(rib, rib - .013f * Y, .16f, seal, -1, 16, false);
        }
      }
      // VHF aerials and diagonal mast stays.
      tube(V{-1.72f, 3.24f, side * .89f}, V{-.79f, 4.84f, 0}, .037f, steel);
      tube(V{-1.62f, 3.26f, side * .63f}, V{-2.18f, 5.76f, side * .75f}, .021f,
           navy, .009f);
      V tip{-.82f, 4.19f, side * .896f};
      tube(tip, tip + .16f * Y, .095f, black);
      tube(tip + .16f * Y, tip + .31f * Y, .081f, amber);
      tube(tip + .31f * Y, tip + .339f * Y, .09f, black);
    }
    box({-.685f, 1.37f, 0}, {2.145f, .514f, 1.201f}, shell);
    box({-2.799f, 2.35f, 0}, {.043f, .739f, 1.137f}, shell);
    // Aft weather door, framed windows and a transom grab rail.
    box({-2.866f, 1.94f, 0}, {.024f, .986f, .345f}, seal);
    box({-2.897f, 1.94f, 0}, {.017f, .96f, .312f}, shell);
    for (float z : {-.743f, 0.f, .743f}) {
      float width = z == 0 ? .251f : .31f;
      box({-2.926f, 2.462f, z}, {.014f, .373f, width}, seal);
      box({-2.942f, 2.462f, z}, {.009f, .34f, width - .034f}, glass);
    }
    tube({-2.976f, 1.95f, .08f}, {-2.976f, 1.95f, .26f}, .025f, alloy);
    for (float z : {-1.45f, -.48f, .48f, 1.45f}) {
      tube({-5.07f, .98f, z}, {-5.07f, 1.56f, z}, .033f, steel);
    }
    tube({-5.07f, 1.56f, -1.66f}, {-5.07f, 1.56f, 1.66f}, .032f, steel);
    box({-.47f, 3.075f, 0}, {2.38f, .058f, 1.279f}, seal);
    box({-.47f, 3.164f, 0}, {2.406f, .056f, 1.3f}, shell);
    box({-.47f, 3.222f, 0}, {2.31f, .027f, 1.209f}, trim);
    tube({-.61f, 3.23f, 0}, {-.95f, 5.51f, 0}, .087f, steel, .045f);
    tube({-.82f, 4.19f, -1}, {-.82f, 4.19f, 1}, .036f, alloy);
    tube({-.95f, 5.51f, 0}, {-.95f, 5.664f, 0}, .065f, lamp);
    tube({.13f, 3.24f, 0}, {.13f, 3.69f, 0}, .204f, alloy);
    tube({.13f, 3.62f, 0}, {.13f, 3.812f, 0}, .41f, trim, .383f, 32);
    tube({.13f, 3.71f, 0}, {.13f, 3.732f, 0}, .406f, seal, -1, 32);
    tube({.13f, 3.812f, 0}, {.13f, 3.926f, 0}, .383f, trim, .203f, 32);
    tube({1.34f, 3.24f, 0}, {1.34f, 3.55f, 0}, .131f, seal);
    tube({1.12f, 3.56f, 0}, {1.58f, 3.56f, 0}, .162f, alloy, .228f, 24);
    tube({1.58f, 3.56f, 0}, {1.59f, 3.56f, 0}, .196f, lamp, -1, 24);
    for (float x : {2.2f, 3.33f}) {
      float y = waterline((x + 5.14f) / 10.52f);
      box({x, y, 0}, {.42f, .11f, .63f}, seal);
      box({x, y + .11f, 0}, {.396f, .027f, .61f}, iron);
      tube({x, y + .14f, -.21f}, {x, y + .14f, .21f}, .024f, steel);
    }
    for (int i = -1; i <= 1; i++) {
      V engine{-5.37f, .43f, i * .85f};
      tube(engine - .4f * Y, engine + .34f * Y, .326f, seal, .39f, 24);
      tube(engine + .34f * Y, engine + .462f * Y, .39f, seal, .281f, 24);
      tube(engine + .097f * Y, engine + .173f * Y, .386f, red, -1, 24);
      tube(engine + .221f * Y, engine + .255f * Y, .388f, trim, -1, 24);
      tube(engine - .32f * Y, engine - 1.33f * Y, .113f, steel);
    }
  }
  void signalBuoy(float charge) {
    V base = beacon - beacon.y * Y;
    F m = paint(0xb12112, 1);
    tube(base - .35f * Y, base + .42f * Y, .81f, m, .75f, 36);
    tube(base + .42f * Y, base + .73f * Y, .75f, m, .42f, 36);
    tube(base + .31f * Y, base + .41f * Y, .783f, black, -1, 36);
    tube(base + .7f * Y, base + 2.19f * Y, .372f, m, .247f, 24);
    tube(base + 1.02f * Y, base + 1.254f * Y, .36f, white, .342f, 24);
    for (int i = 0; i < 8; i++) {
      float a = kPi * .25f * i;
      V v = cosf(a) * X + sinf(a) * Z;
      tube(base + .62f * Y + v * .536f, beacon - .26f * Y + v * .301f, .018f,
           steel);
    }
    tube(beacon - .37f * Y, beacon - .19f * Y, .345f, navy, -1, 24);
    tube(beacon - .19f * Y, beacon + .157f * Y, .22f,
         paint(charge < 1 ? 0xff1c08 : 0x2dff83, 4), -1, 24);
    tube(beacon + .157f * Y, beacon + .235f * Y, .286f, black, .24f, 24);
    for (int j = -3; j <= 3; ++j) {
      V p = beacon + j * .045f * Y;
      tube(p, p + .013f * Y, .231f, iron, -1, 32);
    }
    for (float h : {.11f, .266f, .46f, .72f, 1.f, 1.296f, 2.07f}) {
      float r = h < .45f   ? .836f
                : h < .7f  ? .732f
                : h < .9f  ? .435f
                : h < 1.2f ? .377f
                : h < 1.5f ? .352f
                           : .314f;
      tube(base + h * Y, base + (h + .029f) * Y, r, h < .46f ? black : iron, -1,
           32);
    }
    for (int j = 0; j < 20; ++j) {
      V n = cosf(j * kPi / 10) * X + sinf(j * kPi / 10) * Z;
      V a = base + .52f * Y + .696f * n;
      tube(a - n * .072f, a, .024f, steel, -1, 8);
    }
    tube(beacon + .234f * Y, beacon + .86f * Y, .02f, steel);
  }
  void pier() {
    for (int j = 0; j < 22; j++)
      box(V{0, .75f, .32f + j * .4f}, V{3.28f, .11f, .193f}, wood);
    for (float x : {-3.17f, 3.17f}) {
      for (int j = 0; j <= 3; j++) {
        if (x > 0 && j == 0)
          continue;
        V a{x, 0, .42f + 2.64f * j};
        tube(a - Y, a + 1.92f * Y, .168f, wood);
        tube(a + 1.77f * Y, a + 1.95f * Y, .183f, iron);
        if (j == 3)
          continue;
        for (int i = 0; i < 8; i++) {
          auto pt = [a](int k) {
            return a + V{0, 1.51f - .3f * sinf(k * kPi / 8), .33f * k};
          };
          tube(pt(i), pt(i + 1), .04f, paint(0xa48358), -1, 6, false);
        }
      }
    }
    V cape{-46, 0, -64};
    for (int i = 0; i < 5; i++)
      tube(cape + Y * (7 + 3.23f * i), cape + Y * (10.23f + 3.23f * i),
           2.44f - .2f * i, i % 2 ? red : white, 2.24f - .2f * i, 28);
    tube(cape + 23 * Y, cape + 24 * Y, 1.68f, black, 2.46f, 24);
    for (int j = 0; j < 4; j++) {
      tube(cape + V{.1f, 8.41f + j * 3.23f, 0},
           cape + V{.1f, 8.41f + j * 3.23f, 2.51f - .19f * j}, .33f, black);
    }
    for (int j = 0; j < 32; j++) {
      auto rail = [&](int k) {
        return cape + 25.f * Y +
               2.43f * (cosf(k * kPi / 16) * X + sinf(k * kPi / 16) * Z);
      };
      tube(rail(j), rail(j + 1), .039f, navy, -1, 5, false);
      tube(rail(j), rail(j) - Y, .035f, navy, -1, 5, false);
    }
    tube(cape + 24 * Y, cape + 26 * Y, 1.31f, amber, 1.31f, 20);
    tube(cape + 26 * Y, cape + 27.7f * Y, 1.9f, red, .13f, 24);
    for (int i = 0; i < 10; i++) {
      V p = cape + 1.33f * (cosf(i * kPi / 5) * X + sinf(i * kPi / 5) * Z);
      tube(p + 24 * Y, p + 26 * Y, .083f, black);
    }

    box({0, .3f, 10.97f}, {18.f, .45f, 6.3f}, paint(0x8d7450, 5));
    tube({-2.92f, .85f, .27f}, {-2.92f, 2.14f, .27f}, .057f, iron);
    tube({-2.92f, 2.14f, .27f}, {-2.92f, 2.48f, .27f}, .132f,
         paint(0x69dbff, 4));
    tube({-2.92f, 2.48f, .27f}, {-2.92f, 2.6f, .27f}, .18f, iron, .063f);
  }
  void lifeRaft() {
    F rubber = paint(0x171d23, 23), canopy = paint(0xf95309, 22);
    auto p = [](int i, float h, float scale) {
      float a = i * kPi / 8;
      return V{1.74f * cosf(a) * scale, h, 1.29f * sinf(a) * scale};
    };
    for (int i = 0; i < 16; i++) {
      for (float h : {.12f, .42f})
        tube(p(i, h, 1), p(i + 1, h, 1), .19f, rubber, -1, 12);
      tube(p(i, .33f, 1.17f), p(i + 1, .33f, 1.17f), .023f, gold);
      if (i % 2 == 0)
        tube(p(i, .36f, 1.16f), p(i, .52f, .95f), .038f, white);
      quad(p(i, .49f, 1), p(i + 1, .49f, 1), p(i + 1, 1.26f, .66f),
           p(i, 1.26f, .66f), (i == 3 || i == 4) ? rubber : canopy);
      tri(p(i, 1.26f, .66f), p(i + 1, 1.26f, .66f), {0, 1.42f, 0}, canopy);
      if (i % 4 == 0)
        tube(p(i, .49f, 1), p(i, 1.27f, .66f), .036f, white);
    }
    tube({0, 1.37f, 0}, {0, 1.78f, 0}, .04f, iron);
    tube({0, 1.74f, 0}, {0, 1.91f, 0}, .11f, paint(0xff4613, 4));
  }
  void flashlight(const Beam &b) {
    V o = b.eye + .522f * b.right - .405f * b.up + .616f * b.forward;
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
    part(.239f, .006f, .098f, black);
    part(.244f, .003f, .098f, steel);
    part(.247f, .024f, .098f, paint(0xed9219));
    part(.271f, .003f, .098f, steel);
    part(.274f, .013f, .099f, navy, .102f);
    part(.288f, .02f, .103f, steel);
    part(.306f, .007f, .104f, iron);
    part(.313f, .013f, .106f, black);
    part(.326f, .011f, .106f, black, .102f);
    for (int j = 0; j < 30; j++) {
      float t = 2 * kPi * j / 30;
      V ridge =
          .094f * (cosf(t) * b.up + sinf(t) * normalized(cross(axis, b.up)));
      ridge -= axis * dot(ridge, axis);
      tube(o + .194f * axis + ridge, o + .232f * axis + ridge, .0061f,
           paint(0x48545b, 6), -1, 6);
    }
    for (int j = 0; j < 7; j++)
      part(.005f - .018f * j, .008f, .068f, iron);
    for (int i = 0; i < 4; i++) {
      V p = o + .042f * b.right + axis * (.02f - .049f * i);
      tube(p - .058f * b.up, p + .065f * b.up, .046f, paint(0x222527, 6),
           .037f);
    }
    tube(o + .069f * b.up, o + .069f * b.up + .051f * axis, .009f,
         paint(b.lit ? 0xffac11 : 0x38e7c6, 4));
  }
};

int main() {
  std::vector<Vertex> out;
  Builder b{out};
  auto save = [&](const char *name) {
    std::ofstream file(std::string("native/models/") + name + ".mesh",
                       std::ios::binary);
    file.write((const char *)out.data(), out.size() * sizeof(Vertex));
    if (!file)
      throw std::runtime_error("Mesh output failed");
    out.clear();
  };
  b.rescueLaunch();
  save("launch");
  b.pier();
  save("pier");
  b.lifeRaft();
  save("raft");
  Beam lamp{};
  lamp.right = X;
  lamp.up = Y;
  lamp.forward = -Z;
  b.flashlight(lamp);
  save("lamp");
  lamp.lit = true;
  b.flashlight(lamp);
  save("lit");
  b.signalBuoy(0);
  save("red");
  b.signalBuoy(1);
  save("green");
}
