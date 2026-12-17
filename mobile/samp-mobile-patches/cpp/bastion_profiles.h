#pragma once

#include <cstdint>
#include <cstdlib>
#include <cstring>

namespace Bastion {
// Signed gamepad axes range from -128 to +128. Preserve full lock and the
// original bits at neutral settings, including upstream sentinel values.
constexpr int16_t axis(int16_t raw, int sensitivity, int deadPercent)
{
    if (raw == 0 || (sensitivity == 100 && !deadPercent)) return raw;
    int magnitude = raw < 0 ? -raw : raw;
    if (magnitude >= 128) return raw;
    int dead = (128 * deadPercent + 50) / 100;
    if (magnitude <= dead) return 0;
    int x = ((magnitude - dead) * 128 + (128 - dead) / 2) / (128 - dead);
    int offset = (sensitivity - 100) * x * (128 - x);
    int shaped = x + (offset + (offset < 0 ? -6400 : 6400)) / 12800;
    return static_cast<int16_t>(raw < 0 ? -shaped : shaped);
}

inline int fpsLimit()
{
    const char* cap = std::getenv("BASTION_FPS");
    if (cap && !std::strcmp(cap, "30")) return 30;
    if (cap && !std::strcmp(cap, "90")) return 90;
    if (cap && !std::strcmp(cap, "120")) return 120;
    return 60;
}

inline unsigned textureLimit()
{
    const char* quality = std::getenv("BASTION_TEXTURES");
    if (quality && !std::strcmp(quality, "0")) return 128;
    if (quality && !std::strcmp(quality, "2")) return 4096;
    return 256;
}

// BTX is straight RGBA. Downsample in place with alpha weighting to avoid
// dark fringes on cutouts. Leave odd-sized originals intact.
constexpr void reduce(uint8_t* pixels, uint32_t& width, uint32_t& height, unsigned limit)
{
    while ((width > limit || height > limit) && !(width & 1) && !(height & 1)) {
        auto* target = pixels;
        for (unsigned y = 0; y < height; y += 2) {
            for (unsigned x = 0; x < width; x += 2) {
                auto* a = pixels + 4 * (y * width + x);
                auto* b = a + width * 4;
                unsigned alpha = a[3] + a[7] + b[3] + b[7];
                for (unsigned c = 0; c < 3; ++c) {
                    unsigned sum = a[c]*a[3] + a[c+4]*a[7] + b[c]*b[3] + b[c+4]*b[7];
                    target[c] = alpha ? (sum + alpha / 2) / alpha : 0;
                }
                target[3] = (alpha + 2) / 4;
                target += 4;
            }
        }
        width /= 2;
        height /= 2;
    }
}

// Mild S-curve with cooler darks and warmer light. Build tables once at
// startup. No full-screen pass, extra video buffer or per-frame processing.
struct Grade {
    uint8_t lut[3][256];
    constexpr Grade() {
        for (int i = 0; i <= 255; i++) {
            float x = i / 255.f;
            float t = (2.f * x - 1.f) * x * (1.f - x);
            for (int c = 0; c < 3; ++c)
                lut[c][i] = static_cast<uint8_t>(255.f * (x + (0.20f - c * 0.035f) * t) + .5f);
        }
    }
    constexpr void apply(uint8_t* pixels, unsigned count) const {
        for (; count > 0; --count, pixels += 4)
            for (unsigned c = 0; c < 3; ++c) pixels[c] = lut[c][pixels[c]];
    }
};
}
