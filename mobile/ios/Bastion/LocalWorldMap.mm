#import "LocalWorldMap.h"
#import <UIKit/UIKit.h>
#import <ImageIO/ImageIO.h>
#import <zlib.h>
#include "../WorldAssets/DatabaseImage.hpp"
#include "../WorldAssets/CacheArchive.hpp"
#include <algorithm>
#include <cmath>
#include <memory>
#include <set>

using namespace bastion::art;

// These roots are never attached to a scene. Only their clones receive
// placement transforms. Geometry and materials remain shared and read-only.
@interface BastionStaticModel : NSObject {
@public
    SCNNode *prototype;
    NSUInteger vertices;
    std::set<std::string> missing;
}
@end
@implementation BastionStaticModel
@end

@interface BastionMapRegion ()
@property(nonatomic, copy) NSDictionary<NSString*,BastionStaticModel*> *models;
@property(nonatomic, readwrite) NSUInteger reusedModels;
@end

@implementation BastionMapRegion
- (NSUInteger)uniqueModels { return _models.count; }
- (instancetype)initWithNode:(SCNNode *)node drawn:(NSUInteger)drawn nearby:(NSUInteger)nearby
             missingTextures:(NSUInteger)missing {
    if ((self = [super init])) {
        _node = node; _drawn = drawn; _nearby = nearby; _missingTextures = missing;
    }
    return self;
}
@end

namespace {
NSData *copied(const void *p, size_t length) { return [NSData dataWithBytes:p length:length]; }

SCNGeometrySource *source(NSData *data, SCNGeometrySourceSemantic semantic, NSUInteger count,
                          NSInteger components) {
    return [SCNGeometrySource geometrySourceWithData:data semantic:semantic vectorCount:count
                                     floatComponents:YES componentsPerVector:components
                                   bytesPerComponent:sizeof(float) dataOffset:0 dataStride:components*sizeof(float)];
}

UIImage *androidTexture(const Bytes& data, const std::string& dictionary, const std::string& name) {
    if (data.size()<16 || memcmp(data.data(),"BTX1",4)!=0) return nil;
    uint32_t fields[3];
    memcpy(fields,data.data()+4,sizeof(fields));
    auto w=fields[0], h=fields[1];
    if (!w || !h || w>2048 || h>2048 || fields[2]!=data.size()-16) return nil;
    uLongf length=size_t(w)*h*4;
    NSMutableData *rgba=[NSMutableData dataWithLength:length];
    if (uncompress(static_cast<Bytef*>(rgba.mutableBytes),&length,data.data()+16,fields[2])!=Z_OK ||
        length!=rgba.length) return nil;
    // The full Peace cache supplies BTX overrides ahead of the DXT database.
    shadeDarkClothing(static_cast<uint8_t*>(rgba.mutableBytes),rgba.length,w,h,dictionary,name);
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)rgba);
    CGImageRef image=CGImageCreate(w,h,8,32,size_t(w)*4,space,
        kCGImageAlphaLast | kCGBitmapByteOrder32Big,provider,nullptr,true,kCGRenderingIntentDefault);
    UIImage *result=image?[UIImage imageWithCGImage:image]:nil;
    if(image) CGImageRelease(image);
    CGDataProviderRelease(provider);
    CGColorSpaceRelease(space);
    return result;
}

UIImage *thumbnail(CGImageSourceRef src) {
    if (!src) return nil;
    NSDictionary *options=@{(id)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                            (id)kCGImageSourceThumbnailMaxPixelSize:@512,
                            (id)kCGImageSourceShouldCacheImmediately:@YES};
    CGImageRef cg=CGImageSourceCreateThumbnailAtIndex(src,0,(__bridge CFDictionaryRef)options);
    UIImage *image=cg?[UIImage imageWithCGImage:cg]:nil;
    if(cg) CGImageRelease(cg);
    CFRelease(src);
    return image;
}

