#import "VLMapViewController.h"
#import "VLConstants.h"
#import "VLCoordinate.h"
#import "VLLocationBridge.h"
#import "VLTileMapView.h"
#import <CoreLocation/CoreLocation.h>
#import <objc/runtime.h>

@interface VLMapViewController () <VLTileMapViewDelegate, CLLocationManagerDelegate>
@property (nonatomic, strong) VLTileMapView *mapView;
@property (nonatomic, strong) CLLocationManager *locationManager;
@property (nonatomic, assign) BOOL awaitingInitialLocation;
@property (nonatomic, assign) BOOL locatingRealPosition;
@property (nonatomic, assign) BOOL targetLocked;
@property (nonatomic, strong) NSDate *realLocationStartDate;
@property (nonatomic, strong) CLLocation *lastLocation;
@property (nonatomic, copy) NSString *locationSourceText;
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UITextField *latField;
@property (nonatomic, strong) UITextField *lonField;
@property (nonatomic, strong) UISegmentedControl *systemControl;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *applyButton;
@property (nonatomic, strong) UIButton *stopButton;
@property (nonatomic, strong) MKLocalSearchCompleter *completer;
@property (nonatomic, strong) UITableView *suggestionsTable;
@property (nonatomic, strong) NSArray<MKLocalSearchCompletion *> *completions;
@property (nonatomic, assign) CLLocationCoordinate2D selectedCoordinate; // 地图坐标系（中国区为 GCJ-02）
- (void)consumePendingShareCoordinate;
@end

/// 苹果公开 API：CLLocation.sourceInformation.isSimulatedBySoftware（iOS 15+）
static BOOL VLIsSoftwareSimulatedLocation(CLLocation *location) {
    if (@available(iOS 15.0, *)) {
        return location.sourceInformation.isSimulatedBySoftware;
    }
    return NO;
}

static void VLDarwinApplyCallback(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object,
                                  CFDictionaryRef userInfo) {
    VLMapViewController *controller = (__bridge VLMapViewController *)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        [controller consumePendingShareCoordinate];
    });
}

@implementation VLMapViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.title = @"SpotHere";
    self.selectedCoordinate = kCLLocationCoordinate2DInvalid; // 不预设任何地点，打开后显示系统当前生效位置
    self.awaitingInitialLocation = YES;

    [self buildUI];
    [self setupSearch];
    [self refreshStatus];
    [self startLocationFix];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(handleGroupApplyNotification)
                                                 name:VLApplyNotification
                                               object:nil];
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge void *)self,
                                    VLDarwinApplyCallback,
                                    (__bridge CFStringRef)VLApplyNotification,
                                    NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge void *)self);
}

#pragma mark - UI

