#pragma once

#include <array>
#include <charconv>
#include <string_view>

namespace bastion {
inline bool privateIPv4(std::string_view text) {
    std::array<unsigned, 4> parts{};
    for (unsigned i = 0; i < parts.size(); ++i) {
        const auto dot = text.find('.');
        if ((dot == text.npos) != (i == parts.size() - 1)) return false;
        const auto field = text.substr(0, dot);
        if (field.empty() || field.size() > 3 || (field.size() > 1 && field.front() == '0')) return false;
        const auto end = field.data() + field.size();
        const auto parsed = std::from_chars(field.data(), end, parts[i]);
        if (parsed.ec != std::errc{} || parsed.ptr != end || parts[i] > 255) return false;
        if (dot != text.npos) text.remove_prefix(dot + 1);
    }
    return parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) ||
           (parts[0] == 172 && parts[1] >= 16 && parts[1] <= 31);
}

inline std::string_view movementTestPeer(std::string_view bind, std::string_view phone) {
    if (bind == "127.0.0.1") return "127.0.0.1";
    if (privateIPv4(bind) && privateIPv4(phone) && bind != phone) return phone;
    return {};
}
}
