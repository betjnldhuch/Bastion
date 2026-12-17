#pragma once

#include <algorithm>
#include <array>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <functional>
#include <string>
#include <unordered_set>
#include <vector>
#include <zlib.h>

// Only the classic, single-disk ZIP subset used by the mobile cache.
// The caller owns an unpublished, unique destination and commits it after indexing.
namespace bastion::cache {
namespace fs = std::filesystem;
using Progress = std::function<bool(std::uint64_t, std::uint64_t)>;
struct Error {
    enum Code { unreadable, invalid, unsupported, unsafe, tooLarge, noSpace, write, cancelled } code;
    std::uint64_t bytesNeeded = 0;
};

namespace detail {
constexpr std::uint64_t maxSize = 2ull << 30;
constexpr std::uint64_t reserve = 64ull << 20;
constexpr std::size_t chunk = 64 * 1024;
using Byte = unsigned char;

inline void checkSpace(std::uint64_t total, std::uint64_t available) {
    if (available < total + reserve) throw Error{Error::noSpace, total + reserve};
}

inline std::uint16_t u16(const Byte *p) { return p[0] | (p[1] << 8); }
inline std::uint32_t u32(const Byte *p) { return u16(p) | (std::uint32_t(u16(p + 2)) << 16); }

inline void read(std::ifstream &in, void *data, std::size_t size) {
    if (!in.read(static_cast<char *>(data), size)) throw Error{Error::invalid};
}

inline std::string readName(std::ifstream &in, std::size_t size) {
    if (!size || size > 512) throw Error{Error::unsafe};
    std::string result(size, '\0');
    read(in, result.data(), size);
    return result;
}

inline std::string assetPath(std::string name) {
    if (name.find_first_of("\\:") != std::string::npos ||
        std::count(name.begin(), name.end(), '/') > 32) throw Error{Error::unsafe};
    for (char &c : name) {
        if (static_cast<unsigned char>(c) < 32) throw Error{Error::unsafe};
        if (c >= 'A' && c <= 'Z') c += 'a' - 'A';
    }
    bool hidden = false;
    for (std::size_t pos = 0; pos < name.size();) {
        auto end = name.find('/', pos);
        auto part = name.substr(pos, end - pos);
        if (part.empty() || part == "." || part == ".." || part.back() == ' ' || part.back() == '.')
            throw Error{Error::unsafe};
        if (part.front() == '.' || part == "__macosx") hidden = true;
        if (end == std::string::npos) break;
        pos = end + 1;
    }
    if (hidden || name.back() == '/') return {};
    auto dot = name.rfind('.');
    if (dot == std::string::npos) return {};
    const auto ext = name.substr(dot);
    if (ext == ".ide" || ext == ".ipl" || ext == ".img" || ext == ".dir" ||
        ext == ".dff" || ext == ".btx" || ext == ".png") return name;
    if (("/" + name).find("/texdb/") != std::string::npos &&
        (ext == ".txt" || ext == ".toc" || ext == ".dat")) return name;
    return {};
}

struct Entry {
    std::string name;
    std::uint16_t flags, method;
    std::uint32_t checksum, packed, size;
    std::uint64_t offset;
};

inline std::vector<Entry> directory(std::ifstream &in, std::uint64_t &total, const Progress &progress) {
    in.seekg(0, std::ios::end);
    const std::streamoff length = in.tellg();
    if (length < 22) throw Error{Error::invalid};
    if (length > 0xffffffffLL) throw Error{Error::unsupported};
    std::vector<Byte> tail(std::min<std::streamoff>(length, 22 + 65535));
    in.seekg(length - static_cast<std::streamoff>(tail.size()));
    read(in, tail.data(), tail.size());
    auto pos = tail.size() - 22;
    while (u32(&tail[pos]) != 0x06054b50 || pos + 22 + u16(&tail[pos + 20]) != tail.size()) {
        if (pos == 0) throw Error{Error::invalid};
        --pos;
    }
    const auto *end = &tail[pos];
    const auto count = u16(end + 10);
    const std::uint64_t start = u32(end + 16);
    if (u32(end + 4) || count != u16(end + 8) || count == 0xffff ||
        start + u32(end + 12) != length - tail.size() + pos) throw Error{Error::unsupported};
    if (count > 8192) throw Error{Error::tooLarge};
    in.seekg(start);
    std::vector<Entry> entries;
    std::unordered_set<std::string> names;
    for (unsigned i = 0; i < count; ++i) {
        if (!progress(0, 0)) throw Error{Error::cancelled};
        std::array<Byte, 46> h{};
        read(in, h.data(), h.size());
        const auto *p = h.data();
        if (u32(p) != 0x02014b50) throw Error{Error::invalid};
        Entry e{readName(in, u16(p + 28)), u16(p + 8), u16(p + 10), u32(p + 16),
                u32(p + 20), u32(p + 24), u32(p + 42)};
        in.seekg(u16(p + 30) + u16(p + 32), std::ios::cur);
        const auto type = u16(p + 40) & 0170000;
        if (type && type != 0100000 && type != 0040000) throw Error{Error::unsafe};
        if (u16(p + 34) || (e.flags & ~0x080e) || (e.method != 0 && e.method != 8) ||
            e.size == 0xffffffff || e.packed == 0xffffffff) throw Error{Error::unsupported};
        const auto path = assetPath(e.name);
        if (path.empty()) continue;
        if ((e.method == 0 && e.size != e.packed) || !names.insert(path).second)
            throw Error{Error::invalid};
        total += e.size;
        if (total > maxSize) throw Error{Error::tooLarge};
        entries.push_back(std::move(e));
    }
    if (in.tellg() != std::streamoff(start + u32(end + 12)) || !total) throw Error{Error::invalid};

    // Validate local headers too. With bit 3 set, sizes and CRC follow the payload.
    std::sort(entries.begin(), entries.end(), [](const auto &a, const auto &b) { return a.offset < b.offset; });
    std::uint64_t previousEnd = 0;
    for (auto &e : entries) {
        if (!progress(0, 0)) throw Error{Error::cancelled};
        if (e.offset < previousEnd || e.offset + 30 > start) throw Error{Error::invalid};
        in.seekg(e.offset);
        std::array<Byte, 30> local{};
        read(in, local.data(), local.size());
        const auto *p = local.data();
        if (u32(p) != 0x04034b50 || u16(p + 6) != e.flags || u16(p + 8) != e.method ||
            readName(in, u16(p + 26)) != e.name) throw Error{Error::invalid};
        if (!(e.flags & 8) && (u32(p + 14) != e.checksum || u32(p + 18) != e.packed ||
                              u32(p + 22) != e.size)) throw Error{Error::invalid};
        e.offset += local.size() + e.name.size() + u16(p + 28);
        e.name = assetPath(e.name);
        previousEnd = e.offset + e.packed;
        if (previousEnd > start) throw Error{Error::invalid};
    }
    return entries;
}

struct Inflater {
    z_stream stream{};
    explicit Inflater(bool compressed) {
        if (compressed && inflateInit2(&stream, -MAX_WBITS) != Z_OK) throw Error{Error::invalid};
    }
    ~Inflater() { if (stream.state) inflateEnd(&stream); }
    Inflater(const Inflater &) = delete;
    Inflater &operator=(const Inflater &) = delete;
};

inline void unpack(std::ifstream &in, const Entry &e, const fs::path &root,
                   std::uint64_t done, std::uint64_t total, const Progress &progress,
                   std::vector<Byte> &input, std::vector<Byte> &output) {
    const auto path = root / fs::u8path(e.name);
    fs::create_directories(path.parent_path());
    if (fs::exists(path)) throw Error{Error::unsafe};
    std::ofstream out(path, std::ios::binary);
    if (!out) throw Error{Error::write};
    in.seekg(e.offset);
    auto remaining = e.packed;
    std::uint64_t written = 0;
    auto crc = crc32(0, Z_NULL, 0);
    Inflater inflater(e.method == 8);
    auto &s = inflater.stream;
    for (;;) {
        if (!progress(done + written, total)) throw Error{Error::cancelled};
        if (!s.avail_in && remaining) {
            s.next_in = input.data();
            s.avail_in = std::min<std::size_t>(remaining, chunk);
            read(in, input.data(), s.avail_in);
            remaining -= s.avail_in;
        }
        bool finished;
        std::size_t n;
        if (e.method == 8) {
            s.next_out = output.data();
            s.avail_out = chunk;
            const auto result = inflate(&s, Z_NO_FLUSH);
            if (result != Z_OK && result != Z_STREAM_END) throw Error{Error::invalid};
            finished = result == Z_STREAM_END;
            n = chunk - s.avail_out;
        } else {
            n = s.avail_in;
            s.avail_in = 0;
            finished = !remaining;
        }
        if (written + n > e.size) throw Error{Error::invalid};
        const auto *data = e.method == 8 ? output.data() : input.data();
        crc = crc32(crc, data, n);
        if (!out.write(reinterpret_cast<const char *>(data), n)) throw Error{Error::write};
        written += n;
        if (finished) break;
    }
    if (s.avail_in || remaining || written != e.size || crc != e.checksum) throw Error{Error::invalid};
    out.close();
    if (!out) throw Error{Error::write};
}
} // namespace detail

inline void extract(const fs::path &archive, const fs::path &destination, const Progress &progress) try {
    std::ifstream in(archive, std::ios::binary);
    if (!in) throw Error{Error::unreadable};
    std::uint64_t total = 0, done = 0;
    auto entries = detail::directory(in, total, progress);
    detail::checkSpace(total, fs::space(destination.parent_path()).available);
    if (!fs::create_directory(destination)) throw Error{Error::unsafe};
    std::vector<detail::Byte> input(detail::chunk), output(detail::chunk);
    for (const auto &e : entries) {
        detail::unpack(in, e, destination, done, total, progress, input, output);
        done += e.size;
    }
    if (!progress(done, total)) throw Error{Error::cancelled};
} catch (const fs::filesystem_error &) {
    throw Error{Error::write};
}
} // namespace bastion::cache
