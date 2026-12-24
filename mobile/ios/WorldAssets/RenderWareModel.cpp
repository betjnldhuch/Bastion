#include "AssetBytes.hpp"
#include <limits>
#include <iterator>

namespace bastion::art {
namespace {
struct Chunk { unsigned kind, version; View body; };

std::vector<Chunk> children(View bytes) {
    std::vector<Chunk> out;
    for (std::size_t at=0; at<bytes.size;) {
        require(out.size()<65536, "too many sections");
        auto header = bytes.part(at,12);
        auto body = bytes.part(at+12,header.u32(4));
        out.push_back({header.u32(0),header.u32(8),body});
        at += 12+body.size;
    }
    return out;
}

const Chunk& first(const std::vector<Chunk>& chunks, unsigned kind) {
    auto it = std::find_if(chunks.begin(),chunks.end(),[&](const auto& c){ return c.kind==kind; });
    require(it!=chunks.end(),"missing model section");
    return *it;
}

std::size_t nativeVertexLength(View data, unsigned vertices) {
    const auto attributes = data.u32(0);
    require(attributes > 0 && attributes <= 16, "unsupported native layout");
    const auto descriptors = data.part(4, attributes * 24);
    const auto stride = descriptors.u32(16);
    require(stride > 0 && stride <= 1024, "unknown vertex layout");
    for (unsigned i = 1; i < attributes; ++i)
        require(descriptors.u32(i * 24 + 16) == stride, "mixed native strides");
    return 4 + descriptors.size + std::size_t(vertices) * stride;
}

// Some Android IMG models store complete payloads but misstate the sizes
// of the WDGL data, breakable mesh, and enclosing sections.
std::size_t repairChunk(Bytes& data, View asset, std::size_t at, unsigned parent,
                       unsigned vertexCount = 0) {
    const auto header = asset.part(at, 12);
    const auto kind = header.u32(0);
    const std::size_t declared = header.u32(4);
    const auto body = asset.part(at + 12, std::min(declared, asset.size - (at + 12)));
    std::size_t length = declared;
    if (parent == 3 && vertexCount && kind == 0x510) {
        length = nativeVertexLength(body, vertexCount);
    } else if (parent == 3 && vertexCount && kind == 0x253f2fd && declared == 52) {
        // The Android breakable header stores counts beside legacy pointer slots.
        const auto vertices = body.u32(8), faces = body.u32(24), materials = body.u32(36);
        const auto fullLength = 56ull + 24ull * vertices + 8ull * faces + 76ull * materials;
        require(fullLength <= asset.size - (at + 12), "short breakable mesh");
        length = static_cast<std::size_t>(fullLength);
    } else if ((parent == 0 && kind == 0x10) || (parent == 0x10 && kind == 0x1a) ||
               (parent == 0x1a && kind == 0xf) ||
               (parent == 0xf && kind == 3 && vertexCount)) {
        if (kind == 0xf) {
            require(body.u32(0) == 1 && body.u32(4) >= 16, "missing geometry structure");
            const auto structure = body.part(12, body.u32(4));
            if (structure.u32(0) & 0x01000000) {
                vertexCount = structure.u32(8);
                require(vertexCount > 0 && vertexCount <= 250000, "invalid mesh size");
            }
        }
        std::size_t physical = at + 12;
        for (std::size_t remaining = declared, count = 0; remaining;) {
            require(++count <= 65536 && remaining >= 12, "invalid section table");
            const std::size_t childSize = asset.u32(physical + 4);
            require(childSize <= remaining - 12, "short asset");
            physical += repairChunk(data, asset, physical, kind, vertexCount);
            remaining -= 12 + childSize;
        }
        length = physical - (at + 12);
    }
    asset.part(at + 12, length);
    if (length != declared) {
        require(length <= std::numeric_limits<std::uint32_t>::max(), "model too large");
        for (unsigned i = 0; i < 4; ++i)
            data[at + 4 + i] = static_cast<std::uint8_t>(length >> (8 * i));
    }
    return 12 + length;
}

Material material(View data) {
    auto parts = children(data);
    auto info = first(parts,1).body;
    Material m;
    std::memcpy(m.color.data(),info.part(4,4).data,4);
    for (const auto& c : parts) if (c.kind==6) {
        auto tex = children(c.body);
        auto name = first(tex,2).body;
        m.texture = lower(name.name(0,std::min<std::size_t>(name.size,64)));
        break;
    }
    return m;
}

std::vector<Material> materialList(View data) {
    auto parts = children(data);
    auto info = first(parts,1).body;
    auto count = info.u32(0);
    require(count>0 && count<=2048 && count<=(info.size-4)/4,"invalid material table");
    std::vector<Material> out;
    auto next = parts.begin();
    for (unsigned i=0; i<count; ++i) {
        unsigned index = info.u32(4+i*4);
        if (index!=0xffffffffu) {
            require(index<i,"invalid material alias");
            out.push_back(out[index]);
            continue;
        }
        next = std::find_if(next,parts.end(),[](auto& c){return c.kind==7;});
        require(next!=parts.end(),"missing material");
        out.push_back(material((next++)->body));
    }
    return out;
}

void face(Mesh& m, unsigned slot, unsigned a, unsigned b, unsigned c, unsigned vertices) {
    require(slot<m.materials.size() && a<vertices && b<vertices && c<vertices,"invalid triangle");
    if (a!=b && b!=c && a!=c) {
        auto& dst=m.materials[slot].indices;
        dst.insert(dst.end(),{a,b,c});
    }
}

void indexGroups(Mesh& m, View v, unsigned vertices) {
    auto mode=v.u32(0), count=v.u32(4), total=v.u32(8);
    require(mode<=1 && count>0 && count<=4096 && total<=1500000,"invalid index groups");
    auto headers=12u+count*8u;
    require(v.size>=headers && total>0,"empty index groups");
    auto bytes=v.size-headers;
    require(bytes==std::size_t(total)*2 || bytes==std::size_t(total)*4,"invalid native index width");
    auto width=bytes/total;
    std::size_t at=12, used=0;
    for (unsigned i=0; i<count; ++i) {
        unsigned n=v.u32(at), slot=v.u32(at+4);
        at+=8;
        require(n<=total-used && slot<m.materials.size() && (mode==1 || n%3==0),"bad index group");
        View indices=v.part(at,n*width);
        unsigned a=0,b=0;
        for (unsigned j=0; j<n; ++j) {
            unsigned c = width==2 ? indices.u16(j*width) : indices.u32(j*width);
            require(c<vertices,"vertex out of range");
            if (mode==1 && j>=2) face(m,slot,j%2==0?a:b,j%2==0?b:a,c,vertices);
            if (mode==0 && j%3==2) face(m,slot,a,b,c,vertices);
            a=b; b=c;
        }
        used+=n; at+=n*width;
    }
    require(used==total && at==v.size,"incomplete index groups");
}

std::vector<Vec3> vectors(View bytes, unsigned count) {
    bytes.part(0,std::size_t(count)*12);
    std::vector<Vec3> result;
    result.reserve(count);
    for (unsigned i=0; i<count; ++i)
        result.push_back({bytes.number(12*i),bytes.number(12*i+4),bytes.number(12*i+8)});
    return result;
}

void nativeVertices(Mesh& m, View bytes, unsigned vertices) {
    unsigned attributes=bytes.u32(0);
    require(attributes>0 && attributes<=16,"unsupported native layout");
    auto base=4+attributes*24;
    for (unsigned i=0; i<attributes; ++i) {
        auto d=bytes.part(4+i*24,24);
        auto id=d.u32(0), type=d.u32(4), normalize=d.u32(8), dims=d.u32(12);
        auto stride=d.u32(16), offset=d.u32(20);
        if (id>3) continue;  // Skin weights and second colour set are not static world attributes.
        require(type<=4 && dims>0 && dims<=4 && stride>0 && stride<=1024,"unknown vertex layout");
        unsigned width=type==0?4:(type<3?1:2);
        require(offset<=stride && dims*width<=stride-offset,"attribute exceeds stride");
        bytes.part(std::size_t(base)+offset,(std::size_t(vertices)-1)*stride+dims*width);
        auto component=[&](std::size_t pos) -> float {
            if (type==0) return bytes.number(pos);
            if (type==1) {
                auto n=static_cast<std::int8_t>(bytes.u8(pos));
                return normalize ? std::max(-1.f,n/127.f) : n;
            }
            if (type==2) { auto n=bytes.u8(pos); return normalize ? n/255.f : float(n); }
            if (type==3) {
                auto n=static_cast<std::int16_t>(bytes.u16(pos));
                return normalize ? std::max(-1.f,n/32767.f) : n;
            }
            auto n=bytes.u16(pos); return normalize ? n/65535.f : float(n);
        };
        bool tex=id==1, color=id==3;
        require(dims >= (tex?2u:3u),"short vertex attribute");
        if ((id==0&&!m.positions.empty()) || (id==1&&!m.uv.empty()) ||
            (id==2&&!m.normals.empty()) || (id==3&&!m.colors.empty())) continue;
        for (unsigned j=0;j<vertices;++j) {
            auto pos=std::size_t(base)+offset+std::size_t(j)*stride;
            float values[4]={0,0,0,1};
            for (unsigned k=0;k<dims;++k) values[k]=component(pos+k*width);
            if (tex) {
                // Float UVs already use texture units. Packed shorts use 9 fractional bits.
                const float scale = (type == 3 && !normalize) ? 1.f / 512.f : 1.f;
                m.uv.push_back({values[0] * scale, values[1] * scale});
            }
            else if (color) {
                Color rgba{255,255,255,255};
                for (unsigned k=0;k<dims;++k) {
                    float v=values[k];
                    if (normalize || type==0) v*=255;
                    rgba[k]=static_cast<std::uint8_t>(std::clamp(v,0.f,255.f));
                }
                m.colors.push_back(rgba);
            } else {
                auto& dest=id==0 ? m.positions : m.normals;
                dest.push_back({values[0],values[1],values[2]});
            }
        }
    }
    require(m.positions.size()==vertices,"missing native positions");
}

// The standard pedestrian rig uses local X for height and Y for forward.
// Bake eight poses once per model. The renderer interpolates by travelled distance.
std::vector<std::vector<Vec3>> walkCycle(const std::vector<Vec3>& points, View skin, View layout) {
    const auto count=points.size();
    const bool native=layout.size!=0;
    const auto start=native ? 20u : 4+skin.u8(1)+20*count;
    if(native) {
        require(skin.u32(0)==1 && skin.u32(12)==2 && skin.u32(16)==32,"unsupported skin");
        require(layout.u32(0)==5 && layout.u32(76)==4 && layout.u32(100)==5,"missing skin attributes");
    } else require(skin.u8(0)==32 && skin.u8(2)==4,"unsupported skin");
    auto matrices=skin.part(start,32*64);
    std::array<Vec3,32> joint{};
    for(unsigned b=0;b<32;++b) {
        auto mat=matrices.part(64*b,64);
        for(unsigned j=0;j<3;++j) {
            for(unsigned k=0;k<3;++k)
                joint[b][j]-=mat.number(16*j+4*k)*mat.number(48+4*k);
            require(std::abs(joint[b][j])<2,"invalid joint");
        }
    }
    const bool zUp=joint[24][2]-joint[26][2]>.5f;
    auto toPose=[&](Vec3 v) { return zUp ? Vec3{v[2],v[0],v[1]} : v; };
    for(auto& j:joint) j=toPose(j);
    float floor=2;
    for(auto v:points) floor=std::min(floor,toPose(v)[0]);
    const auto width=native && layout.u32(80)==4 ? 2u : 1u;
    const auto stride=24+4*width;
    if(native) require((layout.u32(80)==2 || layout.u32(80)==4) && layout.u32(92)==stride &&
                       layout.u32(96)==20 && layout.u32(104)==2 && layout.u32(116)==stride &&
                       layout.u32(120)==stride-4,"unsupported weight layout");
    struct Influence { unsigned bone; float weight; };
    std::vector<std::array<Influence,4>> influences(count);
    for(std::size_t i=0;i<count;++i) {
        float sum=0;
        for(unsigned k=0;k<4;++k) {
            auto pos=124+i*stride;
            unsigned bone=native ? layout.u8(pos+stride-4+k) : skin.u8(4+skin.u8(1)+4*i+k);
            float weight=native ? (width==2 ? layout.u16(pos+20+2*k)/65535.f : layout.u8(pos+20+k)/255.f)
                                : skin.number(4+skin.u8(1)+4*count+16*i+4*k);
            require(bone<32 && weight>=0 && weight<=1,"invalid bone influence");
            influences[i][k]={bone,weight};
            sum+=weight;
        }
        require(sum>.95f && sum<1.05f,"invalid weight sum");
        for(auto& item:influences[i]) item.weight/=sum;
    }
    struct Pose {
        float c=1,s=0,x=0,y=0;
        Vec3 apply(Vec3 v) const { return {c*v[0]-s*v[1]+x,s*v[0]+c*v[1]+y,v[2]}; }
    };
    std::vector<std::vector<Vec3>> poses(17);
    // Eight matching phases per gait. SceneKit can blend them without
    // changing which foot supports the body during acceleration.
    // The last target bends both knees for the confirmed seat transition.
    for(unsigned frame=0;frame<17;++frame) {
        const bool boarding=frame==16;
        const bool running=frame>=8 && !boarding;
        const float phase=(frame%8)*0.7853981634f;
        const float swing=boarding ? 0.f : std::cos(phase);
        std::array<Pose,32> pose{};
        for(auto& p:pose) p.x=boarding ? -.185f : running ? -.10f-.032f*swing*swing : -.022f-.052f*swing*swing;
        auto rotate=[&](unsigned b,unsigned parent,float angle) {
            auto target=pose[parent].apply(joint[b]);
            Pose p{std::cos(angle),std::sin(angle)};
            auto origin=p.apply(joint[b]);
            p.x=target[0]-origin[0]; p.y=target[1]-origin[1];
            pose[b]=p;
        };
        for(unsigned side=0;side<2;++side) {
            unsigned hip=24+4*side,knee=hip+1,foot=hip+2,arm=10+6*side;
            float sign=side ? -1.f : 1.f;
            float lift=boarding ? 0.f : std::max(0.f,-sign*std::sin(phase));
            auto length=[&](unsigned j) {
                float d=std::hypot(joint[j][0]-joint[j+1][0],joint[j][1]-joint[j+1][1]);
                require(d>.18f && d<.75f,"invalid leg");
                return d;
            };
            auto angle=[&](unsigned j) {
                return std::atan2(joint[j+1][1]-joint[j][1],joint[j][0]-joint[j+1][0]);
            };
            // Two-link inverse kinematics. Keep the stance ankle level,
            // flex the other knee and swing the opposite arm forward.
            float a=length(hip),b=length(knee);
            float down=joint[hip][0]+pose[1].x-joint[foot][0]-(running ? .255f : .115f)*lift;
            require(down>.25f,"invalid leg axis");
            // During ground contact move the ankle back at the speed of
            // the actor. Return through the air on a curved path. The run
            // covers 2 m per cycle, with flight at the two extreme poses.
            const unsigned tick=(frame+4*side)%8;
            const float contact=(2.f-float(tick))*(running ? .25f : .155f);
            const float reach=running ? .425f : .31f;
            float forward=boarding ? .095f : tick<=4
                ? std::clamp(contact,-reach,reach) : reach*sign*swing;
            float d=std::clamp(std::hypot(down,forward),std::abs(a-b)+.001f,a+b);
            float theta=std::atan2(forward,down);
            auto bend=[&](float l,float r) {
                return std::acos(std::clamp((l*l+d*d-r*r)/(2*l*d),-1.f,1.f));
            };
            rotate(hip,1,angle(hip)-theta-bend(a,b));
            rotate(knee,hip,angle(knee)-theta+bend(b,a));
            rotate(foot,knee,(running ? .52f : .18f)*lift);
            pose[foot+1]=pose[foot];
            const float elbow=boarding ? .78f : running ? .87f : .24f;
            // Some bind poses start with raised hands. Determine the swing
            // direction from the wrist height after bending the elbow.
            const float dx=joint[arm+2][0]-joint[arm+1][0];
            const float dy=joint[arm+2][1]-joint[arm+1][1];
            const float wrist=joint[arm+1][0]-joint[arm][0]+dx*std::cos(elbow)+dy*std::sin(elbow);
            float shoulder=boarding ? -.23f : (running ? .52f : .30f)*sign*swing*(wrist>0 ? -1.f : 1.f);
            rotate(arm,arm-1,shoulder);
            rotate(arm+1,arm,shoulder-elbow);
            for(unsigned j=2;j<=4;++j) pose[arm+j]=pose[arm+1];
        }
        auto& result=poses[frame];
        result.resize(count);
        for(std::size_t i=0;i<count;++i) for(auto influence:influences[i]) {
            auto p=pose[influence.bone].apply(toPose(points[i]));
            for(unsigned j=0;j<3;++j) result[i][j]+=influence.weight*p[j];
        }
        float bottom=2;
        for(auto v:result) bottom=std::min(bottom,v[0]);
        require(std::abs(bottom-floor)<.20f,"unexpected step height");
        for(auto& v:result) {
            // A brief flight between contacts in the running cycle.
            v[0]+=floor-bottom+(running ? .045f*std::pow(swing, 8.f) : 0.f);
            if(zUp) v={v[1],v[2],v[0]};
        }
    }
    return poses;
}

Mesh decodeGeometry(View obj, bool walking) {
    auto parts=children(obj);
    auto structure=first(parts,1);
    auto v=structure.body;
    unsigned flags=v.u32(0), triangles=v.u32(4), count=v.u32(8), morphs=v.u32(12);
    require(count>0 && count<=250000 && triangles<=500000 && morphs>0 && morphs<=128,"invalid mesh size");
    Mesh m;
    m.materials=materialList(first(parts,8).body);
    std::vector<Chunk> ext;
    for (const auto& p:parts) if(p.kind==3) ext=children(p.body);
    if (flags & 0x01000000) {
        nativeVertices(m,first(ext,0x510).body,count);
        indexGroups(m,first(ext,0x50e).body,count);
    } else {
        unsigned version=structure.version;
        unsigned rw=(version & 0xffff0000u) ? (((version>>14)&0x3ff00)+0x30000)|((version>>16)&63) : version<<8;
        std::size_t at=16+(rw<0x34000?12:0);
        if (flags&8) {
            auto data=v.part(at,std::size_t(count)*4);
            m.colors.resize(count); std::memcpy(m.colors.data(),data.data,data.size);
            at+=data.size;
        }
        unsigned sets=(flags>>16)&255;
        if (!sets) sets=(flags&128)?2:((flags&4)?1:0);
        require(sets<=8,"too many UV sets");
        if (sets) {
            auto uv=v.part(at,std::size_t(count)*8*sets);
            m.uv.reserve(count);
            for (unsigned i=0;i<count;++i) m.uv.push_back({uv.number(i*8),uv.number(i*8+4)});
            at+=uv.size;
        }
        auto faces=v.part(at,std::size_t(triangles)*8);
        at+=faces.size;
        for (unsigned i=0;i<triangles;++i) {
            auto p=faces.part(i*8,8);
            face(m,p.u16(4),p.u16(2),p.u16(0),p.u16(6),count);
        }
        if (!triangles) indexGroups(m,first(ext,0x50e).body,count);
        auto morph=v.part(at,24);
        require(morph.u32(16)!=0,"missing morph positions");
        at+=24;
        m.positions=vectors(v.part(at,std::size_t(count)*12),count);
        at+=std::size_t(count)*12;
        if(morph.u32(20)) m.normals=vectors(v.part(at,std::size_t(count)*12),count);
    }
    if (walking && count<=16000) {
        try {
            const bool native = flags & 0x01000000;
            auto skin=first(ext,0x116).body;
            auto layout=native ? first(ext,0x510).body : View{nullptr,0};
            m.walkPoses=walkCycle(m.positions,skin,layout);
        } catch (const std::runtime_error&) {
            // An unsupported rig must not hide an otherwise valid player.
        }
    }
    return m;
}
// The mobile station plaza has an open boundary directly under the spawn.
// Match this export's rim before extending its pavement. Other revisions,
// including ones that already have a floor, must retain their own topology.
void restoreStationPavement(Model& model) {
    if (model.frames.empty() || model.frames.front().name!="btoland2_las" ||
        model.meshes.size()!=1) return;
    auto& mesh=model.meshes.front();
    if (mesh.positions.size()!=1665 || mesh.colors.size()!=1665 || mesh.uv.size()!=1665 ||
        !mesh.normals.empty() || !mesh.walkPoses.empty()) return;
    auto material=std::find_if(mesh.materials.begin(),mesh.materials.end(),
        [](const Material& m){return m.texture=="lasunion994" && m.indices.size()==273;});
    if (material==mesh.materials.end()) return;
    struct Corner { unsigned index; float x,y; };
    constexpr Corner rim[]={
        {1500,-10.3515f,18.9216f}, {1505,-5.3700f,18.9216f},
        {1543,-5.3700f,18.0192f}, {1637,5.7922f,1.2445f},
        {1576,5.6354f,-24.4984f}, {1573,5.6354f,-27.3695f},
        {1517,-9.9522f,-27.3695f}, {1657,-10.3515f,-5.2035f}
    };
    for (auto corner:rim) {
        auto p=mesh.positions[corner.index];
        if (std::abs(p[0]-corner.x)>.001f || std::abs(p[1]-corner.y)>.001f ||
            std::abs(p[2]+13.5603f)>.001f) return;
    }
    // A narrow triangle already covers the strip between the straight
    // and kinked west edges. Re-triangulate it with the plaza once.
    auto& indices=material->indices;
    auto strip=indices.size();
    for (size_t i=0;i+2<indices.size();i+=3) {
        if (indices[i]==1657 && indices[i+1]==1517 && indices[i+2]==1503) {
            strip=i;
            break;
        }
    }
    if (strip==indices.size()) return;
    // Each bordering face has its own UV island. Copy its phase at the
    // shared corner, unwrapping whole tiles across the entrance.
    struct Tile { unsigned vertex; int u,v; };
    constexpr Tile tiles[]={
        {1502,0,0}, {1505,5,7}, {1543,0,6}, {1637,0,6},
        {1576,-5,9}, {1573,-10,10}, {1518,-7,6}, {1656,0,0}
    };
    static_assert(std::size(tiles)==std::size(rim));
    for (size_t i=0;i<std::size(rim);++i) {
        auto p=mesh.positions[tiles[i].vertex], q=mesh.positions[rim[i].index];
        for (int k=0;k<3;++k) if (std::abs(p[k]-q[k])>.001f) return;
    }
    indices.erase(indices.begin()+strip,indices.begin()+strip+3);
    auto base=static_cast<unsigned>(mesh.positions.size());
    for (size_t i=0;i<std::size(rim);++i) {
        auto p=mesh.positions[rim[i].index];
        auto color=mesh.colors[rim[i].index];
        auto uv=mesh.uv[tiles[i].vertex];
        mesh.positions.push_back(p);
        mesh.colors.push_back(color);
        mesh.uv.push_back({uv[0]+tiles[i].u,uv[1]+tiles[i].v});
    }
    constexpr unsigned floor[]={0,2,1, 0,3,2, 0,7,3, 7,4,3, 7,6,4, 6,5,4};
    for (auto i:floor) material->indices.push_back(base+i);
}

Model decodeModel(const Bytes& data, bool walking) {
    View all{data.data(),data.size()};
    require(all.size>=12,"empty DFF");
    Model m;
    // IMG entries are sector padded. Only inspect the declared clump contents.
    std::size_t at=0;
    while (all.size-at>=12 && all.u32(at)!=0x10) {
        auto section=all.part(at+12,all.u32(at+4));
        at+=12+section.size;
    }
    require(all.size-at>=12 && all.u32(at)==0x10,"missing clump");
    auto parts=children(all.part(at+12,all.u32(at+4)));
    auto frameSections = children(first(parts,0xe).body);
    auto frameData = first(frameSections,1).body;
    unsigned n=frameData.u32(0);
    require(n>0 && n<=8192 && n<=(frameData.size-4)/56,"invalid frame count");
    for (unsigned i=0;i<n;++i) {
        auto f=frameData.part(4+i*56,56);
        Frame frame{};
        for (unsigned j=0;j<12;++j) frame.axes[j]=f.number(j*4);
        frame.parent=static_cast<std::int32_t>(f.u32(48));
        require(frame.parent>=-1 && frame.parent<static_cast<int>(i),"invalid frame hierarchy");
        m.frames.push_back(frame);
    }
    unsigned frameIndex = 0;
    bool standardRig=false;
    for (const auto& section : frameSections) if (section.kind == 3) {
        if (frameIndex == n) break;
        for (const auto& plugin : children(section.body)) {
            if (walking && plugin.kind==0x11e && plugin.body.size==404 && plugin.body.u32(8)==32) {
                constexpr unsigned ids[]={0,1,2,3,4,5,8,6,7,31,32,33,34,35,36,21,22,23,24,25,26,302,301,201,41,42,43,44,51,52,53,54};
                standardRig=true;
                // Spine order differs on some exports. Both spine bones
                // follow the torso, only limb palette indices are required.
                for(unsigned j=9;j<32;++j)
                    if(plugin.body.u32(20+12*j)!=ids[j] || plugin.body.u32(24+12*j)!=j) standardRig=false;
            }
            if (plugin.kind != 0x253f2fe) continue;
            m.frames[frameIndex].name = lower(plugin.body.name(0,std::min<std::size_t>(plugin.body.size,64)));
            break;
        }
        ++frameIndex;
    }
    auto geos=children(first(parts,0x1a).body);
    std::size_t totalVertices=0;
    for (const auto& c:geos) if(c.kind==0xf) {
        require(m.meshes.size()<1024,"too many geometries");
        auto mesh=decodeGeometry(c.body,standardRig && geos.size()==2);
        totalVertices+=mesh.positions.size();
        require(totalVertices<=400000,"model too large");
        m.meshes.push_back(std::move(mesh));
    }
    for (const auto& c:parts) if(c.kind==0x14) {
        auto info=first(children(c.body),1).body;
        auto frame=info.u32(0), geom=info.u32(4);
        require(frame<m.frames.size() && geom<m.meshes.size(),"invalid atomic reference");
        if(info.u32(8)&4) m.atomics.push_back({frame,geom});
    }
    require(!m.atomics.empty(),"no renderable atomics");
    restoreStationPavement(m);
    return m;
}
} // namespace

// The stock wmyro shorts and hair share black texels. The unused top
// margin contains the same opaque black, already shaded by shadeDarkClothing.
// Move only complete shorts triangles. Leave other atlas layouts untouched.
static void separateShortsUV(Mesh& mesh) {
    if (mesh.materials.size()!=1 || mesh.materials[0].texture!="wmyro" ||
        mesh.materials[0].indices.size()!=3543 || mesh.uv.size()!=mesh.positions.size()) return;
    auto shorts = [&](size_t i) {
        const auto& uv=mesh.uv[i];
        return mesh.positions[i][0]<0.1f && uv[0]>=8.f/128 && uv[0]<=18.f/128 &&
               uv[1]>=206.f/256 && uv[1]<=216.f/256;
    };
    const auto& indices=mesh.materials[0].indices;
    size_t triangles=0;
    for (size_t j=0;j<indices.size();j+=3) {
        int count=0;
        for (size_t k=j;k<j+3;++k) {
            const size_t i=indices[k];
            if (i>=mesh.uv.size() || mesh.uv[i][1]<25.f/256) return;
            count+=shorts(i);
        }
        if (count==3) ++triangles;
        else if (count) return;
    }
    if (triangles!=81) return;
    for (auto i:indices) if (shorts(i)) mesh.uv[i][1]-=200.f/256;
}

void Model::preparePedestrian() {
    // Measure the largest visible mesh in clump space. The same skin geometry
    // can be attached at the root or at a rotated pelvis in mobile exports.
    if (atomics.empty()) return;
    const auto& body = *std::max_element(atomics.begin(), atomics.end(), [&](const Atomic& a, const Atomic& b) {
        return meshes[a.mesh].positions.size() < meshes[b.mesh].positions.size();
    });
    separateShortsUV(meshes[body.mesh]);
    const auto& points = meshes[body.mesh].positions;
    if (points.empty()) return;
    Vec3 lo = points.front(), hi = lo;
    for (const auto& p : points) for (int i=0; i<3; ++i) {
        lo[i] = std::min(lo[i],p[i]);
        hi[i] = std::max(hi[i],p[i]);
    }
    Vec3 extent{};
    for (int corner=0; corner<8; ++corner) {
        Vec3 v{};
        for (int i=0; i<3; ++i) v[i] = (corner & (1<<i) ? 1.f : -1.f) * (hi[i]-lo[i]);
        for (int f=int(body.frame); f>=0; f=frames[f].parent) {
            const auto& a = frames[f].axes;
            Vec3 rotated{};
            for (int i=0; i<3; ++i) rotated[i] = a[i]*v[0]+a[3+i]*v[1]+a[6+i]*v[2];
            v = rotated;
        }
        for (int i=0; i<3; ++i) extent[i] = std::max(extent[i],std::abs(v[i]));
    }
    // Convert standing bind poses to +Z up, +Y forward before the common
    // world-to-SceneKit transform. Rotate only roots, keeping child joints local.
    const bool xUp = extent[0] > extent[1];
    const bool rotate = std::max(extent[0],extent[1]) > extent[2];
    for (auto& frame : frames) if (rotate && frame.parent < 0) {
        auto& a = frame.axes;
        for (int i=0; i<12; i+=3) {
            const float x=a[i], y=a[i+1], z=a[i+2];
            a[i]   = xUp ? -z : -x;
            a[i+1] = xUp ?  y :  z;
            a[i+2] = xUp ?  x :  y;
        }
    }

    // The walking sector reports the player origin one metre above ground.
    // Compose the height row through the joint chain, including translations.
    // Offset every root equally so attachments and running lift stay intact.
    std::array<float,4> height{0,0,1,0};
    std::vector<int> chain;
    for (int f=int(body.frame); f>=0; f=frames[f].parent) chain.push_back(f);
    for (auto it=chain.rbegin(); it!=chain.rend(); ++it) {
        const auto& a=frames[*it].axes;
        const auto row=height;
        for (int j=0; j<4; ++j)
            height[j]=row[0]*a[j*3]+row[1]*a[j*3+1]+row[2]*a[j*3+2];
        height[3]+=row[3];
    }
    float bottom=std::numeric_limits<float>::infinity();
    for (const auto& p:points)
        bottom=std::min(bottom,height[0]*p[0]+height[1]*p[1]+height[2]*p[2]+height[3]);
    const float shift=-1.f-bottom;
    if (std::abs(shift)>0.00001f && std::abs(shift)<=0.25f)
        for (auto& frame:frames) if (frame.parent<0) frame.axes[11]+=shift;
}

void Model::prepareVehicle() {
    // Keep slot identity and an opaque RGB fallback for older servers.
    for (auto& mesh : meshes) for (auto& part : mesh.materials) {
        auto& c = part.color;
        const auto rgb = (unsigned(c[0]) << 16) | (unsigned(c[1]) << 8) | c[2];
        if (part.texture == "vehiclelights128" &&
            (rgb == 0x00ffc8 || rgb == 0xb9ff00 || rgb == 0xffaf00 || rgb == 0xff3c00)) {
            // These colors select a light, while its visible color is in the atlas.
            c = {255,255,255,c[3]};
        }
        // Peace has only two network colours. Use the same pair for the
        // additional opaque body masks, never for glass or light atlases.
        if (c[3] == 255 && (part.texture.empty() || part.texture == "vehiclegrunge256" ||
                            part.texture == "vehiclegeneric256" || part.texture == "remapcamperbody256")) {
            if (rgb == 0x00ffff) { part.paintSlot=1; c = {42, 77, 111, 255}; }
            if (rgb == 0xff00ff && part.texture.empty()) { part.paintSlot=2; c = {225, 176, 82, 255}; }
        }
        switch (rgb) {
            case 0x3cff00: part.paintSlot=1; c = {42, 77, 111, c[3]}; break;
            case 0xff00af: part.paintSlot=2; c = {225, 176, 82, c[3]}; break;
        }
    }
    std::vector<bool> hidden(frames.size()), occupied(frames.size());
    auto endsWith = [](const std::string& name, const std::string& suffix) {
        return name.size() >= suffix.size() && name.compare(name.size()-suffix.size(),suffix.size(),suffix)==0;
    };
    for (std::size_t i=0; i<frames.size(); ++i) {
        const auto& frame = frames[i];
        hidden[i] = (frame.parent >= 0 && hidden[frame.parent]) ||
                    endsWith(frame.name,"_dam") || endsWith(frame.name,"_vlo");
    }
    auto visible = atomics;
    visible.erase(std::remove_if(visible.begin(),visible.end(),
        [&](const Atomic& a){ return hidden[a.frame]; }),visible.end());
    if (!visible.empty()) atomics.swap(visible);

    // Cars commonly store one wheel under a single mount and reuse it on each axle.
    int wheel = -1;
    std::vector<unsigned> meshesToCopy;
    for (const auto& atomic : atomics) {
        const auto& frame = frames[atomic.frame];
        occupied[atomic.frame] = true;
        if (frame.parent < 0 || frame.name != "wheel") continue;
        if (wheel >= 0 && unsigned(wheel) != atomic.frame) return;
        wheel = int(atomic.frame);
        meshesToCopy.push_back(atomic.mesh);
    }
    if (wheel < 0) return;
    for (std::size_t i=frames.size(); i-- > 0;)
        if (occupied[i] && frames[i].parent >= 0) occupied[frames[i].parent] = true;
    const auto prototype = frames[wheel];
    const auto& mountName = frames[prototype.parent].name;
    if (mountName.size()!=14 || mountName.compare(0,6,"wheel_") || !endsWith(mountName,"_dummy")) return;
    const char side = mountName[6];
    if (side!='r' && side!='l') return;
    for (std::size_t i=0; i<occupied.size(); ++i) {
        const auto& name = frames[i].name;
        if (hidden[i] || occupied[i] || name.size()!=14 || name.compare(0,6,"wheel_") ||
            !endsWith(name,"_dummy") || (name[6]!='r' && name[6]!='l')) continue;
        if (atomics.size() >= 65536 || meshesToCopy.size() > 65536 - atomics.size()) return;
        auto clone = prototype;
        clone.parent = int(i);
        if (name[6]!=side) {
            // Rotate the shared wheel 180 degrees around the mount's vertical axis.
            for (unsigned axis=0; axis<12; axis+=3) {
                clone.axes[axis] *= -1;
                clone.axes[axis+1] *= -1;
            }
        }
        unsigned index = unsigned(frames.size());
        frames.push_back(std::move(clone));
        for (unsigned mesh : meshesToCopy) atomics.push_back({index,mesh});
    }
}

Model Model::decode(const Bytes& data, bool walking) {
    try {
        return decodeModel(data,walking);
    } catch (const std::runtime_error&) {
        if (data.size() < 12) throw;
        const View original{data.data(), data.size()};
        if (original.u32(0) != 0x10) throw;
        auto repaired = data;
        try {
            const View asset{repaired.data(), repaired.size()};
            if (repairChunk(repaired, asset, 0, 0) != 12ull + original.u32(4))
                return decodeModel(repaired,walking);
        } catch (const std::runtime_error&) {
            // Keep the original decoder's diagnostic for models that cannot be repaired.
        }
        throw;
    }
}
} // namespace bastion::art