- (void)buildUI {
    UISearchBar *searchBar = [[UISearchBar alloc] init];
    searchBar.placeholder = @"搜索小区 / 地址，例如：福建省福州市鼓楼区";
    searchBar.delegate = self;
    searchBar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:searchBar];
    self.searchBar = searchBar;

    VLTileMapView *mapView = [[VLTileMapView alloc] init];
    mapView.delegate = self;
    mapView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:mapView];
    self.mapView = mapView;
    if (CLLocationCoordinate2DIsValid(self.selectedCoordinate)) {
        [mapView setCoordinate:self.selectedCoordinate zoom:14];
    }

    UIView *panel = [[UIView alloc] init];
    panel.backgroundColor = [UIColor secondarySystemBackgroundColor];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:panel];

    UISegmentedControl *sys = [[UISegmentedControl alloc] initWithItems:@[@"WGS-84", @"GCJ-02 高德/腾讯", @"BD-09 百度"]];
    sys.selectedSegmentIndex = 1;
    sys.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:sys];
    self.systemControl = sys;

    UITextField *lat = [[UITextField alloc] init];
    lat.placeholder = @"纬度 Latitude";
    lat.keyboardType = UIKeyboardTypeDecimalPad;
    lat.borderStyle = UITextBorderStyleRoundedRect;
    lat.delegate = self;
    lat.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:lat];
    self.latField = lat;

    UITextField *lon = [[UITextField alloc] init];
    lon.placeholder = @"经度 Longitude";
    lon.keyboardType = UIKeyboardTypeDecimalPad;
    lon.borderStyle = UITextBorderStyleRoundedRect;
    lon.delegate = self;
    lon.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:lon];
    self.lonField = lon;

    UIButton *apply = [UIButton buttonWithType:UIButtonTypeSystem];
    [apply setTitle:@"开始虚拟定位" forState:UIControlStateNormal];
    [apply.titleLabel setFont:[UIFont boldSystemFontOfSize:16]];
    apply.backgroundColor = [UIColor systemBlueColor];
    [apply setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    apply.layer.cornerRadius = 8;
    apply.translatesAutoresizingMaskIntoConstraints = NO;
    [apply addTarget:self action:@selector(applyButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:apply];
    self.applyButton = apply;

    UIButton *stop = [UIButton buttonWithType:UIButtonTypeSystem];
    [stop setTitle:@"恢复真实定位" forState:UIControlStateNormal];
    stop.translatesAutoresizingMaskIntoConstraints = NO;
    [stop addTarget:self action:@selector(stopButtonTapped) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:stop];
    self.stopButton = stop;

    UILabel *status = [[UILabel alloc] init];
    status.numberOfLines = 0;
    status.font = [UIFont systemFontOfSize:12];
    status.textColor = [UIColor secondaryLabelColor];
    status.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:status];
    self.statusLabel = status;

    UITableView *table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    table.dataSource = self;
    table.delegate = self;
    table.hidden = YES;
    table.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:table];
    self.suggestionsTable = table;

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [searchBar.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [searchBar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [searchBar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],

        [mapView.topAnchor constraintEqualToAnchor:searchBar.bottomAnchor],
        [mapView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [mapView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [mapView.bottomAnchor constraintEqualToAnchor:panel.topAnchor],

        [panel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [panel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [panel.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],

        [sys.topAnchor constraintEqualToAnchor:panel.topAnchor constant:10],
        [sys.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:16],
        [sys.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-16],

        [lat.topAnchor constraintEqualToAnchor:sys.bottomAnchor constant:10],
        [lat.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:16],
        [lat.widthAnchor constraintEqualToAnchor:panel.widthAnchor multiplier:0.45 constant:-20],

        [lon.topAnchor constraintEqualToAnchor:lat.topAnchor],
        [lon.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-16],
        [lon.widthAnchor constraintEqualToAnchor:lat.widthAnchor],

        [apply.topAnchor constraintEqualToAnchor:lat.bottomAnchor constant:10],
        [apply.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:16],
        [apply.heightAnchor constraintEqualToConstant:44],

        [stop.topAnchor constraintEqualToAnchor:apply.topAnchor],
        [stop.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-16],
        [stop.leadingAnchor constraintEqualToAnchor:apply.trailingAnchor constant:10],
        [stop.heightAnchor constraintEqualToConstant:44],

        [status.topAnchor constraintEqualToAnchor:apply.bottomAnchor constant:8],
        [status.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:16],
        [status.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-16],
        [status.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor constant:-10],

        [table.topAnchor constraintEqualToAnchor:searchBar.bottomAnchor],
        [table.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [table.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [table.heightAnchor constraintEqualToConstant:220]
    ]];
}

- (void)setupSearch {
    self.completer = [[MKLocalSearchCompleter alloc] init];
    self.completer.delegate = self;
    self.completer.resultTypes = MKLocalSearchCompleterResultTypeAddress | MKLocalSearchCompleterResultTypePointOfInterest;
    self.completer.region = MKCoordinateRegionMake(CLLocationCoordinate2DMake(35.0, 105.0),
                                                   MKCoordinateSpanMake(40.0, 50.0));
}


#pragma mark - 当前定位

/// 100 米精度 + 持续更新，优先用 Wi-Fi/蜂窝快速给出首个坐标，不等 GPS 冷启动收敛
- (void)startLocationFix {
    if (!self.locationManager) {
        CLLocationManager *manager = [[CLLocationManager alloc] init];
        manager.delegate = self;
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters;
        manager.distanceFilter = kCLDistanceFilterNone;
        self.locationManager = manager;
    }
    CLAuthorizationStatus status = CLLocationManager.authorizationStatus;
    if (status == kCLAuthorizationStatusAuthorizedWhenInUse ||
        status == kCLAuthorizationStatusAuthorizedAlways) {
        // 先立即显示系统近期缓存的生效位置（可能是真实位置，也可能是正在生效的虚拟位置）
        CLLocation *cached = self.locationManager.location;
        NSTimeInterval age = -[cached.timestamp timeIntervalSinceNow];
        if (self.awaitingInitialLocation && cached &&
            age >= -5.0 && age <= 60.0 &&
            CLLocationCoordinate2DIsValid(cached.coordinate)) {
            self.awaitingInitialLocation = NO;
            [self displaySystemLocation:cached];
        }
        [self.locationManager stopUpdatingLocation];
        [self.locationManager startUpdatingLocation];
    } else if (status == kCLAuthorizationStatusNotDetermined) {
        [self.locationManager requestWhenInUseAuthorization];
    }
}

- (void)locationManagerDidChangeAuthorization:(CLLocationManager *)manager {
    if (manager.authorizationStatus == kCLAuthorizationStatusAuthorizedWhenInUse ||
        manager.authorizationStatus == kCLAuthorizationStatusAuthorizedAlways) {
        [self startLocationFix];
    }
}

/// CLLocationManager 返回 WGS-84，高德瓦片与输入框使用 GCJ-02
- (void)displaySystemLocation:(CLLocation *)location {
    if (!CLLocationCoordinate2DIsValid(location.coordinate)) return;
    CLLocationCoordinate2D gcj = [VLCoordinate convert:location.coordinate
                                           fromSystem:VLCoordinateSystemWGS84
                                             toSystem:VLCoordinateSystemGCJ02];
    if (!CLLocationCoordinate2DIsValid(gcj)) return;
    self.locationSourceText = VLIsSoftwareSimulatedLocation(location)
        ? @"● 当前生效位置：虚拟定位"
        : @"● 当前位置：实际 GPS";
    [self setPinAtCoordinate:gcj];
    self.targetLocked = NO; // 未手动选点时持续跟随系统位置
    [self refreshStatus];
}

- (void)locationManager:(CLLocationManager *)manager didUpdateLocations:(NSArray<CLLocation *> *)locations {
    CLLocation *location = locations.lastObject;
    if (!location) return;
    self.lastLocation = location;
    BOOL simulated = VLIsSoftwareSimulatedLocation(location);

    if (self.locatingRealPosition) {
        NSTimeInterval elapsed = -[self.realLocationStartDate timeIntervalSinceNow];
        // locationd 切回真实 GPS 通常有 1~3 秒延迟，期间忽略仍带模拟标记的旧坐标
        if (simulated && elapsed < 12.0) return;
        self.locatingRealPosition = NO;
        [manager stopUpdatingLocation];
        if (simulated) {
            self.locationSourceText = @"● 系统定位服务尚未切回实际位置，请稍后重试";
            [self refreshStatus];
            [self showAlert:@"系统定位服务尚未切回真实 GPS，请稍点「恢复真实定位」重试"];
            return;
        }
        [self displaySystemLocation:location];
        [self showAlert:@"已恢复真实 GPS，地图已刷新到当前实际位置"];
        return;
    }

    if (self.awaitingInitialLocation) {
        self.awaitingInitialLocation = NO;
        [manager stopUpdatingLocation];
        [self displaySystemLocation:location];
        return;
    }

    if (self.targetLocked) return;
    [manager stopUpdatingLocation];
    [self displaySystemLocation:location];
}

- (void)locationManager:(CLLocationManager *)manager didFailWithError:(NSError *)error {
    [manager stopUpdatingLocation];
    if (self.locatingRealPosition) {
        self.locatingRealPosition = NO;
        if (self.lastLocation && !VLIsSoftwareSimulatedLocation(self.lastLocation)) {
            [self displaySystemLocation:self.lastLocation];
        } else {
            self.locationSourceText = @"● 暂时无法获取实际位置，请检查定位权限";
            [self refreshStatus];
            [self showAlert:@"暂时无法获取实际位置，请检查定位权限后重试"];
        }
    } else if (self.awaitingInitialLocation) {
        self.awaitingInitialLocation = NO;
        self.locationSourceText = @"● 暂时无法获取当前位置，请检查定位权限";
        [self refreshStatus];
    }
}

#pragma mark - Pin & Coordinates

- (void)setPinAtCoordinate:(CLLocationCoordinate2D)coordinate {
    self.selectedCoordinate = coordinate;
    [self.mapView setCoordinate:coordinate zoom:14];
    [self syncFieldsFromCoordinate];
    self.targetLocked = YES; // 用户手动选点后不再被后续定位回调覆盖
}

- (void)syncFieldsFromCoordinate {
    self.systemControl.selectedSegmentIndex = 1; // MapKit 在中国大陆返回 GCJ-02
    self.latField.text = [NSString stringWithFormat:@"%.6f", self.selectedCoordinate.latitude];
    self.lonField.text = [NSString stringWithFormat:@"%.6f", self.selectedCoordinate.longitude];
}

- (VLCoordinateSystem)currentInputSystem {
    return (VLCoordinateSystem)self.systemControl.selectedSegmentIndex;
}

#pragma mark - Actions

- (void)applyButtonTapped {
    [self.view endEditing:YES];
    double lat = self.latField.text.doubleValue;
    double lon = self.lonField.text.doubleValue;
    if (!CLLocationCoordinate2DIsValid(CLLocationCoordinate2DMake(lat, lon)) ||
        self.latField.text.length == 0 || self.lonField.text.length == 0) {
        [self showAlert:@"请输入有效的经纬度"];
        return;
    }

    CLLocationCoordinate2D input = CLLocationCoordinate2DMake(lat, lon);
    // 底层 locationd 统一接收 WGS-84
    CLLocationCoordinate2D wgs84 = [VLCoordinate convert:input
                                              fromSystem:[self currentInputSystem]
                                                toSystem:VLCoordinateSystemWGS84];
    CLLocation *location = [[CLLocation alloc] initWithCoordinate:wgs84
                                                         altitude:0
                                               horizontalAccuracy:5
                                                 verticalAccuracy:5
                                                           course:-1
                                                            speed:0
                                                        timestamp:[NSDate date]];
    NSError *error = nil;
    BOOL ok = [[VLLocationBridge sharedBridge] applyLocation:location error:&error];
    if (!ok) {
        [self showAlert:error.localizedDescription ?: @"定位注入失败"];
    } else {
        self.locationSourceText = @"● 当前生效位置：虚拟定位";
        [self showAlert:@"已应用到系统定位，打开微信/地图即可看到新位置"];
    }
    [self refreshStatus];
}

- (void)stopButtonTapped {
    [[VLLocationBridge sharedBridge] stopSimulation];
    self.targetLocked = NO;
    self.locatingRealPosition = YES;
    self.realLocationStartDate = [NSDate date];
    [self.locationManager stopUpdatingLocation];
    [self.locationManager startUpdatingLocation];
    [self refreshStatus];
}

- (void)refreshStatus {
    BOOL entitled = [VLLocationBridge hasSimulationEntitlement];
    BOOL active = [VLLocationBridge sharedBridge].simulationActive;
    NSMutableString *text = [NSMutableString string];
    [text appendString:entitled ? @"✓ 已持有 TrollStore 模拟权限" : @"✗ 缺少 com.apple.locationd.simulation 权限，请用 TrollStore / TrollStore Lite 安装"];
    if (active) [text appendString:@"\n● 虚拟定位运行中（系统级，关闭 App 后仍生效）"];
    if (self.locationSourceText.length > 0) {
        [text appendFormat:@"\n%@", self.locationSourceText];
    }
    self.statusLabel.text = text;
    self.applyButton.enabled = entitled;
}

- (void)showAlert:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.presentedViewController != nil) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"SpotHere"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    });
}

#pragma mark - App Group / Share Extension

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self consumePendingShareCoordinate];
    if (!self.targetLocked && !self.locatingRealPosition) [self startLocationFix];
}

