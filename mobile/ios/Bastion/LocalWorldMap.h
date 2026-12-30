#import <Foundation/Foundation.h>
#import <SceneKit/SceneKit.h>

NS_ASSUME_NONNULL_BEGIN
@interface BastionMapRegion : NSObject
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) NSUInteger drawn;
@property(nonatomic, readonly) NSUInteger nearby;
@property(nonatomic, readonly) NSUInteger missingTextures;
@property(nonatomic, readonly) NSUInteger reusedModels;
@property(nonatomic, readonly) NSUInteger uniqueModels;
@end

@interface BastionMapFiles : NSObject
+ (BOOL)unpackArchive:(NSURL *)archive toDirectory:(NSURL *)directory
             progress:(NSProgress *)progress error:(NSError **)error
    NS_SWIFT_NAME(unpack(_:to:progress:));
- (nullable instancetype)initWithDirectory:(NSURL *)directory error:(NSError **)error;
@property(nonatomic, readonly) NSUInteger placementCount;
@property(nonatomic, readonly) NSUInteger pedestrianCount;
@property(nonatomic, readonly) NSUInteger vehicleCount;
@property(nonatomic, readonly) BOOL hasTextureDatabase;
@property(nonatomic, readonly) BOOL hasInteriorTextures;
@property(nonatomic, readonly) BOOL hasVehicleTextures;
- (nullable SCNNode *)pedestrianWithModelID:(int)modelID NS_SWIFT_NAME(pedestrian(modelID:));
- (nullable SCNNode *)vehicleWithModelID:(int)modelID NS_SWIFT_NAME(vehicle(modelID:));
- (BastionMapRegion *)regionAtX:(float)x y:(float)y z:(float)z interior:(uint8_t)interior
    NS_SWIFT_NAME(region(x:y:z:interior:));
@end
NS_ASSUME_NONNULL_END