std::vector<Vec3> surfaceNormals(const Mesh& mesh, const std::vector<Vec3>& vertices) {
    if (&vertices==&mesh.positions && mesh.normals.size()==mesh.positions.size()) return mesh.normals;
    std::vector<Vec3> normals(mesh.positions.size(),Vec3{});
    for (const auto& m : mesh.materials) for (size_t t=0;t<m.indices.size();t+=3) {
        auto ia=m.indices[t], ib=m.indices[t+1], ic=m.indices[t+2];
        const auto &a=vertices[ia], &b=vertices[ib], &c=vertices[ic];
        simd_float3 u={b[0]-a[0],b[1]-a[1],b[2]-a[2]}, v={c[0]-a[0],c[1]-a[1],c[2]-a[2]};
        auto n=simd_cross(u,v);
        for(auto i : {ia,ib,ic}) for(int k=0;k<3;++k) normals[i][k]+=n[k];
    }
    for (auto& n:normals) {
        float magnitude=std::hypot(n[0],n[1],n[2]);
        if (magnitude>0 && std::isfinite(magnitude)) for(float& v:n) v/=magnitude;
        else n={0,0,1};
    }
    return normals;
}

simd_float4x4 frameMatrix(const Axes& axes) {
    auto m=matrix_identity_float4x4;
    for(int col=0;col<4;++col)
        for(int row=0;row<3;++row) m.columns[col][row]=axes[col*3+row];
    return m;
}
} // namespace

@implementation BastionMapFiles {
    std::unique_ptr<Catalog> _catalog;
    // LocalMapReader serializes builds. The loaded region owns the models,
    // so leaving the game also releases the cache, even with the index open.
    __weak BastionMapRegion *_previousRegion;
    NSDictionary<NSString*,NSURL*> *_streetTextures;
    NSCache<NSString*,UIImage*> *_images;
    NSURL *_directory;
    BOOL _holdsAccess;
}

+ (BOOL)unpackArchive:(NSURL *)archive toDirectory:(NSURL *)directory
             progress:(NSProgress *)progress error:(NSError **)error {
    using Error = bastion::cache::Error;
    NSInteger writeError = 0;
    NSString *message = @"Не удалось установить карту. Проверь свободное место и доступ к ZIP.";
    try {
        const char *input = archive.fileSystemRepresentation;
        const char *output = directory.fileSystemRepresentation;
        if (!input || !output) throw Error{Error::unreadable};
        bastion::cache::extract(input, output, [progress](std::uint64_t done, std::uint64_t total) {
            if (progress.cancelled) return false;
            if (total && progress.totalUnitCount != (int64_t)total)
                progress.totalUnitCount = (int64_t)total;
            if (total && (done == total || (int64_t)done - progress.completedUnitCount >= 1024 * 1024))
                progress.completedUnitCount = (int64_t)done;
            return true;
        });
        return YES;
    } catch (const Error &failure) {
        switch (failure.code) {
            case Error::unreadable: message = @"Скачай ZIP на iPhone и выбери его повторно."; break;
            case Error::invalid: message = @"ZIP повреждён или не содержит файлов карты."; break;
            case Error::unsupported: message = @"Нужен обычный ZIP без пароля и разделения на части."; break;
            case Error::unsafe: message = @"В ZIP есть недопустимые пути или ссылки."; break;
            case Error::tooLarge: message = @"В ZIP больше 8192 файлов или объём карты превышает 2 ГиБ."; break;
            case Error::noSpace:
                writeError = NSFileWriteOutOfSpaceError;
                message = [NSString stringWithFormat:@"Не хватает места. Для установки нужно %llu МиБ.",
                           (unsigned long long)((failure.bytesNeeded + 1048575) / 1048576)];
                break;
            case Error::write: writeError = NSFileWriteUnknownError; break;
            case Error::cancelled: message = @"Установка отменена."; break;
        }
    } catch (const std::exception &) {
        // Keep C++ exceptions inside the bridge.
    }
    if (error) *error = [NSError errorWithDomain:(writeError ? NSCocoaErrorDomain : @"Bastion.Cache")
        code:(writeError ? writeError : 1)
        userInfo:@{NSLocalizedDescriptionKey:message}];
    return NO;
}

