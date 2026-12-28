#import "VLLocationBridge.h"
#import <dlfcn.h>

/// 苹果私有类 CLSimulationManager（CoreLocation.framework）的运行时协议
@protocol VLSimulationManagerRuntime <NSObject>
@property (nonatomic, assign) uint8_t locationDeliveryBehavior;
@property (nonatomic, assign) uint8_t locationRepeatBehavior;
@property (nonatomic, assign) double locationInterval;
- (void)clearSimulatedLocations;
- (void)appendSimulatedLocation:(CLLocation *)location;
- (void)startLocationSimulation;
- (void)stopLocationSimulation;
- (void)flush;
@end

typedef CFTypeRef _Nullable (*VLSecTaskCreateFn)(CFAllocatorRef _Nullable);
typedef CFTypeRef _Nullable (*VLSecTaskCopyEntitlementFn)(CFTypeRef, CFStringRef, CFErrorRef _Nullable * _Nullable);

@implementation VLLocationBridge {
    id<VLSimulationManagerRuntime> _manager;
}

+ (instancetype)sharedBridge {
    static VLLocationBridge *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

+ (BOOL)isRuntimeClassAvailable {
    return NSClassFromString(@"CLSimulationManager") != nil;
}

+ (BOOL)hasSimulationEntitlement {
    VLSecTaskCreateFn createFn = (VLSecTaskCreateFn)dlsym(RTLD_DEFAULT, "SecTaskCreateFromSelf");
    VLSecTaskCopyEntitlementFn copyFn = (VLSecTaskCopyEntitlementFn)dlsym(RTLD_DEFAULT, "SecTaskCopyValueForEntitlement");
    if (!createFn || !copyFn) {
        return [self isRuntimeClassAvailable];
    }
    CFTypeRef task = createFn(kCFAllocatorDefault);
    if (!task) return NO;
    CFTypeRef value = copyFn(task, CFSTR("com.apple.locationd.simulation"), NULL);
    BOOL granted = (value != NULL &&
                    CFGetTypeID(value) == CFBooleanGetTypeID() &&
                    CFBooleanGetValue((CFBooleanRef)value));
    if (value) CFRelease(value);
    CFRelease(task);
    return granted;
}

- (BOOL)applyLocation:(CLLocation *)location error:(NSError **)error {
    @synchronized (self) {
        Class cls = NSClassFromString(@"CLSimulationManager");
        if (!cls) {
            if (error) *error = [NSError errorWithDomain:@"VLLocationBridge"
                                                    code:1001
                                                userInfo:@{NSLocalizedDescriptionKey: @"当前系统未找到 CLSimulationManager"}];
            return NO;
        }
        if (![self.class hasSimulationEntitlement]) {
            if (error) *error = [NSError errorWithDomain:@"VLLocationBridge"
                                                    code:1002
                                                userInfo:@{NSLocalizedDescriptionKey: @"缺少 com.apple.locationd.simulation 权限，请用 TrollStore / TrollStore Lite 安装"}];
            return NO;
        }

        if (!_manager) {
            _manager = (id<VLSimulationManagerRuntime>)[[cls alloc] init];
        }
        if (!_manager || ![_manager respondsToSelector:@selector(appendSimulatedLocation:)]) {
            _manager = nil;
            if (error) *error = [NSError errorWithDomain:@"VLLocationBridge"
                                                    code:1003
                                                userInfo:@{NSLocalizedDescriptionKey: @"CLSimulationManager 初始化失败"}];
            return NO;
        }

        // 0 = 立即投递；1 = 保持最后位置。注意 iOS 17 的 locationd 不接受 behavior=2
        if ([_manager respondsToSelector:@selector(setLocationDeliveryBehavior:)]) _manager.locationDeliveryBehavior = 0;
        if ([_manager respondsToSelector:@selector(setLocationRepeatBehavior:)])   _manager.locationRepeatBehavior = 1;
        if ([_manager respondsToSelector:@selector(setLocationInterval:)])         _manager.locationInterval = 1.0;

        if (!_simulationActive) {
            // 仅在首次启动时清空并开启；后续更新坐标直接 append，避免真实 GPS 瞬时闪回
            if ([_manager respondsToSelector:@selector(clearSimulatedLocations)]) [_manager clearSimulatedLocations];
            [_manager appendSimulatedLocation:location];
            if ([_manager respondsToSelector:@selector(startLocationSimulation)]) [_manager startLocationSimulation];
            _simulationActive = YES;
        } else {
            [_manager appendSimulatedLocation:location];
        }
        if ([_manager respondsToSelector:@selector(flush)]) [_manager flush];
        return YES;
    }
}

- (void)stopSimulation {
    @synchronized (self) {
        if (_manager) {
            if ([_manager respondsToSelector:@selector(stopLocationSimulation)]) [_manager stopLocationSimulation];
            if ([_manager respondsToSelector:@selector(clearSimulatedLocations)]) [_manager clearSimulatedLocations];
            if ([_manager respondsToSelector:@selector(flush)]) [_manager flush];
            _manager = nil;
        }
        _simulationActive = NO;
    }
}

@end
