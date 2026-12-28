#import "VLTileMapView.h"
#import <math.h>
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

static char VLTileViewKeyTag;

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/// 显示尺寸 128pt，直接显示高德 256px 原始瓦片（不做像素重映射，保留原生文字与道路清晰度）
static const double VLTileSize = 128.0;

/// 参照主流瓦片地图引擎：限制最小/最大级别，捏合缩放连续过渡、每次只切换一级瓦片，
/// 放大用父级瓦片裁象限、缩小用子级瓦片 4 合 1 拼合，任意时刻都有底图，不会白屏。
/// z=6 可看到附近几个省乃至大半个中国，z=18 为街道级细节，均在高德 wprd 瓦片有效范围内。
static const NSInteger VLMinAppZoom = 6;
static const NSInteger VLMaxAppZoom = 18;

static NSInteger VLEffectiveZoom(NSInteger zoom) {
    return MAX(VLMinAppZoom, MIN(VLMaxAppZoom, zoom));
}

static CGPoint VLProject(CLLocationCoordinate2D coordinate, NSInteger zoom) {
    double n = pow(2.0, (double)zoom);
    double r = coordinate.latitude * M_PI / 180.0;
    double x = (coordinate.longitude + 180.0) / 360.0 * n;
    double y = (1.0 - log(tan(r) + 1.0 / cos(r)) / M_PI) / 2.0 * n;
    return CGPointMake(x, y);
}

static CLLocationCoordinate2D VLUnproject(CGPoint point, NSInteger zoom) {
    double n = pow(2.0, (double)zoom);
    double lon = point.x / n * 360.0 - 180.0;
    double r = atan(sinh(M_PI * (1.0 - 2.0 * point.y / n)));
    return CLLocationCoordinate2DMake(r * 180.0 / M_PI, lon);
}

static CLLocationCoordinate2D VLClampCoordinate(CLLocationCoordinate2D c) {
    c.latitude = MAX(-85.0511, MIN(85.0511, c.latitude));
    double lon = fmod(c.longitude + 180.0, 360.0);
    if (lon < 0) lon += 360.0;
    c.longitude = lon - 180.0;
    return c;
}

#pragma mark - 中心红钉

@interface VLTilePinView : UIView
@end

@implementation VLTilePinView

- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        self.backgroundColor = [UIColor clearColor];
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) return;
    CGFloat w = CGRectGetWidth(rect), h = CGRectGetHeight(rect);
    CGFloat cx = w / 2.0;
    CGFloat r = w * 0.38;
    CGFloat cy = r + 1.5;
    CGFloat tipY = h - 1.0;
    CGFloat dy = tipY - cy;
    CGFloat shoulder = MIN(3.5, dy * 0.18);

    CGContextSaveGState(ctx);
    CGContextSetShadowWithColor(ctx, CGSizeMake(0, 1.5), 2.5, [UIColor colorWithWhite:0 alpha:0.35].CGColor);
    CGContextSetFillColorWithColor(ctx, [UIColor systemRedColor].CGColor);

    CGContextBeginPath(ctx);
    CGContextAddArc(ctx, cx, cy, r, 0, (float)(M_PI * 2), 0);
    CGContextFillPath(ctx);

    CGContextBeginPath(ctx);
    CGContextMoveToPoint(ctx, cx - r, cy);
    CGContextAddCurveToPoint(ctx, cx - r * 0.95, cy + dy * 0.50, cx - r * 0.38, tipY - shoulder, cx, tipY);
    CGContextAddCurveToPoint(ctx, cx + r * 0.38, tipY - shoulder, cx + r * 0.95, cy + dy * 0.50, cx + r, cy);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    CGContextRestoreGState(ctx);

    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextBeginPath(ctx);
    CGContextAddArc(ctx, cx, cy, r * 0.30, 0, (float)(M_PI * 2), 0);
    CGContextFillPath(ctx);
}

@end

#pragma mark - 原生瓦片地图