- (void)handleGroupApplyNotification {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self consumePendingShareCoordinate];
    });
}

- (void)consumePendingShareCoordinate {
    NSUserDefaults *group = [[NSUserDefaults alloc] initWithSuiteName:VLAppGroupIdentifier];
    if (![group boolForKey:VLPendingApplyKey]) return;
    if (![group objectForKey:VLPendingLatitudeKey] || ![group objectForKey:VLPendingLongitudeKey]) return;
    double lat = [group doubleForKey:VLPendingLatitudeKey];
    double lon = [group doubleForKey:VLPendingLongitudeKey];
    NSInteger system = [group integerForKey:VLPendingSystemKey];
    [group removeObjectForKey:VLPendingLatitudeKey];
    [group removeObjectForKey:VLPendingLongitudeKey];
    [group removeObjectForKey:VLPendingSystemKey];
    [group setBool:NO forKey:VLPendingApplyKey];
    [group synchronize];
    CLLocationCoordinate2D incoming = CLLocationCoordinate2DMake(lat, lon);
    if (!CLLocationCoordinate2DIsValid(incoming) || (lat == 0 && lon == 0)) return;

    CLLocationCoordinate2D gcj = [VLCoordinate convert:incoming
                                            fromSystem:(VLCoordinateSystem)system
                                              toSystem:VLCoordinateSystemGCJ02];
    [self setPinAtCoordinate:gcj];
    [self applyButtonTapped];
}

