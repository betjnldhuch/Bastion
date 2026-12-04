#import <Foundation/Foundation.h>
#import <SceneKit/SceneKit.h>

NS_ASSUME_NONNULL_BEGIN
@interface BastionMapRegion : NSObject
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) NSUInteger drawn;
@property(nonatomic, readonly) NSUInteger nearby;
@property(nonatomic, readonly) NSUInteger missingTextures;
@end

@interface BastionMapFiles : NSObject
- (nullable instancetype)initWithDirectory:(NSURL *)directory error:(NSError **)error;
@property(nonatomic, readonly) NSUInteger placementCount;
- (nullable SCNNode *)vehicleWithModelID:(int)modelID NS_SWIFT_NAME(vehicle(modelID:));
- (BastionMapRegion *)regionAtX:(float)x y:(float)y z:(float)z NS_SWIFT_NAME(region(x:y:z:));
@end
NS_ASSUME_NONNULL_END
- (nullable SCNNode *)pedestrianWithModelID:(int)modelID NS_SWIFT_NAME(pedestrian(modelID:));
