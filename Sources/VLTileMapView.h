#import <UIKit/UIKit.h>
#import <CoreLocation/CoreLocation.h>

@class VLTileMapView;

@protocol VLTileMapViewDelegate <NSObject>
- (void)tileMapView:(VLTileMapView *)mapView didSelectCoordinate:(CLLocationCoordinate2D)coordinate;
@end

/// 原生高德瓦片地图：不依赖 WKWebView / MapKit，避免 TrollStore 下的白屏问题
@interface VLTileMapView : UIView

@property (nonatomic, assign) CLLocationCoordinate2D coordinate; // GCJ-02 中心点
@property (nonatomic, assign) NSInteger zoom;                    // 默认 14
@property (nonatomic, weak) id<VLTileMapViewDelegate> delegate;

- (void)setCoordinate:(CLLocationCoordinate2D)coordinate zoom:(NSInteger)zoom;
- (void)zoomIn;
- (void)zoomOut;

@end