@interface VLTileMapView () <UIGestureRecognizerDelegate>
- (void)reloadTiles;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *tileCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImage *> *placeholderCache;
@property (nonatomic, strong) NSMutableDictionary<NSString *, UIImageView *> *tileViewsByKey;
@property (nonatomic, strong) NSMutableSet<NSString *> *inFlight;
@property (nonatomic, strong) NSMutableArray<UIImageView *> *tileViews;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, strong) UIImageView *backdropView;
@property (nonatomic, strong) UIView *tileContainer;
@property (nonatomic, strong) UIView *pinView;
@property (nonatomic, assign) NSInteger backdropZoom;
@property (nonatomic, assign) CLLocationCoordinate2D backdropCenter;
@property (nonatomic, assign) NSInteger lastRenderedZoom;
@property (nonatomic, assign) double displayScale; // 捏合小数级带来的连续缩放倍率
@property (nonatomic, assign) CFTimeInterval lastBackdropFreezeTime;
@property (nonatomic, assign) CGPoint panLastTranslation;
@property (nonatomic, assign) BOOL panDidMove;
@property (nonatomic, assign) BOOL panNeedsRebase;
@property (nonatomic, assign) BOOL pinchActive;
@property (nonatomic, assign) double pinchStartZoom;
@end

@implementation VLTileMapView

- (instancetype)initWithFrame:(CGRect)frame {
    if (self = [super initWithFrame:frame]) {
        _coordinate = kCLLocationCoordinate2DInvalid; // 未拿到实际位置前不渲染任何预设地点
        _zoom = 14;
        _displayScale = 1.0;
        _lastRenderedZoom = -1;
        _tileCache = [NSMutableDictionary dictionary];
        _placeholderCache = [NSMutableDictionary dictionary];
        _tileViewsByKey = [NSMutableDictionary dictionary];
        _inFlight = [NSMutableSet set];
        _tileViews = [NSMutableArray array];

        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration defaultSessionConfiguration];
        cfg.requestCachePolicy = NSURLRequestReturnCacheDataElseLoad;
        cfg.URLCache = [[NSURLCache alloc] initWithMemoryCapacity:64 * 1024 * 1024
                                                     diskCapacity:0
                                                         diskPath:nil];
        cfg.HTTPMaximumConnectionsPerHost = 8;
        cfg.timeoutIntervalForRequest = 8.0;
        _session = [NSURLSession sessionWithConfiguration:cfg];
        // 与高德原生瓦片底色 (252,249,242) 一致：未就绪瓦片也不会露出突兀的灰白方块
        self.backgroundColor = [UIColor colorWithRed:252.0 / 255.0
                                               green:249.0 / 255.0
                                                blue:242.0 / 255.0
                                               alpha:1.0];
        self.clipsToBounds = YES;

        // 图层顺序：过渡底图 → 瓦片容器 → 中心红钉
        _backdropView = [[UIImageView alloc] initWithFrame:CGRectZero];
        _backdropView.contentMode = UIViewContentModeScaleToFill;
        _backdropView.hidden = YES;
        [self insertSubview:_backdropView atIndex:0];

        _tileContainer = [[UIView alloc] initWithFrame:CGRectZero];
        _tileContainer.backgroundColor = [UIColor clearColor];
        [self insertSubview:_tileContainer aboveSubview:_backdropView];

        _pinView = [[VLTilePinView alloc] initWithFrame:CGRectMake(0, 0, 22, 30)];
        _pinView.hidden = YES;
        [self addSubview:_pinView];

        [self setupGestures];
    }
    return self;
}

- (void)setupGestures {
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    pan.delegate = self;
    [self addGestureRecognizer:pan];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
    tap.delegate = self;
    [self addGestureRecognizer:tap];

    UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(handlePinch:)];
    pinch.delegate = self;
    [self addGestureRecognizer:pinch];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.bounds.size;
    CGFloat pinH = CGRectGetHeight(self.pinView.frame);
    self.pinView.center = CGPointMake(size.width / 2.0, size.height / 2.0 - pinH / 2.0 + 1.0);
    self.tileContainer.frame = CGRectMake(0, 0, size.width, size.height);
    [self updateDisplayTransform];
    [self reloadTiles];
}

#pragma mark - 公共接口

