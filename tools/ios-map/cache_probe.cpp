#include "../../mobile/ios/WorldAssets/CacheArchive.hpp"
#include <iostream>

int main(int argc, char **argv) {
    if (argc == 2 && std::string(argv[1]) == "--space") {
        const auto limit = 740025604 + bastion::cache::detail::reserve;
        try {
            bastion::cache::detail::checkSpace(740025604, limit);
        } catch (const bastion::cache::Error &) {
            return 1;
        }
        try {
            bastion::cache::detail::checkSpace(740025604, limit - 1);
        } catch (const bastion::cache::Error &error) {
            return error.code == bastion::cache::Error::noSpace && error.bytesNeeded == limit ? 0 : 1;
        }
        return 2;
    }
    if (argc < 3 || argc > 4) return 2;
    std::uint64_t last = 0;
    try {
        bastion::cache::extract(argv[1], argv[2], [&](std::uint64_t done, std::uint64_t total) {
            if (done < last || done > total) throw std::logic_error("invalid progress");
            last = done;
            return argc == 3 || done < std::stoull(argv[3]);
        });
        std::cout << last << '\n';
        return 0;
    } catch (const bastion::cache::Error &error) {
        std::cerr << "archive error " << error.code << '\n';
        return 1;
    }
}