#pragma mark - Search

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    if (searchText.length == 0) {
        self.suggestionsTable.hidden = YES;
        return;
    }
    self.completer.queryFragment = searchText;
}

- (void)completerDidUpdateResults:(MKLocalSearchCompleter *)completer {
    self.completions = completer.results;
    self.suggestionsTable.hidden = (completer.results.count == 0);
    [self.suggestionsTable reloadData];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    MKLocalSearchCompletion *completion = self.completions[indexPath.row];
    MKLocalSearchRequest *request = [[MKLocalSearchRequest alloc] initWithCompletion:completion];
    MKLocalSearch *search = [[MKLocalSearch alloc] initWithRequest:request];
    __weak typeof(self) weakSelf = self;
    [search startWithCompletionHandler:^(MKLocalSearchResponse * _Nullable response, NSError * _Nullable error) {
        if (error || response.mapItems.count == 0) return;
        MKMapItem *item = response.mapItems.firstObject;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf.searchBar resignFirstResponder];
            weakSelf.suggestionsTable.hidden = YES;
            weakSelf.searchBar.text = item.name ?: completion.title;
            [weakSelf setPinAtCoordinate:item.placemark.location.coordinate];
        });
    }];
}

#pragma mark - UITableViewDataSource

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.completions.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Cell"];
    }
    MKLocalSearchCompletion *c = self.completions[indexPath.row];
    cell.textLabel.text = c.title;
    cell.detailTextLabel.text = c.subtitle;
    return cell;
}

#pragma mark - VLTileMapViewDelegate

- (void)tileMapView:(VLTileMapView *)mapView didSelectCoordinate:(CLLocationCoordinate2D)coordinate {
    [self setPinAtCoordinate:coordinate];
}

@end