- (void)setCoordinate:(CLLocationCoordinate2D)coordinate zoom:(NSInteger)zoom {
    _coordinate = coordinate;
    _pinView.hidden = !CLLocationCoordinate2DIsValid(coordinate);
    _zoom = VLEffectiveZoom(zoom);
    _displayScale = 1.0;
    [self reloadTiles];
}

- (void)zoomIn {
    self.zoom = VLEffectiveZoom(self.zoom + 1);
    self.displayScale = 1.0;
    [self reloadTiles];
}

- (void)zoomOut {
    self.zoom = VLEffectiveZoom(self.zoom - 1);
    self.displayScale = 1.0;
    [self reloadTiles];
}

#pragma mark - 连续缩放与过渡底图

/// 将整数级别瓦片层与冻结底图按同一连续倍率对齐，保证视觉上无跳变
- (void)updateDisplayTransform {
    CGSize size = self.bounds.size;
    if (size.width < 1 || size.height < 1) return;

    self.tileContainer.layer.anchorPoint = CGPointMake(0.5, 0.5);
    self.tileContainer.bounds = CGRectMake(0, 0, size.width, size.height);
    self.tileContainer.center = CGPointMake(size.width / 2.0, size.height / 2.0);
    self.tileContainer.transform = CGAffineTransformMakeScale((CGFloat)self.displayScale, (CGFloat)self.displayScale);

    if (self.backdropView.hidden || !self.backdropView.image) return;
    double s = pow(2.0, (double)(self.zoom - self.backdropZoom)) * self.displayScale;
    if (s < 1.0 / 64.0 || s > 64.0) {
        self.backdropView.hidden = YES;
        return;
    }
    CGPoint b = VLProject(self.backdropCenter, self.backdropZoom);
    CGPoint c = VLProject(self.coordinate, self.backdropZoom);
    double dx = (c.x - b.x) * VLTileSize * s;
    double dy = (c.y - b.y) * VLTileSize * s;
    self.backdropView.layer.anchorPoint = CGPointMake(0.5, 0.5);
    self.backdropView.bounds = CGRectMake(0, 0, size.width, size.height);
    self.backdropView.center = CGPointMake(size.width / 2.0 - dx, size.height / 2.0 - dy);
    self.backdropView.transform = CGAffineTransformMakeScale((CGFloat)s, (CGFloat)s);
}

/// 级别切换前把当前已加载瓦片冻结为底图，缩放过程中始终有画面
/// 连续捏合跨级时节流，并用 1x 渲染，避免每帧全屏截图拖慢手势
- (void)freezeBackdrop {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - self.lastBackdropFreezeTime < 0.25) return;
    CGSize size = self.bounds.size;
    if (size.width < 1 || size.height < 1) return;
    BOOL hasImage = NO;
    for (UIImageView *v in self.tileViews) {
        if (v.image) { hasImage = YES; break; }
    }
    if (!hasImage) return;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = YES;
    fmt.scale = 1.0;
    UIImage *shot = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt]
                     imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull rc) {
        CGContextSetFillColorWithColor(rc.CGContext, self.backgroundColor.CGColor);
        CGContextFillRect(rc.CGContext, CGRectMake(0, 0, size.width, size.height));
        for (UIImageView *v in self.tileViews) {
            if (!v.image) continue;
            [v.image drawInRect:v.frame];
        }
    }];
    if (!shot) return;
    self.backdropView.image = shot;
    self.backdropView.hidden = NO;
    self.backdropZoom = MAX(VLMinAppZoom, self.lastRenderedZoom);
    self.backdropCenter = self.coordinate;
    self.lastBackdropFreezeTime = now;
}

/// 当前视野瓦片都有画面后撤掉过渡底图（含占位图，避免失败瓦片让底图一直不撤）
- (void)checkBackdropDone {
    if (self.backdropView.hidden) return;
    CGRect bounds = self.bounds;
    if (bounds.size.width < 1 || bounds.size.height < 1) return;
    for (UIImageView *view in self.tileViews) {
        if (!CGRectIntersectsRect(view.frame, bounds)) continue;
        if (!view.image) return;
    }
    self.backdropView.hidden = YES;
    self.backdropView.image = nil;
}

