#import "VLActionViewController.h"
#import "../Sources/VLConstants.h"
#import "../Sources/VLCoordinate.h"
#import <MapKit/MapKit.h>

@interface VLActionViewController ()
@property (nonatomic, strong) UILabel *resultLabel;
@end

@implementation VLActionViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.preferredContentSize = CGSizeMake(320, 140);

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(20, 30, 280, 80)];
    label.text = @"正在读取地图位置…";
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    [self.view addSubview:label];
    self.resultLabel = label;

    [self parseSharedLocation];
}

- (void)parseSharedLocation {
    NSExtensionItem *input = self.extensionContext.inputItems.firstObject;
    if (!input) {
        [self finishWithMessage:@"未获取到分享内容" success:NO];
        return;
    }

    for (NSItemProvider *provider in input.attachments) {
        if ([provider hasItemConformingToTypeIdentifier:@"com.apple.mapkit.map-item"]) {
            __weak typeof(self) weakSelf = self;
            [provider loadItemForTypeIdentifier:@"com.apple.mapkit.map-item"
                                        options:nil
                              completionHandler:^(MKMapItem *item, NSError *error) {
                CLLocationCoordinate2D c = item.placemark.location.coordinate;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf saveCoordinate:c system:VLCoordinateSystemGCJ02];
                });
            }];
            return;
        }
    }

    for (NSItemProvider *provider in input.attachments) {
        if ([provider hasItemConformingToTypeIdentifier:@"public.url"]) {
            __weak typeof(self) weakSelf = self;
            [provider loadItemForTypeIdentifier:@"public.url"
                                        options:nil
                              completionHandler:^(NSURL *url, NSError *error) {
                CLLocationCoordinate2D c = [weakSelf coordinateFromURL:url];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (CLLocationCoordinate2DIsValid(c)) {
                        [weakSelf saveCoordinate:c system:VLCoordinateSystemGCJ02];
                    } else {
                        [weakSelf finishWithMessage:@"未能从链接中解析坐标，请在 App 内手动选点" success:NO];
                    }
                });
            }];
            return;
        }
        if ([provider hasItemConformingToTypeIdentifier:@"public.plain-text"]) {
            __weak typeof(self) weakSelf = self;
            [provider loadItemForTypeIdentifier:@"public.plain-text"
                                        options:nil
                              completionHandler:^(NSString *text, NSError *error) {
                NSArray *parts = [text componentsSeparatedByString:@","];
                CLLocationCoordinate2D c = CLLocationCoordinate2DMake([parts.firstObject doubleValue],
                                                                       parts.count > 1 ? [parts[1] doubleValue] : 0);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (CLLocationCoordinate2DIsValid(c) && parts.count >= 2) {
                        [weakSelf saveCoordinate:c system:VLCoordinateSystemWGS84];
                    } else {
                        [weakSelf finishWithMessage:@"未能解析文本坐标" success:NO];
                    }
                });
            }];
            return;
        }
    }

    [self finishWithMessage:@"未能读取位置，请在 App 内手动选点" success:NO];
}

- (CLLocationCoordinate2D)coordinateFromURL:(NSURL *)url {
    if (!url) return kCLLocationCoordinate2DInvalid;
    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    NSString *ll = nil;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"ll"]) { ll = item.value; break; }
    }
    if (!ll) {
        NSString *query = components.query ?: @"";
        NSRange r = [query rangeOfString:@"ll="];
        if (r.location != NSNotFound) {
            NSString *tail = [query substringFromIndex:NSMaxRange(r)];
            ll = [tail componentsSeparatedByString:@"&"].firstObject;
        }
    }
    if (!ll) return kCLLocationCoordinate2DInvalid;
    NSArray *pair = [ll componentsSeparatedByString:@","];
    if (pair.count < 2) return kCLLocationCoordinate2DInvalid;
    return CLLocationCoordinate2DMake([pair[0] doubleValue], [pair[1] doubleValue]);
}

- (void)saveCoordinate:(CLLocationCoordinate2D)coordinate system:(VLCoordinateSystem)system {
    NSUserDefaults *group = [[NSUserDefaults alloc] initWithSuiteName:VLAppGroupIdentifier];
    [group setDouble:coordinate.latitude forKey:VLPendingLatitudeKey];
    [group setDouble:coordinate.longitude forKey:VLPendingLongitudeKey];
    [group setInteger:system forKey:VLPendingSystemKey];
    [group setBool:YES forKey:VLPendingApplyKey];
    [group synchronize];

    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)VLApplyNotification,
                                         NULL, NULL, YES);
    [self finishWithMessage:@"已保存目标位置，打开「SpotHere」App 即自动生效" success:YES];
}

- (void)finishWithMessage:(NSString *)message success:(BOOL)success {
    self.resultLabel.text = message;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (success) {
            [self.extensionContext completeRequestReturningItems:nil completionHandler:nil];
        } else {
            NSError *err = [NSError errorWithDomain:@"VLAction" code:1
                                           userInfo:@{NSLocalizedDescriptionKey: message}];
            [self.extensionContext cancelRequestWithError:err];
        }
    });
}

@end
