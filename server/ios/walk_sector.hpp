#pragma once
#include "transport.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <fstream>
#include <optional>
#include <vector>

// The immutable local collision grid is generated from the operator's mobile map.
// Empty cells represent a wall, insufficient headroom, or unknown support.
struct WalkSector {
    using Cell = std::array<double,4>;
    double x, y, step;
    int side, world, interior;
    std::vector<std::optional<Cell>> cells;

    static std::optional<WalkSector> load(const char* path) {
        std::ifstream input(path, std::ios::binary | std::ios::ate);
        if (!input || input.tellg() < 0 || input.tellg() > 1024*1024) return {};
        input.seekg(0);
        try {
            const Json j=Json::parse(input);
            WalkSector s{j.at("x"),j.at("y"),j.at("step"),j.at("side"),j.at("world"),j.at("interior"),{}};
            if (j.at("version")!=1 || !std::isfinite(s.x) || !std::isfinite(s.y)
                || !(s.step>=0.1 && s.step<=0.5) || s.side<2 || s.side>128
                || s.world<0 || s.interior<0 || !j.at("cells").is_array()
                || j.at("cells").size()!=size_t(s.side*s.side)) return {};
            for (const auto& value : j.at("cells")) {
                if (value.is_null()) { s.cells.push_back(std::nullopt); continue; }
                if (!value.is_array() || value.size()!=4) return {};
                const auto c=value.get<Cell>();
                for (auto h:c) if (!std::isfinite(h)) return {};
                s.cells.push_back(c);
            }
            return s;
        } catch (const Json::exception&) { return {}; }
    }

    bool intersects(double px,double py,double tx,double ty,double radius=0.28) const {
        return std::max(px,tx)+radius>=x && std::min(px,tx)-radius<x+side*step &&
               std::max(py,ty)+radius>=y && std::min(py,ty)-radius<y+side*step;
    }

    std::optional<float> vehicleHeight(double px,double py,double pz,double tx,double ty) const {
        const double gx=(px-x)/step, gy=(py-y)/step;
        if (!(gx>=0 && gx<side && gy>=0 && gy<side)) return {};
        const auto& cell=cells[int(gy)*side+int(gx)];
        if (!cell) return {};
        const double u=gx-int(gx), v=gy-int(gy);
        const auto& h=*cell;
        const double clearance=pz-((1-v)*((1-u)*h[0]+u*h[1])+v*((1-u)*h[2]+u*h[3]));
        if (!(clearance>=0 && clearance<=2.5)) return {};
        return stepHeight(px,py,pz,tx,ty,2.5,clearance);
    }

    std::optional<float> stepHeight(double px,double py,double pz,double tx,double ty,double radius=0.28,double bodyOffset=1.0) const {
        constexpr double maxRise=0.32;
        // Conservative swept footprint: even a thin obstruction between the
        // endpoints blocks the whole step. Edges and holes are closed.
        double left=(std::min(px,tx)-radius-x)/step, right=(std::max(px,tx)+radius-x)/step;
        double bottom=(std::min(py,ty)-radius-y)/step, top=(std::max(py,ty)+radius-y)/step;
        if (!(left>=0 && bottom>=0 && right<side && top<side && std::isfinite(pz))) return {};
        const double ground=pz-bodyOffset;
        for (int j=int(bottom); j<=int(top); ++j) {
            for (int i=int(left); i<=int(right); ++i) {
                const auto& cell=cells[j*side+i];
                if (!cell) return {};
                for (auto h:*cell) if (std::abs(h-ground)>maxRise) return {};
            }
        }
        const double gx=(tx-x)/step, gy=(ty-y)/step;
        const int i=int(gx), j=int(gy);
        const auto& h=*cells[j*side+i];
        const double u=gx-i, v=gy-j;
        return float(bodyOffset+(1-v)*((1-u)*h[0]+u*h[1])+v*((1-u)*h[2]+u*h[3]));
    }
};