#pragma mark - 瓦片渲染与双向占位

/// 放大占位：从已缓存的低级别瓦片裁出对应象限
- (UIImage *)cropFromParentTileX:(NSInteger)x y:(NSInteger)y z:(NSInteger)z {
    for (NSInteger pz = z - 1; pz >= MAX(VLMinAppZoom, z - 6); pz--) {
        NSInteger shift = z - pz;
        NSInteger px = x >> shift;
        NSInteger py = y >> shift;
        NSString *pkey = [NSString stringWithFormat:@"%ld/%ld/%ld", (long)pz, (long)px, (long)py];
        UIImage *parent = self.tileCache[pkey];
        if (!parent) continue;
        CGImageRef cg = parent.CGImage;
        if (!cg) continue;
        NSInteger div = 1 << shift;
        NSInteger qx = x - (px << shift);
        NSInteger qy = y - (py << shift);
        CGFloat subW = CGImageGetWidth(cg) / (CGFloat)div;
        CGFloat subH = CGImageGetHeight(cg) / (CGFloat)div;
        CGRect rect = CGRectMake(qx * subW, qy * subH, subW, subH);
        CGImageRef part = CGImageCreateWithImageInRect(cg, rect);
        if (!part) continue;
        UIImage *result = [UIImage imageWithCGImage:part];
        CGImageRelease(part);
        return result;
    }
    return nil;
}

/// 缩小占位：把已缓存的下一级 4 块瓦片拼合成当前瓦片（逐级缩小必定命中）
- (UIImage *)composeFromChildrenTileX:(NSInteger)x y:(NSInteger)y z:(NSInteger)z {
    NSInteger cz = z + 1;
    NSInteger maxIndex = (NSInteger)pow(2.0, (double)cz) - 1;
    NSInteger cx = x * 2, cy = y * 2;
    if (cx < 0 || cy < 0 || cx + 1 > maxIndex || cy + 1 > maxIndex) return nil;
    NSMutableArray<UIImage *> *parts = [NSMutableArray arrayWithCapacity:4];
    for (NSInteger j = 0; j < 2; j++) {
        for (NSInteger i = 0; i < 2; i++) {
            NSString *key = [NSString stringWithFormat:@"%ld/%ld/%ld", (long)cz, (long)(cx + i), (long)(cy + j)];
            UIImage *img = self.tileCache[key];
            if (!img) return nil;
            [parts addObject:img];
        }
    }
    CGSize size = CGSizeMake(256, 256);
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = YES;
    fmt.scale = 1.0;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt]
            imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull rc) {
        CGContextSetFillColorWithColor(rc.CGContext, self.backgroundColor.CGColor);
        CGContextFillRect(rc.CGContext, CGRectMake(0, 0, size.width, size.height));
        for (NSInteger j = 0; j < 2; j++) {
            for (NSInteger i = 0; i < 2; i++) {
                UIImage *img = parts[j * 2 + i];
                [img drawInRect:CGRectMake(i * 128.0, j * 128.0, 128.0, 128.0)];
            }
        }
    }];
}

- (UIImage *)placeholderForTileX:(NSInteger)x y:(NSInteger)y z:(NSInteger)z {
    NSString *pkey = [NSString stringWithFormat:@"%ld/%ld/%ld", (long)z, (long)x, (long)y];
    UIImage *cached = self.placeholderCache[pkey];
    if (cached) return cached;
    UIImage *result = [self cropFromParentTileX:x y:y z:z];
    if (!result) result = [self composeFromChildrenTileX:x y:y z:z];
    if (result) {
        self.placeholderCache[pkey] = result;
        if (self.placeholderCache.count > 240) [self.placeholderCache removeAllObjects];
    }
    return result;
}

