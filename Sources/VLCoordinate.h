#import <CoreLocation/CoreLocation.h>

typedef NS_ENUM(NSInteger, VLCoordinateSystem) {
    VLCoordinateSystemWGS84 = 0,
    VLCoordinateSystemGCJ02 = 1,
    VLCoordinateSystemBD09  = 2
};

@interface VLCoordinate : NSObject

+ (BOOL)isOutOfChina:(CLLocationCoordinate2D)coordinate;
+ (CLLocationCoordinate2D)wgs84ToGCJ02:(CLLocationCoordinate2D)coordinate;
+ (CLLocationCoordinate2D)gcj02ToWGS84:(CLLocationCoordinate2D)coordinate;
+ (CLLocationCoordinate2D)bd09ToGCJ02:(CLLocationCoordinate2D)coordinate;
+ (CLLocationCoordinate2D)gcj02ToBD09:(CLLocationCoordinate2D)coordinate;
+ (CLLocationCoordinate2D)convert:(CLLocationCoordinate2D)coordinate
                       fromSystem:(VLCoordinateSystem)from
                         toSystem:(VLCoordinateSystem)to;

@end
