#import "VLCoordinate.h"
#import <math.h>

static const double VLEarthA = 6378245.0;
static const double VLEarthEE = 0.00669342162296594323;

static double VLTransformLat(double x, double y) {
    double ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(fabs(x));
    ret += (20.0 * sin(6.0 * x * M_PI) + 20.0 * sin(2.0 * x * M_PI)) * 2.0 / 3.0;
    ret += (20.0 * sin(y * M_PI) + 40.0 * sin(y / 3.0 * M_PI)) * 2.0 / 3.0;
    ret += (160.0 * sin(y / 12.0 * M_PI) + 320.0 * sin(y * M_PI / 30.0)) * 2.0 / 3.0;
    return ret;
}

static double VLTransformLon(double x, double y) {
    double ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(fabs(x));
    ret += (20.0 * sin(6.0 * x * M_PI) + 20.0 * sin(2.0 * x * M_PI)) * 2.0 / 3.0;
    ret += (20.0 * sin(x * M_PI) + 40.0 * sin(x / 3.0 * M_PI)) * 2.0 / 3.0;
    ret += (150.0 * sin(x / 12.0 * M_PI) + 300.0 * sin(x / 30.0 * M_PI)) * 2.0 / 3.0;
    return ret;
}

@implementation VLCoordinate

+ (BOOL)isOutOfChina:(CLLocationCoordinate2D)c {
    return c.longitude < 72.004 || c.longitude > 137.8347 ||
           c.latitude  < 0.8293  || c.latitude  > 55.8271;
}

+ (CLLocationCoordinate2D)wgs84ToGCJ02:(CLLocationCoordinate2D)c {
    if ([self isOutOfChina:c]) return c;
    double dLat = VLTransformLat(c.longitude - 105.0, c.latitude - 35.0);
    double dLon = VLTransformLon(c.longitude - 105.0, c.latitude - 35.0);
    double radLat = c.latitude / 180.0 * M_PI;
    double magic = 1.0 - VLEarthEE * sin(radLat) * sin(radLat);
    double sqrtMagic = sqrt(magic);
    dLat = (dLat * 180.0) / ((VLEarthA * (1.0 - VLEarthEE)) / (magic * sqrtMagic) * M_PI);
    dLon = (dLon * 180.0) / (VLEarthA / sqrtMagic * cos(radLat) * M_PI);
    return CLLocationCoordinate2DMake(c.latitude + dLat, c.longitude + dLon);
}

+ (CLLocationCoordinate2D)gcj02ToWGS84:(CLLocationCoordinate2D)c {
    if ([self isOutOfChina:c]) return c;
    CLLocationCoordinate2D wgs = c;
    for (int i = 0; i < 6; i++) {
        CLLocationCoordinate2D approx = [self wgs84ToGCJ02:wgs];
        wgs.latitude  += c.latitude  - approx.latitude;
        wgs.longitude += c.longitude - approx.longitude;
    }
    return wgs;
}

+ (CLLocationCoordinate2D)bd09ToGCJ02:(CLLocationCoordinate2D)c {
    double x = c.longitude - 0.0065;
    double y = c.latitude  - 0.006;
    double z = sqrt(x * x + y * y) - 0.00002 * sin(y * M_PI * 3000.0 / 180.0);
    double theta = atan2(y, x) - 0.000003 * cos(x * M_PI * 3000.0 / 180.0);
    return CLLocationCoordinate2DMake(z * sin(theta), z * cos(theta));
}

+ (CLLocationCoordinate2D)gcj02ToBD09:(CLLocationCoordinate2D)c {
    double x = c.longitude;
    double y = c.latitude;
    double z = sqrt(x * x + y * y) + 0.00002 * sin(y * M_PI * 3000.0 / 180.0);
    double theta = atan2(y, x) + 0.000003 * cos(x * M_PI * 3000.0 / 180.0);
    return CLLocationCoordinate2DMake(z * sin(theta) + 0.006, z * cos(theta) + 0.0065);
}

+ (CLLocationCoordinate2D)convert:(CLLocationCoordinate2D)c
                       fromSystem:(VLCoordinateSystem)from
                         toSystem:(VLCoordinateSystem)to {
    if (from == to) return c;
    CLLocationCoordinate2D wgs = c;
    switch (from) {
        case VLCoordinateSystemGCJ02: wgs = [self gcj02ToWGS84:c]; break;
        case VLCoordinateSystemBD09:  wgs = [self gcj02ToWGS84:[self bd09ToGCJ02:c]]; break;
        default: break;
    }
    switch (to) {
        case VLCoordinateSystemGCJ02: return [self wgs84ToGCJ02:wgs];
        case VLCoordinateSystemBD09:  return [self gcj02ToBD09:[self wgs84ToGCJ02:wgs]];
        default: return wgs;
    }
}

@end