/// 增量更新瓦片视图：缩放/拖动时不销毁已有瓦片，只调整 frame、补新瓦片、移除视野外视图
- (void)reloadTiles {
    CGSize size = self.bounds.size;
    if (size.width < 1 || size.height < 1 || !CLLocationCoordinate2DIsValid(self.coordinate)) return;

    NSInteger ez = VLEffectiveZoom(self.zoom);
    if (self.lastRenderedZoom >= 0 && ez != self.lastRenderedZoom) {
        [self freezeBackdrop];
    }
    self.lastRenderedZoom = ez;
    [self updateDisplayTransform];

    CGPoint center = VLProject(self.coordinate, ez);
    double ox = center.x * VLTileSize - size.width / 2.0;
    double oy = center.y * VLTileSize - size.height / 2.0;
    NSInteger x0 = (NSInteger)floor(ox / VLTileSize) - 1;
    NSInteger x1 = (NSInteger)ceil((ox + size.width) / VLTileSize) + 1;
    NSInteger y0 = (NSInteger)floor(oy / VLTileSize) - 1;
    NSInteger y1 = (NSInteger)ceil((oy + size.height) / VLTileSize) + 1;
    NSInteger maxIndex = (NSInteger)pow(2.0, (double)ez) - 1;

    NSMutableSet<NSString *> *wanted = [NSMutableSet set];
    NSMutableArray<NSArray<NSNumber *> *> *pending = [NSMutableArray array];

    for (NSInteger tx = x0; tx <= x1; tx++) {
        for (NSInteger ty = y0; ty <= y1; ty++) {
            if (tx < 0 || ty < 0 || tx > maxIndex || ty > maxIndex) continue;
            NSString *key = [NSString stringWithFormat:@"%ld/%ld/%ld", (long)ez, (long)tx, (long)ty];
            [wanted addObject:key];

            UIImageView *view = self.tileViewsByKey[key];
            if (!view) {
                view = [[UIImageView alloc] initWithFrame:CGRectZero];
                view.backgroundColor = self.backgroundColor;
                view.contentMode = UIViewContentModeScaleToFill;
                objc_setAssociatedObject(view, &VLTileViewKeyTag, key, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                [self.tileContainer addSubview:view];
                [self.tileViews addObject:view];
                self.tileViewsByKey[key] = view;
            }
            view.frame = CGRectMake(tx * VLTileSize - ox, ty * VLTileSize - oy, VLTileSize, VLTileSize);

            UIImage *cached = self.tileCache[key];
            if (cached) {
                view.image = cached;
            } else {
                UIImage *placeholder = [self placeholderForTileX:tx y:ty z:ez];
                if (placeholder) view.image = placeholder;
                double dist = fabs((tx + 0.5) * VLTileSize - (ox + size.width / 2.0)) +
                              fabs((ty + 0.5) * VLTileSize - (oy + size.height / 2.0));
                [pending addObject:@[@(tx), @(ty), @(dist)]];
            }
        }
    }

    // 中心瓦片优先请求，边缘后补，保证先看到中心细节
    [pending sortUsingComparator:^NSComparisonResult(NSArray<NSNumber *> *a, NSArray<NSNumber *> *b) {
        return [a[2] compare:b[2]];
    }];
    for (NSArray<NSNumber *> *item in pending) {
        NSInteger tx = [item[0] integerValue], ty = [item[1] integerValue];
        NSString *key = [NSString stringWithFormat:@"%ld/%ld/%ld", (long)ez, (long)tx, (long)ty];
        [self downloadTileX:tx y:ty z:ez key:key retry:0];
    }

    NSMutableArray<UIImageView *> *stale = [NSMutableArray array];
    for (UIImageView *view in self.tileViews) {
        NSString *key = objc_getAssociatedObject(view, &VLTileViewKeyTag);
        if (![wanted containsObject:key]) [stale addObject:view];
    }
    for (UIImageView *view in stale) {
        NSString *key = objc_getAssociatedObject(view, &VLTileViewKeyTag);
        if (key) [self.tileViewsByKey removeObjectForKey:key];
        [view removeFromSuperview];
        [self.tileViews removeObject:view];
    }
    [self checkBackdropDone];
}

/// 高德新版 wprd 瓦片服务：z=3–18 均有完整路网与文字，低级别边缘做环绕与钳制防止越界请求
- (NSString *)tileURLForX:(NSInteger)x y:(NSInteger)y z:(NSInteger)z {
    NSInteger count = 1 << z;
    x = ((x % count) + count) % count;
    y = MAX(0, MIN(count - 1, y));
    NSInteger hostIndex = ((x + y) % 4 + 4) % 4 + 1;
    return [NSString stringWithFormat:
            @"https://wprd0%ld.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=7&x=%ld&y=%ld&z=%ld",
            (long)hostIndex, (long)x, (long)y, (long)z];
}

- (void)finishTileWithImage:(UIImage *)image key:(NSString *)key {
    [self.inFlight removeObject:key];
    if (!image) return;
    self.tileCache[key] = image;
    if (self.tileCache.count > 1200) {
        NSArray<NSString *> *keys = [self.tileCache.allKeys sortedArrayUsingSelector:@selector(compare:)];
        for (NSInteger i = 0; i < keys.count / 2; i++) {
            [self.tileCache removeObjectForKey:keys[i]];
        }
    }
    UIImageView *view = self.tileViewsByKey[key];
    view.image = image;
    [self checkBackdropDone];
}

- (void)downloadTileX:(NSInteger)x y:(NSInteger)y z:(NSInteger)z key:(NSString *)key retry:(NSInteger)retry {
    if ([self.inFlight containsObject:key]) return;
    [self.inFlight addObject:key];
    NSURL *url = [NSURL URLWithString:[self tileURLForX:x y:y z:z]];
    if (!url) {
        [self.inFlight removeObject:key];
        return;
    }
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [self.session dataTaskWithURL:url
                                             completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]]
                           ? [(NSHTTPURLResponse *)response statusCode] : 200;
        // 稀疏乡村瓦片可能仅 179~500 字节（大片米白底 + 少量细线），
        // 不能按体积判断成败：HTTP 200 且能解码出合法尺寸就视为有效瓦片。
        UIImage *image = nil;
        if (!error && status == 200 && data.length >= 64) {
            UIImage *decoded = [UIImage imageWithData:data];
            if (decoded && decoded.size.width >= 64 && decoded.size.height >= 64) {
                image = decoded;
            }
        }
        if (!image && retry < 2) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf.inFlight removeObject:key];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    [weakSelf downloadTileX:x y:y z:z key:key retry:retry + 1];
                });
            });
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (image) {
                [weakSelf finishTileWithImage:image key:key];
                return;
            }
            // 重试耗尽：任意级别都用双向占位顶上，不写缓存以便下次仍有机会重试
            [weakSelf.inFlight removeObject:key];
            UIImage *placeholder = [weakSelf placeholderForTileX:x y:y z:z];
            if (placeholder) {
                UIImageView *view = weakSelf.tileViewsByKey[key];
                view.image = placeholder;
            }
            [weakSelf checkBackdropDone];
        });
    }];
    [task resume];
}

