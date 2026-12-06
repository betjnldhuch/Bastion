#pragma once

#include <array>
#include <cstdint>
#include <filesystem>
#include <map>
#include <string>
#include <vector>

namespace bastion::art {

using Bytes = std::vector<std::uint8_t>;
using Vec3 = std::array<float, 3>;
using Color = std::array<std::uint8_t, 4>;
using Axes = std::array<float, 12>;  // Right, forward, up and translation in source coordinates.

struct Asset {
    std::filesystem::path file;
    std::uint64_t offset = 0, length = 0;
    Bytes read(std::size_t maximum) const;
};

struct Placement {
    std::string model, dictionary;
    Vec3 position{};
    std::array<float, 4> rotation{};  // IPL quaternion, conjugate of local-to-world.
};

struct ModelDefinition { std::string model, dictionary; };

class Catalog {
public:
    explicit Catalog(const std::filesystem::path& directory);
    std::vector<const Placement*> near(float x, float y, float z, float radius) const;
    const ModelDefinition* vehicle(int id) const;
    const ModelDefinition* pedestrian(int id) const;
    const Asset* model(const std::string& name) const;
    const Asset* texture(const std::string& dictionary, const std::string& name) const;
    std::size_t count() const { return count_; }
private:
    std::map<std::pair<int, int>, std::vector<Placement>> cells_;
    std::map<std::string, Asset> models_, textures_;
    std::map<int, ModelDefinition> vehicles_, pedestrians_;
    std::size_t count_ = 0;
};

struct Material {
    Color color{255, 255, 255, 255};
    std::string texture;
    std::vector<std::uint32_t> indices;
};

struct Mesh {
    std::vector<Vec3> positions, normals;
    std::vector<std::array<float, 2>> uv;
    std::vector<Color> colors;
    std::vector<Material> materials;
};

struct Frame { Axes axes; int parent; std::string name; };
struct Atomic { unsigned frame, mesh; };
struct Model {
    std::vector<Mesh> meshes;
    std::vector<Frame> frames;
    std::vector<Atomic> atomics;
    void prepareVehicle();
    static Model decode(const Bytes& data);
};

} // namespace bastion::art
