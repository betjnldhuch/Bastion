#pragma once

#include "WorldAssets.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <stdexcept>

namespace bastion::art {

// All file formats used here are little endian and may have unaligned fields.
struct View {
    const std::uint8_t* data;
    std::size_t size;
    View part(std::size_t at, std::size_t length) const {
        if (at > size || length > size - at) throw std::runtime_error("short asset");
        return {data + at, length};
    }
    unsigned u8(std::size_t at) const { return *part(at, 1).data; }
    unsigned u16(std::size_t at) const {
        auto p = part(at, 2).data;
        return unsigned(p[0]) | unsigned(p[1]) << 8;
    }
    std::uint32_t u32(std::size_t at) const {
        auto p = part(at, 4).data;
        return std::uint32_t(p[0]) | std::uint32_t(p[1]) << 8 |
               std::uint32_t(p[2]) << 16 | std::uint32_t(p[3]) << 24;
    }
    float number(std::size_t at) const {
        auto bits = u32(at);
        float n;
        std::memcpy(&n, &bits, sizeof(n));
        if (!std::isfinite(n)) throw std::runtime_error("nonfinite coordinate");
        return n;
    }
    std::string name(std::size_t at, std::size_t length) const {
        auto p = part(at, length).data;
        return std::string(p, std::find(p, p + length, 0));
    }
};

inline std::string lower(std::string s) {
    for (char& c : s) if (c >= 'A' && c <= 'Z') c += 'a' - 'A';
    return s;
}

inline void require(bool valid, const char* reason) {
    if (!valid) throw std::runtime_error(reason);
}

} // namespace bastion::art