#pragma mark - 手势

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    if (!CLLocationCoordinate2DIsValid(self.coordinate)) return;
    CGPoint translation = [gesture translationInView:self];
    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.panLastTranslation = translation;
        self.panDidMove = NO;
        self.panNeedsRebase = NO;
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        if (self.pinchActive) {
            self.panDidMove = NO;
            self.panNeedsRebase = YES;
            return;
        }
        CGPoint delta = CGPointMake(translation.x - self.panLastTranslation.x,
                                    translation.y - self.panLastTranslation.y);
        if (self.panNeedsRebase) {
            delta = CGPointZero;
            self.panNeedsRebase = NO;
        }
        self.panLastTranslation = translation;
        if (fabs(translation.x) > 3.0 || fabs(translation.y) > 3.0) self.panDidMove = YES;
        CGPoint center = VLProject(self.coordinate, VLEffectiveZoom(self.zoom));
        double scale = VLTileSize * MAX(0.1, self.displayScale);
        center.x -= delta.x / scale;
        center.y -= delta.y / scale;
        self.coordinate = VLClampCoordinate(VLUnproject(center, VLEffectiveZoom(self.zoom)));
        [self updateDisplayTransform];
        [self reloadTiles];
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled) {
        if (self.panDidMove && !self.pinchActive &&
            CLLocationCoordinate2DIsValid(self.coordinate) &&
            [self.delegate respondsToSelector:@selector(tileMapView:didSelectCoordinate:)]) {
            [self.delegate tileMapView:self didSelectCoordinate:self.coordinate];
        }
        self.panDidMove = NO;
    }
}

