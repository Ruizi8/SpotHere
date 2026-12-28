#import <Foundation/Foundation.h>
#import <CoreLocation/CoreLocation.h>

@interface VLLocationBridge : NSObject

@property (nonatomic, assign, readonly) BOOL simulationActive;

/// 检查当前签名是否持有 com.apple.locationd.simulation 私有权限
+ (BOOL)hasSimulationEntitlement;

/// 该类是否存在于当前 iOS 固件
+ (BOOL)isRuntimeClassAvailable;

/// 向系统 locationd 注入模拟坐标（系统级，对所有 App 生效）
- (BOOL)applyLocation:(CLLocation *)location error:(NSError **)error;

/// 停止模拟并恢复真实 GPS
- (void)stopSimulation;

+ (instancetype)sharedBridge;

@end
