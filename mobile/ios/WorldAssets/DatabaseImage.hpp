#pragma once
#include "AssetBytes.hpp"

namespace bastion::art {
struct DatabaseImage { unsigned width, height; std::vector<Color> pixels; };

inline Color color565(unsigned v) {
    unsigned r = v >> 11, g = (v >> 5) & 63, b = v & 31;
    return {uint8_t((r << 3) | (r >> 2)), uint8_t((g << 2) | (g >> 4)),
            uint8_t((b << 3) | (b >> 2)), 255};
}

// Decode the full-resolution mip. Lower mip levels follow it in the same record.
inline DatabaseImage databaseImage(const Bytes& bytes) {
    View record{bytes.data(), bytes.size()};
    unsigned format = record.u16(2), w = record.u16(4), h = record.u16(6) & 0x7fff;
    require(w && h && w <= 4096 && h <= 4096, "invalid texture size");
    bool bc1 = format == 0x83f0, bc3 = format == 0x83f3, rgb = format == 0x8363;
    require(bc1 || bc3 || rgb, "unsupported texture format");
    auto payload = record.part(12, record.u32(8));
    auto control = payload.u32(0);
    unsigned block = bc1 ? 8 : bc3 ? 16 : 4;
    unsigned cols = (w + 3) / 4, rows = (h + 3) / 4;
    size_t needed = rgb ? size_t(w)*h*2 : size_t(cols)*rows*block;
    Bytes expanded;
    View raw = payload.part(4, payload.size - 4);
    if (control) {
        expanded.reserve(needed);
        for (size_t at = 0; expanded.size() < needed;) {
            unsigned repeats = 1;
            if (payload.u8(0) == raw.u8(at)) {
                repeats = raw.u8(at+1);
                at += 2;
            }
            auto value = raw.part(at, block);
            at += block;
            require(repeats > 0, "empty texture repeat");
            while (repeats-- && expanded.size() < needed) {
                auto take = std::min<size_t>(block, needed-expanded.size());
                expanded.insert(expanded.end(), value.data, value.data+take);
            }
        }
        raw = {expanded.data(), expanded.size()};
    }
    raw.part(0, needed);
    DatabaseImage image{w,h,std::vector<Color>(size_t(w)*h)};
    if (rgb) {
        for (size_t i=0; i<image.pixels.size(); ++i) image.pixels[i]=color565(raw.u16(2*i));
        return image;
    }
    for (unsigned by=0; by<rows; ++by) for (unsigned bx=0; bx<cols; ++bx) {
        auto tile = raw.part((size_t(by)*cols+bx)*block,block);
        auto colors = tile.part(bc3 ? 8 : 0,8);
        auto a = colors.u16(0), b = colors.u16(2);
        Color palette[4] = {color565(a), color565(b), {0,0,0,255}, {0,0,0,255}};
        for (unsigned k=0; k<3; ++k) {
            unsigned u=palette[0][k], v=palette[1][k];
            if (bc3 || a>b) {
                palette[2][k]=(2*u+v)/3; palette[3][k]=(u+2*v)/3;
            } else {
                palette[2][k]=(u+v)/2; palette[3][3]=0;
            }
        }
        unsigned alpha[8]={255,255};
        uint64_t choices=0;
        if (bc3) {
            alpha[0]=tile.u8(0); alpha[1]=tile.u8(1);
            unsigned steps=alpha[0]>alpha[1] ? 7 : 5;
            for (unsigned i=1;i<steps;++i) alpha[i+1]=((steps-i)*alpha[0]+i*alpha[1])/steps;
            if (steps==5) { alpha[6]=0; alpha[7]=255; }
            for (unsigned i=0;i<6;++i) choices |= uint64_t(tile.u8(2+i)) << (8*i);
        }
        auto indices=colors.u32(4);
        for (unsigned y=0;y<4 && by*4+y<h;++y) for(unsigned x=0;x<4 && bx*4+x<w;++x) {
            unsigned p=y*4+x;
            Color color=palette[(indices >> (2*p)) & 3];
            if (bc3) color[3]=alpha[(choices >> (3*p)) & 7];
            image.pixels[size_t(by*4+y)*w+bx*4+x]=color;
        }
    }
    return image;
}

// In the stock mobile atlases, large regions of clothing are encoded as
// RGB zero. Lambert lighting cannot shade zero reflectance. Ease the darkest
// values toward charcoal only in the garment tiles, before UIImage caching.
inline void shadeDarkClothing(uint8_t* rgba, size_t length, unsigned w, unsigned h,
                              const std::string& dictionary, const std::string& name) {
    if (!rgba || dictionary!=name || w!=128 || h!=256 || length!=128*256*4) return;
    const bool suit=name=="somori";
    if (!suit && name!="wmyro") return;
    const unsigned width=suit ? 64 : 128, height=suit ? 176 : 128;
    for (unsigned y=0;y<height;++y) for (unsigned x=0;x<width;++x) {
        auto* p=rgba+4*(y*w+x);
        unsigned value=std::max({p[0],p[1],p[2]});
        if (p[3]!=255 || value>=64) continue;
        // A common offset preserves channel differences. Fade to zero at 64.
        unsigned lift=(64-value)*3/8;
        for (unsigned i=0;i<3;++i) p[i]=uint8_t(p[i]+lift);
    }
}

inline void shadeDarkClothing(DatabaseImage& image, const std::string& dictionary,
                              const std::string& name) {
    static_assert(sizeof(Color)==4, "Expected packed RGBA");
    shadeDarkClothing(reinterpret_cast<uint8_t*>(image.pixels.data()),
                      image.pixels.size()*sizeof(Color),image.width,image.height,dictionary,name);
}
} // namespace bastion::art
