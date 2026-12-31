#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <stdexcept>
#include <string>
#include <vector>

namespace tl {
// Decode the scanline-RLE RGBE layout used by our single bundled environment.
// This preserves linear radiance through sky lighting, specular and the HDR resolve.
struct RadianceMap {
    struct Texel {
        _Float16 r, g, b, a;
    };
    unsigned w = 0, h = 0;
    std::vector<Texel> pixels;
    explicit RadianceMap(const char *path) {
        std::ifstream file(path, std::ios::binary);
        std::string line;
        bool rgbe = false;
        while (std::getline(file, line) && !line.empty())
            rgbe |= line == "FORMAT=32-bit_rle_rgbe";
        if (!rgbe || !std::getline(file, line) || sscanf(line.c_str(), "-Y %u +X %u", &h, &w) != 2 ||
            w != 4096 || h != 2048)
            throw std::runtime_error("Invalid Cape Hill HDR panorama");
        auto byte = [&]() {
            int a = file.get();
            if (a < 0)
                throw std::runtime_error("Incomplete HDR image");
            return unsigned(a);
        };
        pixels.resize(w * h);
        std::vector<uint8_t> row(4 * w);
        for (unsigned y = 0; y < h; y++) {
            if (byte() != 2 || byte() != 2 || byte() != (w >> 8) || byte() != (w & 255u))
                throw std::runtime_error("Invalid HDR scanline");
            for (unsigned c = 0; c < 4; c++) {
                unsigned x = 0;
                while (x < w) {
                    unsigned run = byte(), len = run > 128 ? run - 128 : run;
                    if (!len || len > w - x)
                        throw std::runtime_error("Invalid HDR run");
                    if (run > 128)
                        std::fill_n(row.data() + c * w + x, len, byte());
                    else if (!file.read((char *)row.data() + c * w + x, len))
                        throw std::runtime_error("Truncated HDR row");
                    x += len;
                }
            }
            for (unsigned x = 0; x < w; x++) {
                float scale = std::ldexp(1.f, int(row[3 * w + x]) - 136);
                auto value = [&](unsigned c) { return (_Float16)std::min(60000.f, row[x + c * w] * scale); };
                pixels[y * w + x] = {value(0), value(1), value(2), 1};
            }
        }
    }
};
} // namespace tl
