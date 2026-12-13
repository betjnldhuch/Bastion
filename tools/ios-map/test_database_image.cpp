#include "../../mobile/ios/WorldAssets/DatabaseImage.hpp"
#include <iostream>

using namespace bastion::art;

static Bytes record(unsigned format, unsigned width, unsigned height, Bytes payload) {
    Bytes data(12);
    auto field = [&](size_t offset, unsigned value, unsigned size) {
        for (unsigned i=0; i<size; ++i) data[offset+i] = uint8_t(value >> (8*i));
    };
    field(2, format, 2);
    field(4, width, 2);
    field(6, height, 2);
    field(8, unsigned(payload.size()), 4);
    data.insert(data.end(),payload.begin(),payload.end());
    return data;
}

int main() {
    auto bc1 = databaseImage(record(0x83f0, 3, 2, {0,0,0,0, 0,0, 0xff,0xff, 0xe4,0xe4,0,0}));
    require(bc1.width == 3 && bc1.height == 2 && bc1.pixels.size() == 6, "edge block");
    require(bc1.pixels[0] == Color{0,0,0,255} && bc1.pixels[1] == Color{255,255,255,255}
            && bc1.pixels[2] == Color{127,127,127,255}, "BC1 palette");
    auto bc3 = databaseImage(record(0x83f3, 4, 4,
        {0,0,0,0, 0,255,0x3e,0,0,0,0,0, 0,0xf8,0,0,0,0,0,0}));
    require(bc3.pixels[0] == Color{255,0,0,0} && bc3.pixels[1] == Color{255,0,0,255}, "BC3 alpha");
    auto rgb = record(0x8363, 4, 1, {0xaa,0,0,0, 0xaa,2, 0xe0,7,0x1f,0});
    auto pixels = databaseImage(rgb).pixels;
    require(pixels.size()==4 && pixels[0]==Color{0,255,0,255} && pixels[1]==Color{0,0,255,255}
            && pixels[0]==pixels[2] && pixels[1]==pixels[3], "RGB565 repeat");
    rgb.pop_back();
    try { databaseImage(rgb); } catch (const std::runtime_error&) {
        std::cout << "BC1, BC3, RGB565 and truncation checks passed\n";
        return 0;
    }
    return 1;
}
