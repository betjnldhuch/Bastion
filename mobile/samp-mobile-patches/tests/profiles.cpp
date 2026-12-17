// Compile as C++20 with -fsyntax-only (host or Android NDK).
#include "../cpp/bastion_profiles.h"

constexpr bool checkAxis(int gain, int dead)
{
    int last = 0;
    for (int x = 0; x <= 128; ++x) {
        int y = Bastion::axis(x, gain, dead);
        if (y < last || y > 128 || Bastion::axis(-x, gain, dead) != -y) return false;
        if (gain == 100 && dead == 0 && x != y) return false;
        if (x <= dead * 128 / 100 && y != 0) return false;
        last = y;
    }
    return last == 128;
}

static_assert(checkAxis(100, 0));
static_assert(checkAxis(50, 25));
static_assert(checkAxis(150, 25));
static_assert(Bastion::axis(64, 50, 0) < 64 && Bastion::axis(64, 150, 0) > 64);
static_assert(Bastion::axis(-32768, 125, 5) == -32768);

constexpr bool checkImage()
{
    uint8_t pixels[] = {
        255,0,0,255, 0,0,255,0, 0,255,0,255, 0,255,0,255,
        0,0,255,0,   0,0,255,0, 0,255,0,255, 0,255,0,255
    };
    uint32_t w = 4, h = 2;
    Bastion::reduce(pixels, w, h, 2);
    if (w != 2 || h != 1 || pixels[0] != 255 || pixels[2] != 0 || pixels[3] != 64 ||
        pixels[4] != 0 || pixels[5] != 255 || pixels[7] != 255) return false;
    constexpr Bastion::Grade grade;
    grade.apply(pixels, 2);
    if (pixels[3] != 64 || pixels[7] != 255) return false;
    for (int c = 0; c < 3; ++c) {
        if (grade.lut[c][0] != 0 || grade.lut[c][255] != 255) return false;
        for (int i = 1; i < 256; ++i)
            if (grade.lut[c][i] < grade.lut[c][i-1]) return false;
    }
    return true;
}
static_assert(checkImage());
