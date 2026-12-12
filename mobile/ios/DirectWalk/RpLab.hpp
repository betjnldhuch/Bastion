#pragma once
#include <raknet/BitStream.h>
#include <raknet/StringCompressor.h>
#include <algorithm>
#include <array>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <string_view>

namespace lab {
struct Dialog {
    static constexpr int capacity = 8192;
    int16_t id = -1;
    uint8_t style = 0;
    int32_t revision = 0;
    std::array<char, capacity> body{};

    bool read(RakNet::BitStream& bits) {
        int16_t next;
        if (!bits.Read(next) || revision == INT32_MAX) return false;
        ++revision;
        id = -1;
        body[0] = 0;
        if (next == -1) return true;
        if (next < 0 || !bits.Read(style) || style > 5) return false;
        for (int i = 0; i < 3; ++i) {
            uint8_t length;
            if (!bits.Read(length) || bits.GetNumberOfUnreadBits() < length * 8) return false;
            bits.IgnoreBits(length * 8);
        }
        if (!RakNet::StringCompressor::Instance()->DecodeString(body.data(), capacity, &bits))
            return false;
        id = next;
        return true;
    }

    bool list() const { return style == 2 || style == 4 || style == 5; }

    bool item(int index, std::string_view& text) const {
        if (index < 0 || index > INT16_MAX) return false;
        std::string_view rows(body.data());
        for (int i = 0; i < index + (style == 5); ++i) {
            auto end = rows.find('\n');
            if (end == std::string_view::npos) return false;
            rows.remove_prefix(end + 1);
        }
        if (rows.empty()) return false;
        text = rows.substr(0, rows.find_first_of("\r\n\t"));
        return text.size() <= 255;
    }
};

struct Peer {
    using Clock = std::chrono::steady_clock;
    uint16_t id = UINT16_MAX;
    float x = 0, y = 0, z = 0;
    Clock::time_point updated{};

    // Outbound open.mp sync has an ID and two optional axes, unlike inbound 207.
    bool read(RakNet::BitStream& data) {
        uint16_t player, discarded;
        if (!data.Read(player) || player >= 2) return false;
        for (int i = 0; i < 2; ++i) {
            bool present;
            if (!data.Read(present) || (present && !data.Read(discarded))) return false;
        }
        float a, b, c;
        if (!data.Read(discarded) || !data.Read(a) || !data.Read(b) || !data.Read(c) ||
            !std::isfinite(a) || !std::isfinite(b) || !std::isfinite(c)) return false;
        id = player;
        x = a; y = b; z = c;
        updated = Clock::now();
        return true;
    }
};
} // namespace lab