- (nullable instancetype)initWithDirectory:(NSURL *)directory error:(NSError **)error {
    if ((self=[super init])) {
        _directory=directory;
        _holdsAccess=[directory startAccessingSecurityScopedResource];
        try {
            _catalog=std::make_unique<Catalog>(directory.fileSystemRepresentation);
        } catch (const std::exception&) {
            if (error) *error=[NSError errorWithDomain:@"Bastion.Map" code:1
                userInfo:@{NSLocalizedDescriptionKey:@"Не удалось открыть карту. Выбери распакованную папку игры с файлами IDE, IPL и моделями DFF или IMG."}];
            return nil;
        }
        NSMutableDictionary *textures=[NSMutableDictionary dictionary];
        for(NSURL *url in [NSBundle.mainBundle URLsForResourcesWithExtension:@"png" subdirectory:@"src"])
            textures[url.URLByDeletingPathExtension.lastPathComponent.lowercaseString]=url;
        _streetTextures=textures.copy;
        _images=[NSCache new];
        _images.totalCostLimit=32*1024*1024;
    }
    return self;
}

- (void)dealloc {
    if (_holdsAccess) [_directory stopAccessingSecurityScopedResource];
}

- (NSUInteger)placementCount { return _catalog->count(); }
- (NSUInteger)pedestrianCount { return _catalog->pedestrianCount(); }
- (NSUInteger)vehicleCount { return _catalog->vehicleCount(); }
- (BOOL)hasTextureDatabase { return _catalog->hasTextureDatabase(); }
- (BOOL)hasInteriorTextures { return _catalog->hasInteriors(); }
- (BOOL)hasVehicleTextures { return _catalog->hasVehicleTextures(); }

- (UIImage *)texture:(const std::string&)name dictionary:(const std::string&)dictionary {
    NSString *key=[NSString stringWithUTF8String:name.c_str()];
    if (!key.length) return nil;
    NSString *group=[NSString stringWithUTF8String:dictionary.c_str()] ?: @"";
    NSString *cacheKey=[NSString stringWithFormat:@"%@/%@",group,key];
    UIImage *image=[_images objectForKey:cacheKey];
    if (image) return image;
    // The operator's installed overrides win over the bundled Bastion street artwork.
    if(auto asset=_catalog->texture(dictionary,name)) {
        auto bytes=asset->read(16*1024*1024);
        if(bytes.size()>=4 && !memcmp(bytes.data(),"BTX1",4)) image=androidTexture(bytes,dictionary,name);
        else if(!bytes.empty()) {
            NSData *data=copied(bytes.data(),bytes.size());
            image=thumbnail(CGImageSourceCreateWithData((__bridge CFDataRef)data,nullptr));
        }
    }
    if (!image && _streetTextures[key])
        image=thumbnail(CGImageSourceCreateWithURL((__bridge CFURLRef)_streetTextures[key],nullptr));
    if (!image) {
        if (auto asset=_catalog->databaseTexture(dictionary,name); asset && asset->file.extension()==".dat") {
            try {
                auto pixels=databaseImage(asset->read(32*1024*1024));
                shadeDarkClothing(pixels,dictionary,name);
                NSData *rgba=copied(pixels.pixels.data(),pixels.pixels.size()*sizeof(Color));
                CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)rgba);
                CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                CGImageRef cg=CGImageCreate(pixels.width,pixels.height,8,32,pixels.width*4,space,
                    kCGImageAlphaLast | kCGBitmapByteOrder32Big,provider,nullptr,true,kCGRenderingIntentDefault);
                if(cg) { image=[UIImage imageWithCGImage:cg]; CGImageRelease(cg); }
                CGColorSpaceRelease(space);
                CGDataProviderRelease(provider);
            } catch(const std::runtime_error&) { /* Use the material color for an unreadable record. */ }
        }
    }
    if (image) [_images setObject:image forKey:cacheKey cost:CGImageGetWidth(image.CGImage)*CGImageGetHeight(image.CGImage)*4];
    return image;
}

