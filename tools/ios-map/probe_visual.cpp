#include "../../mobile/ios/WorldAssets/WorldAssets.hpp"
#include <algorithm>
#include <cstdlib>
#include <iostream>
#include <set>

using namespace bastion::art;

int main(int argc, char** argv) {
    if (argc != 6) {
        std::cerr << "usage: probe directory x y z street-texture-directory\n";
        return 2;
    }
    try {
        Catalog catalog(argv[1]);
        auto nearby=catalog.near(std::stof(argv[2]),std::stof(argv[3]),std::stof(argv[4]),150);
        std::set<std::string> bundled, materials, matched;
        for (auto& f:std::filesystem::directory_iterator(argv[5])) {
            auto n=f.path().stem().string();
            std::transform(n.begin(),n.end(),n.begin(),[](unsigned char c){return char(std::tolower(c));});
            bundled.insert(n);
        }
        std::map<std::string,bool> decoded;
        std::size_t placed=0, triangles=0;
        for (auto* p:nearby) {
            auto key=p->model+"/"+p->dictionary;
            auto [entry,fresh]=decoded.emplace(key,false);
            if(fresh) {
                try {
                    const auto model=Model::decode(catalog.model(p->model)->read(24*1024*1024));
                    std::size_t count=0;
                    for(auto& a:model.atomics) for(auto& mat:model.meshes.at(a.mesh).materials) {
                        count+=mat.indices.size()/3;
                        if(mat.indices.empty() || mat.texture.empty()) continue;
                        const auto texture=p->dictionary+"/"+mat.texture;
                        materials.insert(texture);
                        if(bundled.count(mat.texture) || catalog.texture(p->dictionary,mat.texture))
                            matched.insert(texture);
                    }
                    entry->second=count>0;
                    triangles+=count;
                } catch(const std::exception&) {}
            }
            if(entry->second) ++placed;
        }
        std::cout << "VISUAL area_placements=" << nearby.size() << " decoded_placements=" << placed
            << " triangles_in_models=" << triangles << " textured_materials=" << materials.size()
            << " resolved_materials=" << matched.size() << "\n";
        return placed && triangles && !matched.empty() ? 0 : 1;
    } catch (const std::exception&) {
        std::cerr << "Could not read the selected game map.\n";
        return 1;
    }
}