- (void)handleTap:(UITapGestureRecognizer *)gesture {
    if (!CLLocationCoordinate2DIsValid(self.coordinate)) return;
    CGPoint point = [gesture locationInView:self];
    CGSize size = self.bounds.size;
    NSInteger ez = VLEffectiveZoom(self.zoom);
    CGPoint center = VLProject(self.coordinate, ez);
    double ox = center.x * VLTileSize - size.width / 2.0;
    double oy = center.y * VLTileSize - size.height / 2.0;
    CLLocationCoordinate2D picked = VLUnproject(CGPointMake((ox + point.x) / VLTileSize,
                                                            (oy + point.y) / VLTileSize), ez);
    if (CLLocationCoordinate2DIsValid(picked) && [self.delegate respondsToSelector:@selector(tileMapView:didSelectCoordinate:)]) {
        [self.delegate tileMapView:self didSelectCoordinate:picked];
    }
}

/// 参照 Leaflet / MapLibre：连续浮点缩放只做 transform，跨整数边界才切一级瓦片；
/// 始终以中心红钉为唯一锚点，缩放过程中不改动 coordinate，红钉所指地点原地不动，
/// 松手柔和归位，全程视觉连续不跳变。
- (void)handlePinch:(UIPinchGestureRecognizer *)gesture {
    if (!CLLocationCoordinate2DIsValid(self.coordinate)) return;
    CGSize size = self.bounds.size;
    if (size.width < 1 || size.height < 1) return;

    if (gesture.state == UIGestureRecognizerStateBegan) {
        self.pinchActive = YES;
        self.pinchStartZoom = (double)self.zoom + log2((double)MAX(0.01, self.displayScale));
        self.panDidMove = NO;
        return;
    }

    if (gesture.state == UIGestureRecognizerStateChanged) {
        double target = self.pinchStartZoom + log2((double)MAX(0.01, gesture.scale));
        target = MAX((double)VLMinAppZoom, MIN((double)VLMaxAppZoom, target));
        NSInteger iz = (NSInteger)round(target);

        // 每次最多切换一级，保证双向占位都能从刚看过的级别即时合成
        if (iz > self.zoom) {
            self.zoom = VLEffectiveZoom(self.zoom + 1);
            [self reloadTiles];
        } else if (iz < self.zoom) {
            self.zoom = VLEffectiveZoom(self.zoom - 1);
            [self reloadTiles];
        }
        self.displayScale = pow(2.0, MAX(-0.5, MIN(0.5, target - (double)self.zoom)));
        [self updateDisplayTransform];
        return;
    }

    self.pinchActive = NO;
    double target = MAX((double)VLMinAppZoom, MIN((double)VLMaxAppZoom,
                        self.pinchStartZoom + log2((double)MAX(0.01, gesture.scale))));
    NSInteger finalZoom = (NSInteger)round(target);
    // 先切到目标级别并做等效 scale 补偿（视觉位置完全连续），再柔和归位到 1.0
    self.zoom = finalZoom;
    self.displayScale = pow(2.0, MAX(-0.5, MIN(0.5, target - (double)finalZoom)));
    [self reloadTiles];
    [self updateDisplayTransform];

    __weak typeof(self) weakSelf = self;
    [UIView animateWithDuration:0.16 delay:0
                        options:UIViewAnimationOptionCurveEaseOut |
                                UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        weakSelf.displayScale = 1.0;
        [weakSelf updateDisplayTransform];
    } completion:^(BOOL finished) {
        [weakSelf reloadTiles];
        if (CLLocationCoordinate2DIsValid(weakSelf.coordinate) &&
            [weakSelf.delegate respondsToSelector:@selector(tileMapView:didSelectCoordinate:)]) {
            [weakSelf.delegate tileMapView:weakSelf didSelectCoordinate:weakSelf.coordinate];
        }
    }];
    self.panNeedsRebase = YES;
}

@end
