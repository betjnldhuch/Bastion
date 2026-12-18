#include "../../mobile/ios/WorldAssets/DatabaseImage.hpp"
#include <algorithm>
#include <cstdlib>
#include <map>
#include <iostream>
#include <set>

using namespace bastion::art;

static std::string envelope(const Bytes& data) {
    if (data.size() < 12) return "short";
    if (data[0] == 0x10 && !data[1] && !data[2] && !data[3]) return "clump";
    if (data[0] == 0x1f && data[1] == 0x8b) return "gzip";
    if ((data[0] & 15) == 8 && (unsigned(data[0]) * 256 + data[1]) % 31 == 0) return "zlib";
    return "other";
}

static bool checkModels() {
    // The local X axis of the mesh becomes Y in the parent and must end up
    // vertical (+Z) before the one common SceneKit conversion.
    Model ped;
    ped.frames = {{{1,0,0, 0,1,0, 0,0,1, 0,0,0},-1,"root"},
                  {{0,1,0, -1,0,0, 0,0,1, 0,0,0},0,"pelvis"}};
    ped.meshes.resize(1);
    ped.meshes[0].positions = {{-1,-0.2f,-0.3f},{1,0.2f,0.3f}};
    ped.atomics = {{1,0}};
    auto joint = ped.frames[1].axes;
    ped.preparePedestrian();
    auto corrected = ped.frames[0].axes;
    if (corrected[5] != 1 || joint != ped.frames[1].axes) return false;
    ped.preparePedestrian();
    if (corrected != ped.frames[0].axes) return false;

    Model car;
    car.meshes.resize(1);
    auto& parts = car.meshes[0].materials;
    parts = {{{60,255,0,240},"paint",{}},{{255,0,175,255},"trim",{}},{{80,80,80,255},"tyre",{}}};
    parts.push_back({{0,255,200,192},"vehiclelights128",{}});
    car.prepareVehicle();
    return parts[0].paintSlot==1 && parts[1].paintSlot==2 &&
           parts[2].paintSlot==0 && parts[3].paintSlot==0 &&
           parts[3].color == Color{255,255,255,192} &&
           parts[0].color == Color{42,77,111,240} && parts[0].texture == "paint" &&
           parts[1].color == Color{225,176,82,255} && parts[2].color == Color{80,80,80,255};
}

int main(int argc, char** argv) {
    if (argc == 2 && std::string(argv[1]) == "--check-models") return checkModels() ? 0 : 1;
    if (argc != 6 && argc != 7) {
        std::cerr << "usage: probe directory x y z street-texture-directory [interior]\n";
        return 2;
    }
    try {
        Catalog catalog(argv[1]);
        const auto interior=argc==7 ? std::stoi(argv[6]) : 0;
        if (interior<0 || interior>255) return 2;
        auto nearby=catalog.near(std::stof(argv[2]),std::stof(argv[3]),std::stof(argv[4]),150,
                                 static_cast<std::uint8_t>(interior));
        std::set<std::string> bundled, materials, matched, substitutes;
        for (auto& f:std::filesystem::directory_iterator(argv[5])) {
            auto n=f.path().stem().string();
            std::transform(n.begin(),n.end(),n.begin(),[](unsigned char c){return char(std::tolower(c));});
            bundled.insert(n);
        }
        std::map<std::string,bool> decoded;
        std::size_t placed=0, triangles=0;
        std::map<std::string,std::size_t> rejections;
        for (auto* p:nearby) {
            auto key=p->model+"/"+p->dictionary;
            auto [entry,fresh]=decoded.emplace(key,false);
            if(fresh) {
                std::string box = "unread";
                try {
                    const auto data = catalog.model(p->model)->read(24 * 1024 * 1024);
                    box = envelope(data);
                    const auto model = Model::decode(data);
                    std::size_t count=0;
                    for(auto& a:model.atomics) for(auto& mat:model.meshes.at(a.mesh).materials) {
                        count+=mat.indices.size()/3;
                        if(mat.indices.empty() || mat.texture.empty()) continue;
                        const auto texture=p->dictionary+"/"+mat.texture;
                        materials.insert(texture);
                        if(bundled.count(mat.texture) || catalog.texture(p->dictionary,mat.texture))
                            matched.insert(texture);
                        else if (!matched.count(texture)) {
                            if (auto asset=catalog.databaseTexture(p->dictionary,mat.texture)) {
                                try {
                                    databaseImage(asset->read(32*1024*1024));
                                    matched.insert(texture);
                                    if(!catalog.texture("texdb",mat.texture)) substitutes.insert(texture);
                                }
                                catch(const std::runtime_error&) { /* Count as unresolved. */ }
                            }
                        }
                    }
                    entry->second=count>0;
                    triangles+=count;
                } catch(const std::runtime_error& error) {
                    // Reader errors are fixed format descriptions. Neither filenames nor vertex data are logged.
                    ++rejections[box + " / " + error.what()];
                }
            }
            if(entry->second) ++placed;
        }
        std::cout << "VISUAL area_placements=" << nearby.size() << " decoded_placements=" << placed
            << " triangles_in_models=" << triangles << " textured_materials=" << materials.size()
            << " resolved_materials=" << matched.size() << " substitutes=" << substitutes.size() << "\n";
        for (const auto& rejection : rejections)
            std::cout << "VISUAL rejected_unique_models=" << rejection.second << " reason=" << rejection.first << "\n";
        return placed && triangles && !matched.empty() ? 0 : 1;
    } catch (const std::exception&) {
        std::cerr << "Could not read the selected game map.\n";
        return 1;
    }
}