- (SCNGeometry *)geometry:(const Mesh&)mesh dictionary:(const std::string&)dictionary
                   missing:(std::set<std::string>&)missing {
    const auto count=mesh.positions.size();
    auto normals=surfaceNormals(mesh,mesh.positions);
    NSMutableArray *sources=[NSMutableArray arrayWithObjects:
        source(copied(mesh.positions.data(),count*sizeof(Vec3)),SCNGeometrySourceSemanticVertex,count,3),
        source(copied(normals.data(),count*sizeof(Vec3)),SCNGeometrySourceSemanticNormal,count,3),nil];
    if (mesh.uv.size()==count) {
        // SceneKit samples these UIImage atlases from the same top row as DFF.
        // Preserve repeated UVs outside the unit interval as well.
        const auto& uv=mesh.uv;
        [sources addObject:source(copied(uv.data(),count*sizeof(uv[0])),SCNGeometrySourceSemanticTexcoord,count,2)];
    }
    if (mesh.colors.size()==count) {
        std::vector<float> colors;
        colors.reserve(4*count);
        for(auto& color:mesh.colors) for(auto channel:color) colors.push_back(channel/255.f);
        [sources addObject:source(copied(colors.data(),colors.size()*sizeof(float)),SCNGeometrySourceSemanticColor,count,4)];
    }
    NSMutableArray *elements=[NSMutableArray array], *materials=[NSMutableArray array];
    for(const auto& part:mesh.materials) {
        if(part.indices.empty()) continue;
        auto& i=part.indices;
        [elements addObject:[SCNGeometryElement geometryElementWithData:copied(i.data(),i.size()*sizeof(i[0]))
            primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:i.size()/3 bytesPerIndex:sizeof(i[0])]];
        auto m=[SCNMaterial material];
        if(part.paintSlot==1) m.name=@"paint.primary";
        if(part.paintSlot==2) m.name=@"paint.secondary";
        m.lightingModelName=SCNLightingModelLambert;
        auto c=part.color;
        UIColor *tint=[UIColor colorWithRed:c[0]/255.f green:c[1]/255.f blue:c[2]/255.f alpha:1];
        UIImage *image=nil;
        if(!part.texture.empty()) {
            image=[self texture:part.texture dictionary:dictionary];
            if(!image) {
                missing.insert(dictionary+"/"+part.texture);
                // Older caches omit the shared vehicle atlas. Avoid white tyres and trim.
                if(part.texture=="vehicletyres128" || part.texture=="vehiclesteering128")
                    tint=[UIColor colorWithWhite:0.14 alpha:1];
                else if(part.texture=="vehiclegeneric256" || part.texture=="vehicledash32")
                    tint=[UIColor colorWithWhite:0.39 alpha:1];
            }
        }
        if(image) {
            m.diffuse.contents=image;
            m.multiply.contents=tint;
            m.diffuse.wrapS=SCNWrapModeRepeat;
            m.diffuse.wrapT=SCNWrapModeRepeat;
            m.diffuse.mipFilter=SCNFilterModeLinear;
        } else m.diffuse.contents=tint;
        m.transparency=c[3]/255.f;
        [materials addObject:m];
    }
    auto geometry=[SCNGeometry geometryWithSources:sources elements:elements];
    geometry.materials=materials;
    return geometry;
}

- (SCNNode *)prototype:(const Model&)model dictionary:(const std::string&)dictionary
                missing:(std::set<std::string>&)missing {
    auto root=[SCNNode node];
    NSMutableArray<SCNNode*> *frames=[NSMutableArray array];
    for(const auto& frame:model.frames) {
        auto node=[SCNNode node];
        node.simdTransform=frameMatrix(frame.axes);
        SCNNode *parent=frame.parent<0?root:frames[NSUInteger(frame.parent)];
        [parent addChildNode:node];
        [frames addObject:node];
    }
    NSMutableDictionary<NSNumber*,SCNGeometry*> *meshes=[NSMutableDictionary dictionary];
    for(const auto& atomic:model.atomics) {
        NSNumber *key=@(atomic.mesh);
        if(!meshes[key]) meshes[key]=[self geometry:model.meshes[atomic.mesh] dictionary:dictionary missing:missing];
        auto part=[SCNNode nodeWithGeometry:meshes[key]];
        const auto& mesh=model.meshes[atomic.mesh];
        if (!mesh.walkPoses.empty()) {
            NSMutableArray<SCNGeometry*> *targets=[NSMutableArray array];
            NSMutableArray<SCNGeometryElement*> *elements=[NSMutableArray array];
            for(NSInteger j=0;j<part.geometry.geometryElementCount;++j)
                [elements addObject:[part.geometry geometryElementAtIndex:j]];
            for(const auto& points:mesh.walkPoses) {
                auto normals=surfaceNormals(mesh,points);
                auto n=points.size();
                auto vertices=source(copied(points.data(),n*sizeof(Vec3)),SCNGeometrySourceSemanticVertex,n,3);
                auto lighting=source(copied(normals.data(),n*sizeof(Vec3)),SCNGeometrySourceSemanticNormal,n,3);
                [targets addObject:[SCNGeometry geometryWithSources:@[vertices,lighting] elements:elements]];
            }
            part.name=@"stride";
            part.morpher=[[SCNMorpher alloc] init];
            part.morpher.targets=targets;
            part.morpher.calculationMode=SCNMorpherCalculationModeNormalized;
        }
        [frames[atomic.frame] addChildNode:part];
    }
    return root;
}

