#import "AppDelegate.h"
#import "VLMapViewController.h"
#import "VLConstants.h"

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    VLMapViewController *root = [[VLMapViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];
    return YES;
}

- (BOOL)application:(UIApplication *)app openURL:(NSURL *)url options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    // 支持 spothere://apply?lat=xx&lon=xx&sys=1
    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    if ([components.host isEqualToString:@"apply"]) {
        NSMutableDictionary<NSString *, NSString *> *params = [NSMutableDictionary dictionary];
        for (NSURLQueryItem *item in components.queryItems) {
            params[item.name] = item.value;
        }
        NSUserDefaults *group = [[NSUserDefaults alloc] initWithSuiteName:VLAppGroupIdentifier];
        if (params[@"lat"] && params[@"lon"]) {
            [group setDouble:params[@"lat"].doubleValue forKey:VLPendingLatitudeKey];
            [group setDouble:params[@"lon"].doubleValue forKey:VLPendingLongitudeKey];
            [group setInteger:params[@"sys"] ? params[@"sys"].integerValue : 1 forKey:VLPendingSystemKey];
            [group setBool:YES forKey:VLPendingApplyKey];
            [group synchronize];
            [[NSNotificationCenter defaultCenter] postNotificationName:VLApplyNotification object:nil];
        }
        return YES;
    }
    return NO;
}

@end
