#pragma once
#include <cstdint>

namespace overlay {
// 2 s windows. Drop quickly under load, require sustained headroom to promote.
// A slow frame after tabbing back into the game is not a GPU sample.
class Budget {
    uint32_t previous = 0, elapsed = 0, frames = 0;
    int good = 0, tier = 1;
public:
    constexpr int Step(uint32_t now) {
        uint32_t dt = now - previous;
        previous = now;
        if (dt > 250) {
            frames = elapsed = good = 0;
            return tier;
        }
        ++frames;
        elapsed += dt;
        if (elapsed < 2000) return tier;
        const auto fps = frames * 1000 / elapsed;
        if (fps < 36 || (tier == 2 && fps < 52)) {
            tier = fps < 36 ? 0 : 1;
            good = 0;
        } else if (tier < 2 && fps >= (tier ? 58u : 46u)) {
            if (++good >= 3) { ++tier; good = 0; }
        } else good = 0;
        frames = elapsed = 0;
        return tier;
    }
};
}
