#include "AssetBytes.hpp"
#include <fstream>
#include <sstream>

namespace bastion::art {
namespace fs = std::filesystem;

Bytes Asset::read(std::size_t maximum) const {
    require(length <= maximum, "asset exceeds budget");
    std::ifstream input(file, std::ios::binary);
    require(bool(input.seekg(static_cast<std::streamoff>(offset))), "unreadable asset");
    Bytes out(static_cast<std::size_t>(length));
    if (length)
        require(bool(input.read(reinterpret_cast<char*>(out.data()), out.size())), "truncated asset");
    return out;
}

namespace {
constexpr int cellSize = 128;
constexpr std::size_t maxTable = 262144 * 32;
struct Definition { std::string model, texture; };
struct Instance { Placement item; int id; };
using Assets = std::map<std::string, Asset>;

int cell(float coord) { return static_cast<int>(std::floor(coord / cellSize)); }

std::string trim(std::string s) {
    auto begin = s.find_first_not_of(" \t\r\n");
    if (begin == std::string::npos) return {};
    return s.substr(begin, s.find_last_not_of(" \t\r\n") - begin + 1);
}

template<class Visit>
void rows(const Bytes& data, Visit visit) {
    std::string section, line;
    std::istringstream input(std::string(data.begin(), std::find(data.begin(), data.end(), 0)));
    while (std::getline(input, line)) {
        auto comment = line.find_first_of("#;");
        line = trim(lower(line.substr(0, comment)));
        if (line.empty()) continue;
        if (line.find_first_of(", \t") == std::string::npos) {
            section = line == "end" ? "" : line;
            continue;
        }
        if (section == "cars" || section == "peds") {
            // Mobile IDEs also use tabs between the model and dictionary.
            std::replace(line.begin(), line.end(), ',', ' ');
            std::istringstream fields(line);
            std::vector<std::string> definition(3);
            if (fields >> definition[0] >> definition[1] >> definition[2]) visit(section, definition);
            continue;
        }
        std::istringstream fields(line);
        std::vector<std::string> row;
        for (std::string field; std::getline(fields, field, ',');) row.push_back(trim(field));
        visit(section, row);
    }
}

bool validPosition(const Vec3& p) {
    return std::all_of(p.begin(), p.end(), [](float v) { return std::abs(v) <= 100000.f; });
}

void keep(std::vector<Instance>& out, Instance item) {
    auto& q = item.item.rotation;
    float length = std::sqrt(q[0]*q[0] + q[1]*q[1] + q[2]*q[2] + q[3]*q[3]);
    if (!validPosition(item.item.position) || !(length > .99f && length < 1.01f)) return;
    for (float& n : q) n /= length;
    require(out.size() < 500000, "too many placements");
    out.push_back(std::move(item));
}

void parseIPL(const Bytes& data, std::vector<Instance>& out) {
    View v{data.data(), data.size()};
    if (data.size() >= 4 && v.name(0,4) == "bnry") {
        auto count = v.u32(4), start = v.u32(28);
        require(start >= 32 && start <= v.size && count <= (v.size-start)/40, "invalid IPL index");
        for (unsigned i = 0; i < count; ++i) {
            auto record = v.part(start + std::size_t(i)*40, 40);
            Instance item{};
            item.item.area = static_cast<std::uint8_t>(record.u32(32) & 255);
            item.id = static_cast<std::int32_t>(record.u32(28));
            for (int j=0; j<3; ++j) item.item.position[j] = record.number(4*j);
            for (int j=0; j<4; ++j) item.item.rotation[j] = record.number(12+4*j);
            keep(out, std::move(item));
        }
    } else {
        rows(data, [&](const auto& section, const auto& row) {
            if (section != "inst" || row.size() != 11) return;
            Instance item{};
            try {
                item.item.area = static_cast<std::uint8_t>(std::stoi(row[2]) & 255);
                item.id = std::stoi(row[0]);
                item.item.model = row[1];
                for (int j=0; j<3; ++j) item.item.position[j] = std::stof(row[3+j]);
                for (int j=0; j<4; ++j) item.item.rotation[j] = std::stof(row[6+j]);
            } catch (const std::invalid_argument&) { return; }
              catch (const std::out_of_range&) { return; }
            keep(out, std::move(item));
        });
    }
}

void indexImage(const Asset& img, const Asset* sidecar, Assets& models, std::vector<Asset>& ipls,
                std::vector<Asset>& ides) {
    if (img.length < 8) return;
    auto header = Asset{img.file,0,8}.read(8);
    View head{header.data(), header.size()};
    bool modern = head.name(0,4) == "VER2";
    if (!modern && !sidecar) return;
    auto bytes = modern ? std::uint64_t(head.u32(4))*32 : sidecar->length;
    if (!bytes || bytes > maxTable || bytes % 32 || (modern && bytes+8 > img.length)) return;
    auto table = modern ? Asset{img.file,8,bytes}.read(maxTable) : sidecar->read(maxTable);
    View v{table.data(),table.size()};
    for (std::size_t i=0; i<table.size(); i+=32) {
        auto name = fs::path(lower(v.name(i+8,24))).filename();
        auto ext = name.extension().string();
        if (ext != ".dff" && ext != ".ipl" && ext != ".ide") continue;
        auto at = std::uint64_t(v.u32(i))*2048;
        unsigned sectors = modern ? v.u16(i+6) : v.u32(i+4);
        if (modern && !sectors) sectors = v.u16(i+4);
        auto length = std::uint64_t(sectors)*2048;
        if (!length || length > 64*1024*1024 || (modern && at < bytes+8) ||
            at > img.length || length > img.length-at) continue;
        Asset asset{img.file,at,length};
        if (ext == ".ipl") ipls.push_back(asset);
        else if (ext == ".ide") ides.push_back(asset);
        else models[name.stem().string()] = asset;
    }
}
void indexWorldTextures(const fs::path& manifest, Assets& textures) {
    auto folder = manifest.parent_path();
    const auto name = manifest.stem().string();
    auto toc = folder/(name+".dxt.toc"), dat = folder/(name+".dxt.dat");
    std::error_code error;
    auto datSize = fs::file_size(dat,error);
    if (error || fs::is_symlink(dat) || fs::is_symlink(toc) ||
        !fs::is_regular_file(dat) || !fs::is_regular_file(toc)) return;
    auto tocSize = fs::file_size(toc,error);
    if (error || tocSize<8 || tocSize%4 || tocSize>1024*1024 || fs::file_size(manifest)>8*1024*1024) return;
    auto bytes=Asset{toc,0,tocSize}.read(1024*1024);
    View table{bytes.data(),bytes.size()};
    if(table.u32(0)!=datSize) return;
    std::ifstream input(manifest);
    std::vector<std::string> names;
    std::map<std::string,std::string> aliases;
    for(std::string line;std::getline(input,line);) {
        if(line.empty() || line[0]!='"') continue;
        auto end=line.find('"',1);
        if(end==std::string::npos || names.size()>=tocSize/4-1) return;
        auto name=lower(line.substr(1,end-1));
        names.push_back(name);
        auto alias=line.find("\"affiliate=",end);
        if(alias!=std::string::npos) {
            auto last=line.find('"',alias+11);
            if(last!=std::string::npos) aliases[name]=lower(line.substr(alias+11,last-alias-11));
        }
    }
    if(names.size()!=tocSize/4-1) return;
    Assets indexed;
    uint64_t next=datSize;
    for(size_t i=names.size();i>0;--i) {
        auto at=table.u32(i*4);
        if(at==0xffffffffu) continue;
        if(at>=next || next-at<16) return;
        indexed.emplace(names[i-1],Asset{dat,at,next-at});
        next=at;
    }
    for(const auto& [name,target]:aliases) {
        auto it=indexed.find(target);
        if(it!=indexed.end()) indexed.emplace(name,it->second);
    }
    for (const auto& [name,asset] : indexed) textures.emplace("texdb/"+name,asset);
}
} // namespace

Catalog::Catalog(const fs::path& root) {
    std::vector<Asset> files, images, ipls, ides;
    Assets sidecars, loose;
    // Keep the existing exterior dictionary first. Supplemental databases
    // supply missing names without overriding installed PNG/BTX artwork.
    const std::array<std::string, 4> names = {"gta3", "gta_int", "txd", "samp"};
    std::map<std::string, std::vector<fs::path>> databases;
    for (const auto& entry : fs::recursive_directory_iterator(root, fs::directory_options::skip_permission_denied)) {
        if (entry.is_symlink() || !entry.is_regular_file()) continue;
        const auto ext = lower(entry.path().extension().string());
        if (ext == ".txt" && entry.path().parent_path().parent_path().filename()=="texdb") {
            const auto group = entry.path().stem().string();
            if (std::find(names.begin(), names.end(), group) != names.end() &&
                entry.path().parent_path().filename()==group && databases[group].size()<4)
                databases[group].push_back(entry.path());
        }
        if (ext == ".img" || ext == ".dir" || ext == ".ipl" || ext == ".ide" ||
            ext == ".dff" || ext == ".png" || ext == ".btx") {
            require(files.size() < 250000, "too many files");
            files.push_back({entry.path(),0,entry.file_size()});
        }
    }
    std::sort(files.begin(),files.end(),[](auto& a,auto& b){ return a.file < b.file; });
    for (const auto& asset : files) {
        auto ext = lower(asset.file.extension().string());
        auto key = lower(asset.file.stem().string());
        if (ext == ".img") images.push_back(asset);
        else if (ext == ".dir") sidecars.emplace(lower(asset.file.string()),asset);
        else if (ext == ".ide") ides.push_back(asset);
        else if (ext == ".ipl") ipls.push_back(asset);
        else if (ext == ".dff") loose[key] = asset;
        else {
            auto folder = lower(asset.file.parent_path().filename().string());
            textures_.emplace(folder + "/" + key, asset);
            if (folder == "tex" || folder == "textures") textures_[key] = asset;
        }
    }
    for (const auto& group : names) {
        auto& paths = databases[group];
        std::sort(paths.begin(),paths.end());
        for (const auto& path : paths) {
            try {
                const auto before = textures_.size();
                indexWorldTextures(path,textures_);
                if (textures_.size() > before) {
                    if (group == "gta3") hasTextureDatabase_ = true;
                    if (group == "gta_int") hasInteriors_ = true;
                    if (group == "txd") hasVehicleTextures_ = true;
                }
            } catch(const std::exception&) { /* Optional mobile database. */ }
        }
    }
    for (const auto& img : images) {
        auto side = sidecars.find(lower(fs::path(img.file).replace_extension(".dir").string()));
        indexImage(img, side == sidecars.end() ? nullptr : &side->second, models_, ipls, ides);
    }
    for (const auto& item : loose) models_[item.first] = item.second;
    std::map<int,Definition> byID;
    std::map<std::string,std::string> byName;
    for (const auto& a : ides) {
        rows(a.read(16*1024*1024), [&](const auto& section, const auto& row) {
            if ((section != "objs" && section != "tobj" && section != "anim" && section != "cars" && section != "peds") || row.size()<3) return;
            int id;
            try { id = std::stoi(row.front()); } catch (const std::logic_error&) { return; }
            if (section == "cars" || section == "peds") {
                auto& definitions = section == "cars" ? vehicles_ : pedestrians_;
                if (!row[1].empty() && models_.count(row[1])) definitions[id] = {row[1],row[2]};
                return;
            }
            byID[id] = {row[1],row[2]};
            byName[row[1]] = row[2];
        });
    }
    std::vector<Instance> instances;
    for (const auto& a : ipls) {
        try { parseIPL(a.read(32*1024*1024),instances); }
        catch (const std::runtime_error&) { if(instances.size()>=500000) throw; }
    }
    for (auto& i : instances) {
        auto& p = i.item;
        if (p.model.empty()) {
            auto it = byID.find(i.id);
            if (it == byID.end()) continue;
            p.model = it->second.model;
        }
        if (p.model.compare(0,3,"lod")==0 || models_.find(p.model)==models_.end()) continue;
        auto dictionary=byName.find(p.model);
        if (dictionary!=byName.end()) p.dictionary=dictionary->second;
        cells_[{cell(p.position[0]),cell(p.position[1])}].push_back(std::move(p));
        ++count_;
    }
    require(count_ > 0, "no placements with matching models");
}

std::vector<const Placement*> Catalog::near(float x, float y, float z, float radius, std::uint8_t interior) const {
    std::vector<const Placement*> result;
    if (!validPosition({x,y,z}) || !(radius>0 && radius<=600)) return result;
    auto distance = [&](const Placement* p) {
        auto dx = p->position[0]-x, dy = p->position[1]-y, dz = p->position[2]-z;
        return dx*dx + dy*dy + dz*dz;
    };
    for (int a=cell(x-radius); a<=cell(x+radius); ++a)
        for (int b=cell(y-radius); b<=cell(y+radius); ++b) {
            auto bucket=cells_.find({a,b});
            if (bucket==cells_.end()) continue;
            for (auto& item:bucket->second) {
                // Shared IPL area 13 includes the station platform and roads in SF.
                // Keep it separate from the server's virtual world / peer selection.
                if (item.area != interior && item.area != 13) continue;
                if (distance(&item)<=radius*radius) result.push_back(&item);
            }
        }
    std::stable_sort(result.begin(),result.end(),[&](auto a,auto b){return distance(a)<distance(b);});
    return result;
}

const ModelDefinition* Catalog::pedestrian(int id) const {
    auto it = pedestrians_.find(id);
    return it == pedestrians_.end() ? nullptr : &it->second;
}

const ModelDefinition* Catalog::vehicle(int id) const {
    auto it = vehicles_.find(id);
    return it == vehicles_.end() ? nullptr : &it->second;
}

const Asset* Catalog::model(const std::string& name) const {
    auto it = models_.find(name);
    return it==models_.end()?nullptr:&it->second;
}
const Asset* Catalog::texture(const std::string& dictionary, const std::string& name) const {
    auto it = textures_.find(dictionary+"/"+name);
    if (it == textures_.end()) it = textures_.find(name);
    return it==textures_.end()?nullptr:&it->second;
}
const Asset* Catalog::databaseTexture(const std::string& dictionary, const std::string& name) const {
    if (auto exact=texture("texdb",name)) return exact;
    // Keep substitutions local to the requesting dictionary. The full
    // mobile interior atlas has the numbered variant of the LS canopy.
    if (dictionary=="canopy" && name=="kb_canopy128") return texture("texdb","kb_canopy128_2");
    if (dictionary=="docklight" && name=="striplights02") return texture("texdb","striplight01_128");
    if (dictionary=="wastebin" && name=="bumpplat64") return texture("texdb","alumplat64");
    return nullptr;
}
} // namespace bastion::art