- (SCNNode *)nodeForDefinition:(const ModelDefinition *)definition vehicle:(BOOL)vehicle {
    if (!definition) return nil;
    try {
        const auto* asset = _catalog->model(definition->model);
        if (!asset) return nil;
        auto model = Model::decode(asset->read(24*1024*1024),!vehicle);
        std::set<std::string> missing;
        if (vehicle) model.prepareVehicle();
        else model.preparePedestrian();
        auto node = [self prototype:model dictionary:definition->dictionary missing:missing];
        node.eulerAngles = SCNVector3Make(-M_PI_2,0,0);
        return node;
    } catch (const std::exception&) { return nil; }
}

- (SCNNode *)vehicleWithModelID:(int)modelID {
    return [self nodeForDefinition:_catalog->vehicle(modelID) vehicle:YES];
}

- (SCNNode *)pedestrianWithModelID:(int)modelID {
    return [self nodeForDefinition:_catalog->pedestrian(modelID) vehicle:NO];
}

- (BastionMapRegion *)regionAtX:(float)x y:(float)y z:(float)z interior:(uint8_t)interior {
    auto objects=_catalog->near(x,y,z,240,interior);
    auto root=[SCNNode node];
    root.eulerAngles=SCNVector3Make(-M_PI_2,0,0);
    NSDictionary<NSString*,BastionStaticModel*> *previous=_previousRegion.models;
    NSMutableDictionary<NSString*,BastionStaticModel*> *prototypes=[NSMutableDictionary dictionary];
    std::set<std::string> skipped, missing;
    NSUInteger drawn=0, vertices=0, reused=0;
    for(const auto* placement:objects) { @autoreleasepool {
        if(drawn>=1000) break;
        auto& p=*placement;
        auto materialKey=p.model+"/"+p.dictionary;
        NSString *key=[NSString stringWithUTF8String:materialKey.c_str()];
        if(!key || skipped.count(materialKey)) continue;
        BastionStaticModel *entry=prototypes[key];
        if(!entry) {
            if(vertices>=600000) continue;
            entry=previous[key];
            if(entry) {
                // Charge the same vertex budget, in the same near-first
                // order, even when the previous cell already decoded it.
                if(entry->vertices>600000-vertices) { skipped.insert(materialKey); continue; }
                ++reused;
            } else {
                try {
                    auto asset=_catalog->model(p.model);
                    if(!asset) continue;
                    auto model=Model::decode(asset->read(24*1024*1024));
                    std::size_t cost=0;
                    for(const auto& mesh:model.meshes) cost+=mesh.positions.size();
                    if(cost>600000-vertices) { skipped.insert(materialKey); continue; }
                    entry=[BastionStaticModel new];
                    entry->vertices=cost;
                    entry->prototype=[self prototype:model dictionary:p.dictionary missing:entry->missing];
                } catch(const std::exception&) { skipped.insert(materialKey); continue; }
            }
            missing.insert(entry->missing.begin(),entry->missing.end());
            prototypes[key]=entry;
            vertices+=entry->vertices;
        }
        auto placed=[entry->prototype clone];
        placed.simdPosition=(simd_float3){p.position[0],p.position[1],p.position[2]};
        auto q=p.rotation;
        placed.simdOrientation=simd_quaternion(-q[0],-q[1],-q[2],q[3]);
        [root addChildNode:placed]; ++drawn;
    }}
    auto region=[[BastionMapRegion alloc] initWithNode:root drawn:drawn nearby:objects.size() missingTextures:missing.size()];
    region.models=prototypes;
    region.reusedModels=reused;
    _previousRegion=region;
    return region;
}
@end
