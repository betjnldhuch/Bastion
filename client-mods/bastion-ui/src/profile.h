#pragma once
#include <array>
#include <charconv>
#include <string>
#include <string_view>

namespace profile {
// Indices in CControllerConfigManager::m_actions, GTA SA 1.0 US.
// Navigation, enter, jump, sprint, duck, steer, throttle, brake, horn, handbrake.
constexpr int actions[] = {4, 5, 6, 7, 10, 12, 13, 15, 20, 21, 24, 25, 29, 31};
constexpr size_t count = sizeof(actions) / sizeof(actions[0]);
using Keys = std::array<int, count>;

inline bool CanBind(int key) {
    return (key >= 'A' && key <= 'Z' && key != 'T') || (key >= '0' && key <= '9') ||
           key == 32 || (key >= 1019 && key <= 1022) || (key >= 1046 && key <= 1050);
}

// GTA SA uses integer levels from 0 to 64 for both effects and music.
constexpr int FromGtaVolume(int level) { return (level * 100 + 32) / 64; }
constexpr int ToGtaVolume(int master, int channel) { return (master * channel * 64 + 5000) / 10000; }

struct Settings {
    int quality = 1, sensitivity = 100, scale = 100;
    Keys keys{}; // 0 keeps the player's GTA assignment
    int master = 100, effects = 100, radio = 100;
    int brightness = 100, contrast = 100, saturation = 100, sharpness = 55;
    bool hasMix = false; // old profiles inherit GTA's mixer at the first active frame

    std::string Encode() const {
        std::string s = std::to_string(quality) + " " + std::to_string(sensitivity) + " " + std::to_string(scale);
        for (auto k : keys) s += " " + std::to_string(k);
        for (int v : {master, effects, radio, brightness, contrast, saturation, sharpness})
            s += " " + std::to_string(v);
        return s;
    }

    bool Read(std::string_view s) {
        Settings tmp;
        auto next = [&](int& v) {
            if (s.empty()) return false;
            auto [p, ec] = std::from_chars(s.data(), s.data() + s.size(), v);
            if (ec != std::errc{} || (p != s.data() + s.size() && *p != ' ')) return false;
            s.remove_prefix(p - s.data());
            if (!s.empty()) s.remove_prefix(1);
            return true;
        };
        if (!next(tmp.quality) || tmp.quality < 0 || tmp.quality > 2 ||
            !next(tmp.sensitivity) || tmp.sensitivity < 25 || tmp.sensitivity > 250 ||
            !next(tmp.scale) || tmp.scale < 75 || tmp.scale > 130) return false;
        for (auto& k : tmp.keys) if (!next(k) || (k && !CanBind(k))) return false;
        if (!s.empty()) {
            // The suffix is optional only as a whole. A truncated save cannot replace live settings.
            auto read = [&](int& value, int lo, int hi) {
                return next(value) && lo <= value && value <= hi;
            };
            if (!read(tmp.master, 0, 100) || !read(tmp.effects, 0, 100) || !read(tmp.radio, 0, 100) ||
                !read(tmp.brightness, 50, 150) || !read(tmp.contrast, 50, 150) ||
                !read(tmp.saturation, 50, 150) || !read(tmp.sharpness, 0, 100) || !s.empty()) return false;
            tmp.hasMix = true;
        }
        *this = tmp;
        return true;
    }

    // Enter/exit belongs to both contexts. Keep existing GTA overlaps on reset.
    bool Conflict(const Keys& defaults) const {
        for (size_t i = 0; i < count; ++i) {
            if (!keys[i]) continue;
            for (size_t j = 0; j < count; ++j) {
                if (i == j || (i != 4 && j != 4 && (i < 8) != (j < 8))) continue;
                if (keys[i] == (keys[j] ? keys[j] : defaults[j])) return true;
            }
        }
        return false;
    }
};
}
