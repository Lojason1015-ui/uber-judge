// Uber 判單測試版：按一下讀一次畫面。不點任何東西；紀錄只寫數字，不寫姓名地址。
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Photos/Photos.h>
#import <dlfcn.h>
#import "UPParse.h"
#import "UPCore.h"
#import "UPRoute.h"

@interface SBApplication : NSObject
- (NSString *)bundleIdentifier;
@end
@interface SpringBoard : UIApplication
- (id)_accessibilityFrontMostApplication;
@end
@interface LSApplicationWorkspace : NSObject
+ (instancetype)defaultWorkspace;
- (BOOL)openSensitiveURL:(NSURL *)url withOptions:(NSDictionary *)options;
@end
static BOOL openURLString(NSString *s){
    NSURL *u = s ? [NSURL URLWithString:s] : nil;
    return u && [[NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace] openSensitiveURL:u withOptions:nil];
}

static BOOL uberFront(void){ // 認不出前景時照常顯示
    SpringBoard *sb = (SpringBoard *)UIApplication.sharedApplication;
    if (![sb respondsToSelector:@selector(_accessibilityFrontMostApplication)]) return YES;
    SBApplication *a = [sb _accessibilityFrontMostApplication];
    return [a respondsToSelector:@selector(bundleIdentifier)] && [a.bundleIdentifier.lowercaseString containsString:@"ubercab"];
}
static NSString *hm(double epoch){
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"HH:mm";
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:epoch]];
}
// 抓整個畫面辨識；只在記憶體
static NSString *readText(UIImage *shot){
    VNRecognizeTextRequest *req = [VNRecognizeTextRequest new];
    req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    req.recognitionLanguages = @[@"zh-Hant", @"en-US"];
    req.customWords = @[@"公里", @"分鐘", @"接受", @"基本報酬加成"];
    if (!shot.CGImage || ![[[VNImageRequestHandler alloc] initWithCGImage:shot.CGImage options:@{}] performRequests:@[req] error:NULL]) return nil;
    NSMutableString *text = [NSMutableString string];
    for (VNRecognizedTextObservation *o in req.results) {
        NSString *s = [o topCandidates:1].firstObject.string;
        if (s) [text appendFormat:@"%@\n", s];
    }
    return text;
}
static NSString *const kDir = @"/var/mobile/Documents/UberJudge";
static UPSettings gSet; // 模式、兩檔門檻、空窗估；設定頁可調
static NSTimeInterval nowEpoch(void){ return NSDate.date.timeIntervalSince1970; }
static NSString *stamp(void){
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [f stringFromDate:NSDate.date];
}
static NSString *logPath(void){ return [kDir stringByAppendingPathComponent:@"log-v028-3.csv"]; }
static BOOL logAppend(NSString *line){
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:kDir withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![fm fileExistsAtPath:logPath()] &&
        ![UPLogHeader writeToFile:logPath() atomically:YES encoding:NSUTF8StringEncoding error:NULL]) return NO;
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:logPath()];
    if (!h) return NO;
    [h seekToEndOfFile];
    [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    [h closeFile];
    return YES;
}

static NSString *uiPath(void){ return [kDir stringByAppendingPathComponent:@"ui.plist"]; } // 開關和門檻設定

@interface UPWindow : UIWindow @end
@implementation UPWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { // 只有按鈕和浮框吃觸控
    UIView *v = [super hitTest:p withEvent:e];
    return (v == self || v == self.rootViewController.view) ? nil : v;
}
- (BOOL)_canBecomeKeyWindow { return NO; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }
@end

@interface UPCtl : NSObject
@property(nonatomic, strong) UPWindow *win;
@property(nonatomic, strong) UIButton *button, *box, *took, *passed; // 我接了／我拒了（只記錄）
@property(nonatomic, copy) NSString *cardTime;
@property(nonatomic) BOOL busy, mini, closed; // 縮小／關閉（只是藏起來）
@property(nonatomic, strong) UIButton *tab;    // 關閉後右邊的小條，長按叫回
@property(nonatomic, strong) UIView *menu, *settings;
@property(nonatomic, strong) UILabel *uberLabel, *gapLabel, *names;
@property(nonatomic, strong) NSMutableArray *cards, *trips; // 最近派單（存底）、計時中
@property(nonatomic, strong) NSDictionary *pending;         // 等著看有沒有接單的那張
@property(nonatomic) int hits, beats;
@property(nonatomic) BOOL away, peeking;
@property(nonatomic) NSUInteger shown;            // 第幾次顯示，逾時收框用
@property(nonatomic, strong) UIButton *check;       // ✓：展開／收起手動調整
@property(nonatomic, strong) UIView *adjust;
@property(nonatomic, strong) UIButton *look, *nav; // 查門牌／導航
@property(nonatomic, strong) NSDictionary *route;  // 店名、送餐地址；只在記憶體
@property(nonatomic, strong) UILabel *origLabel, *bonusLabel;
@property(nonatomic) UPCard card, edited;           // 讀到的卡／調整後
@property(nonatomic) double cardWait;               // 判單當下的等單秒數，調整時不再變
@property(nonatomic) BOOL dirty;                    // 有調過、還沒記錄
@property(nonatomic, strong) NSDate *since; // 等單起點
@property(nonatomic, strong) NSTimer *timer;
@end

typedef UIImage *(*UPShot)(void) __attribute__((ns_returns_retained));

@implementation UPCtl
- (BOOL)attach {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (!scene || s.activationState == UISceneActivationStateForegroundActive) scene = (UIWindowScene *)s;
    }
    if (!scene) return NO;
    self.win = [[UPWindow alloc] initWithWindowScene:scene];
    self.win.windowLevel = 100000;
    self.win.backgroundColor = UIColor.clearColor;
    self.win.rootViewController = [UIViewController new];
    UIView *root = self.win.rootViewController.view;

    self.button = [UIButton buttonWithType:UIButtonTypeCustom];
    self.button.frame = CGRectMake(UIScreen.mainScreen.bounds.size.width - 72, 160, 60, 60);
    self.button.layer.cornerRadius = 30;
    self.button.backgroundColor = [UIColor colorWithRed:0 green:0.45 blue:0.9 alpha:0.95];
    self.button.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    self.button.titleLabel.numberOfLines = 2;
    self.button.titleLabel.textAlignment = NSTextAlignmentCenter;
    UITapGestureRecognizer *once = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(read)];
    UITapGestureRecognizer *twice = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggleMini)];
    twice.numberOfTapsRequired = 2;
    [once requireGestureRecognizerToFail:twice]; // 雙擊時不要順便判單
    [self.button addGestureRecognizer:once];
    [self.button addGestureRecognizer:twice];
    [self.button addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(openMenu:)]];
    [self.button addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    [root addSubview:self.button];

    self.box = [UIButton buttonWithType:UIButtonTypeCustom]; // 點一下收起
    self.box.frame = CGRectMake(8, 50, UIScreen.mainScreen.bounds.size.width - 16, 96); // 高度依內容，見 fit
    self.box.layer.cornerRadius = 12;
    self.box.backgroundColor = [UIColor colorWithWhite:0 alpha:0.9];
    self.box.titleLabel.font = [UIFont boldSystemFontOfSize:15];
    self.box.titleLabel.numberOfLines = 0;
    self.box.titleLabel.textAlignment = NSTextAlignmentCenter;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    self.box.contentEdgeInsets = UIEdgeInsetsMake(4, 8, 4, 70);
#pragma clang diagnostic pop
    self.box.hidden = YES;
    [self.box addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [self.box addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyLog:)]];
    [root addSubview:self.box];
    self.took = [self mark:@"我接了" slot:0];
    self.passed = [self mark:@"我拒了" slot:1];
    self.look = [self mark:@"查門牌" slot:2];
    self.nav = [self mark:@"導航" slot:3];
    for (UIButton *b in @[self.took, self.passed, self.look, self.nav]) [root addSubview:b];
    for (UIButton *b in @[self.look, self.nav]) {
        [b removeTarget:self action:@selector(record:) forControlEvents:UIControlEventTouchUpInside];
        [b addTarget:self action:@selector(openRoute:) forControlEvents:UIControlEventTouchUpInside];
    }
    self.tab = [UIButton buttonWithType:UIButtonTypeCustom];
    self.tab.frame = CGRectMake(UIScreen.mainScreen.bounds.size.width - 14, 160, 14, 60);
    self.tab.layer.cornerRadius = 6;
    self.tab.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.5];
    [self.tab addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(restore:)]];
    [root addSubview:self.tab];
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:uiPath()];
    self.mini = [saved[@"mini"] boolValue];
    self.closed = [saved[@"closed"] boolValue];
    gSet = UPDefaults(); // 舊版的 start／floor 不再讀
    gSet.mode = UPModeUber; // 0.2.11：只留只跑 Uber
    // 0.2.11：舊版浮框下的 −5 鈕容易誤按，只跑 Uber 起點升級時還原一次
    if (saved[@"uber"] && [saved[@"v"] intValue] >= 2) gSet.uber = [saved[@"uber"] doubleValue];
    if (saved[@"gap"]) gSet.gap = [saved[@"gap"] doubleValue];
    gSet = UPClamp(gSet);
    self.check = [UIButton buttonWithType:UIButtonTypeCustom];
    self.check.frame = CGRectMake(CGRectGetMaxX(self.box.frame) - 68, CGRectGetMinY(self.box.frame) + 4, 62, 30);
    self.check.layer.cornerRadius = 8;
    self.check.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [self.check setTitle:@"調金額" forState:UIControlStateNormal];
    [self.check addTarget:self action:@selector(toggleAdjust) forControlEvents:UIControlEventTouchUpInside];
    self.check.hidden = YES;
    [root addSubview:self.check];
    self.names = [UILabel new]; // 計時中的店名
    self.names.font = [UIFont boldSystemFontOfSize:11];
    self.names.textColor = UIColor.whiteColor;
    self.names.backgroundColor = [UIColor colorWithWhite:0 alpha:0.7];
    self.names.textAlignment = NSTextAlignmentCenter;
    self.names.numberOfLines = 3;
    [root addSubview:self.names];
    [root bringSubviewToFront:self.button]; // 浮標永遠點得到
    self.cards = [NSMutableArray arrayWithContentsOfFile:[kDir stringByAppendingPathComponent:@"cards.plist"]] ?: [NSMutableArray array];
    self.trips = [NSMutableArray arrayWithContentsOfFile:[kDir stringByAppendingPathComponent:@"trips.plist"]] ?: [NSMutableArray array];
    self.since = NSDate.date;
    [self apply];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(beat) userInfo:nil repeats:YES];
    self.win.hidden = NO;
    [self save];
    return YES;
}
- (void)save {
    [NSFileManager.defaultManager createDirectoryAtPath:kDir withIntermediateDirectories:YES attributes:nil error:NULL];
    [@{@"v": @2, @"mini": @(self.mini), @"closed": @(self.closed), @"uber": @(gSet.uber), @"gap": @(gSet.gap)}
        writeToFile:uiPath() atomically:YES];
}
- (void)apply { // 依兩個開關更新外觀
    CGPoint at = self.button.center;
    CGFloat d = self.mini ? 36 : 60;
    self.button.bounds = CGRectMake(0, 0, d, d);
    self.button.center = at;
    self.button.layer.cornerRadius = d / 2;
    self.button.hidden = self.closed;
    self.tab.hidden = !self.closed;
    [self tick];
}
- (void)toggleMini { self.mini = !self.mini; [self closeMenu]; [self apply]; [self save]; }
- (void)closeMenu { [self.menu removeFromSuperview]; self.menu = nil; }
- (void)list:(NSArray *)titles pick:(void (^)(NSUInteger))pick {
    [self closeMenu];
    [self dismiss];
    CGRect b = UIScreen.mainScreen.bounds;
    CGFloat h = titles.count * 38;
    CGFloat x = MIN(MAX(self.button.center.x - 100, 8), b.size.width - 208);
    CGFloat y = MAX(MIN(CGRectGetMaxY(self.button.frame) + 6, b.size.height - h - 40), 50);
    self.menu = [[UIView alloc] initWithFrame:CGRectMake(x, y, 200, h)];
    for (NSUInteger i = 0; i < titles.count; i++) {
        UIButton *m = [UIButton buttonWithType:UIButtonTypeCustom];
        m.frame = CGRectMake(0, i * 38, 200, 35);
        m.layer.cornerRadius = 8;
        m.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.95];
        m.titleLabel.font = [UIFont boldSystemFontOfSize:14];
        m.titleLabel.adjustsFontSizeToFitWidth = YES;
        [m setTitle:titles[i] forState:UIControlStateNormal];
        __weak typeof(self) w = self;
        [m addAction:[UIAction actionWithHandler:^(UIAction *a){ [w closeMenu]; pick(i); }] forControlEvents:UIControlEventTouchUpInside];
        [self.menu addSubview:m];
    }
    [self.button.superview addSubview:self.menu];
}
- (void)openMenu:(UILongPressGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) [self showMenu];
}
- (void)showMenu {
    NSMutableArray *titles = [NSMutableArray array], *acts = [NSMutableArray array];
    double now = nowEpoch();
    for (NSDictionary *tr in self.trips) {
        [titles addObject:[NSString stringWithFormat:@"送達 %@ %.0f分", tr[@"shop"] ?: hm([tr[@"start"] doubleValue]), floor((now - [tr[@"start"] doubleValue]) / 60)]];
        [acts addObject:^{ [self endTrip:tr done:YES]; }];
    }
    [titles addObject:@"開始計時"]; [acts addObject:^{ [self chooseStart]; }];
    if (self.trips.count) { NSDictionary *last = self.trips.lastObject; [titles addObject:@"取消最後一筆計時"]; [acts addObject:^{ [self endTrip:last done:NO]; }]; }
    [titles addObject:@"等單歸零"]; [acts addObject:^{ [self reset]; }];
    [titles addObject:@"設定"]; [acts addObject:^{ [self openSettings]; }];
    [titles addObject:@"關閉浮標"]; [acts addObject:^{ [self closeFloat]; }];
    [titles addObject:@"取消"]; [acts addObject:^{}];
    [self list:titles pick:^(NSUInteger i){ ((void (^)(void))acts[i])(); }];
}
// ---------- 計時 ----------
- (void)saveTrips {
    [NSFileManager.defaultManager createDirectoryAtPath:kDir withIntermediateDirectories:YES attributes:nil error:NULL];
    [self.trips writeToFile:[kDir stringByAppendingPathComponent:@"trips.plist"] atomically:YES];
}
- (void)startAt:(double)start shop:(NSString *)shop how:(NSString *)how {
    NSMutableDictionary *tr = [NSMutableDictionary dictionaryWithObject:@(start) forKey:@"start"];
    if (shop.length) tr[@"shop"] = shop;
    [self.trips addObject:tr];
    [self saveTrips];
    logAppend(UPTripLine(stamp(), @"開始", gSet.mode, (nowEpoch() - start) / 60));
    self.pending = nil; self.since = NSDate.date;
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self tick];
    [self say:[NSString stringWithFormat:@"%@開始計時 %@\n從 %@ 算", how, shop ?: @"（沒讀到店名）", hm(start)]];
}
- (void)endTrip:(NSDictionary *)tr done:(BOOL)done {
    double m = (nowEpoch() - [tr[@"start"] doubleValue]) / 60;
    [self.trips removeObject:tr];
    [self saveTrips];
    logAppend(UPTripLine(stamp(), done ? @"送達" : @"取消", gSet.mode, m));
    self.since = NSDate.date;
    [self tick];
    [self say:done ? [NSString stringWithFormat:@"送達 %@\n用了 %.0f 分", tr[@"shop"] ?: @"", floor(m)] : @"已取消計時"];
}
- (NSString *)shopNear:(double)t {
    for (NSDictionary *c in self.cards.reverseObjectEnumerator)
        if (fabs([c[@"at"] doubleValue] - t) < 300) return c[@"shop"];
    return nil;
}
- (void)chooseStart { // 沒自動抓到接單時：現在、存底派單卡、或截圖時間
    NSMutableArray *titles = [NSMutableArray arrayWithObject:@"現在開始"], *picked = [NSMutableArray array];
    double now = nowEpoch();
    for (NSDictionary *c in self.cards.reverseObjectEnumerator) {
        if (picked.count >= 4 || now - [c[@"at"] doubleValue] > 3600) break;
        [picked addObject:c];
        [titles addObject:[NSString stringWithFormat:@"%@ $%.0f %@", hm([c[@"at"] doubleValue]), [c[@"amt"] doubleValue], c[@"shop"] ?: @""]];
    }
    [titles addObject:@"用最新截圖的時間"]; [titles addObject:@"返回"];
    [self list:titles pick:^(NSUInteger i){
        if (i == 0) [self startAt:nowEpoch() shop:nil how:@""];
        else if (i <= picked.count) { NSDictionary *c = picked[i - 1]; [self startAt:[c[@"at"] doubleValue] shop:c[@"shop"] how:@"存底："]; }
        else if (i == picked.count + 1) [self fromScreenshot];
    }];
}
- (void)fromScreenshot {
    PHAuthorizationStatus st = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
    if (st == PHAuthorizationStatusNotDetermined) {
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelReadWrite handler:^(PHAuthorizationStatus s){}];
        [self say:@"先允許看照片，再按一次"]; return;
    }
    PHFetchOptions *o = [PHFetchOptions new];
    o.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"creationDate" ascending:NO]];
    o.fetchLimit = 1;
    o.predicate = [NSPredicate predicateWithFormat:@"(mediaSubtypes & %lu) != 0", (unsigned long)PHAssetMediaSubtypePhotoScreenshot];
    PHAsset *a = [PHAsset fetchAssetsWithMediaType:PHAssetMediaTypeImage options:o].firstObject;
    double ts = a.creationDate.timeIntervalSince1970;
    if (!a || nowEpoch() - ts > 3 * 3600) { [self say:@"找不到 3 小時內的截圖"]; return; }
    [self startAt:ts shop:[self shopNear:ts] how:@"截圖："];
}
// ---------- 前景與接單偵測 ----------
- (void)beat {
    if (self.busy || self.peeking) return;
    BOOL away = !uberFront();
    if (away && !self.away) { [self closeMenu]; [self closeSettings]; [self dismiss]; }
    self.away = away;
    self.win.hidden = away && !self.trips.count; // 別的 App：沒在計時就整個收起
    if (++self.beats % 4 == 0) { [self tick]; if (!away) [self peek]; }
}
- (void)peek { // 剛看過派單卡：畫面出現那家店名（沒有接受鈕）兩次＝接了
    NSDictionary *p = self.pending;
    if (!p || ![p[@"shop"] length] || nowEpoch() - [p[@"at"] doubleValue] > 180) return;
    if (!self.box.hidden || self.menu || self.settings) return;
    UPShot f = (UPShot)dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
    if (!f) return;
    self.peeking = YES;
    self.names.hidden = YES; // 不要讀到自己寫的店名
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{
        __attribute__((objc_precise_lifetime)) UIImage *shot = f();
        self.names.hidden = !self.trips.count;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            BOOL seen = NO;
            @autoreleasepool { seen = UPPickupSeen(readText(shot), p[@"shop"]); }
            dispatch_async(dispatch_get_main_queue(), ^{
                self.peeking = NO;
                if (self.pending != p) return;
                self.hits = seen ? self.hits + 1 : 0;
                if (self.hits >= 2) [self startAt:[p[@"at"] doubleValue] shop:p[@"shop"] how:@"自動："];
            });
        });
    });
}
- (void)closeFloat { self.closed = YES; [self closeSettings]; [self closeMenu]; [self dismiss]; [self apply]; [self save]; }
- (void)restore:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    self.closed = NO; [self apply]; [self save];
}
- (UIButton *)panelButton:(NSString *)title frame:(CGRect)f action:(SEL)a {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = f;
    b.layer.cornerRadius = 12;
    b.backgroundColor = [UIColor colorWithWhite:0.3 alpha:1];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:22];
    [b setTitle:title forState:UIControlStateNormal];
    [b addTarget:self action:a forControlEvents:UIControlEventTouchUpInside];
    [self.settings addSubview:b];
    return b;
}
- (UILabel *)valueLabel:(CGRect)f {
    UILabel *l = [[UILabel alloc] initWithFrame:f];
    l.textColor = UIColor.whiteColor;
    l.font = [UIFont boldSystemFontOfSize:22];
    l.textAlignment = NSTextAlignmentCenter;
    [self.settings addSubview:l];
    return l;
}
- (void)openSettings {
    [self closeMenu];
    [self dismiss];
    [self closeSettings];
    CGFloat w = UIScreen.mainScreen.bounds.size.width - 40;
    self.settings = [[UIView alloc] initWithFrame:CGRectMake(20, 100, w, 232)];
    self.settings.backgroundColor = [UIColor colorWithWhite:0 alpha:0.92];
    self.settings.layer.cornerRadius = 16;
    SEL down[] = { @selector(uberDown), @selector(gapDown) };
    SEL up[] = { @selector(uberUp), @selector(gapUp) };
    for (int i = 0; i < 2; i++) {
        CGFloat y = 12 + i * 60;
        [self panelButton:(i == 0 ? @"−5" : @"−1") frame:CGRectMake(12, y, 64, 48) action:down[i]];
        [self panelButton:(i == 0 ? @"+5" : @"+1") frame:CGRectMake(w - 76, y, 64, 48) action:up[i]];
        UILabel *l = [self valueLabel:CGRectMake(80, y, w - 160, 48)];
        l.adjustsFontSizeToFitWidth = YES;
        if (i == 0) self.uberLabel = l; else self.gapLabel = l;
    }
    [self panelButton:@"恢復預設" frame:CGRectMake(12, 132, w - 24, 40) action:@selector(defaults)];
    [self panelButton:@"完成" frame:CGRectMake(12, 180, w - 24, 40) action:@selector(closeSettings)];
    [self.button.superview addSubview:self.settings];
    [self refreshSettings];
}
- (void)refreshSettings {
    self.uberLabel.text = [NSString stringWithFormat:@"門檻起點 %.0f", gSet.uber];
    self.gapLabel.text = [NSString stringWithFormat:@"空窗估 %.0f 分", gSet.gap];
}
- (void)change:(double)u gap:(double)g {
    gSet.uber += u; gSet.gap += g;
    gSet = UPClamp(gSet);
    [self refreshSettings]; [self tick]; [self save];
}
- (void)uberDown { [self change:-5 gap:0]; }
- (void)uberUp { [self change:5 gap:0]; }
- (void)gapDown { [self change:0 gap:-1]; }
- (void)gapUp { [self change:0 gap:1]; }
- (void)defaults {
    gSet = UPDefaults(); gSet.mode = UPModeUber;
    [self change:0 gap:0];
}
- (void)closeSettings { [self.settings removeFromSuperview]; self.settings = nil; }
- (UIButton *)mark:(NSString *)title slot:(int)i { // 小條下面一排，右邊留給浮標
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    CGFloat w = (UIScreen.mainScreen.bounds.size.width - 92 - 18) / 4;
    b.frame = CGRectMake(8 + i * (w + 6), 150, w, 32);
    b.layer.cornerRadius = 8;
    b.backgroundColor = [UIColor colorWithWhite:0.25 alpha:0.95];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [b setTitle:title forState:UIControlStateNormal];
    [b addTarget:self action:@selector(record:) forControlEvents:UIControlEventTouchUpInside];
    b.hidden = YES;
    return b;
}
- (void)fit { // 浮框貼著狀態列下緣，高度剛好包住文字
    CGRect f = self.box.frame;
    f.origin.y = MAX(self.win.safeAreaInsets.top, 20) + 2;
    NSAttributedString *a = [self.box attributedTitleForState:UIControlStateNormal];
    CGSize room = CGSizeMake(f.size.width - 78, 400);
    CGFloat h = a ? [a boundingRectWithSize:room options:NSStringDrawingUsesLineFragmentOrigin context:nil].size.height
                  : [[self.box titleForState:UIControlStateNormal] boundingRectWithSize:room options:NSStringDrawingUsesLineFragmentOrigin
                        attributes:@{NSFontAttributeName: self.box.titleLabel.font} context:nil].size.height;
    f.size.height = MAX(ceil(h) + 12, 44);
    self.box.frame = f;
    self.check.frame = CGRectMake(CGRectGetMaxX(f) - 68, f.origin.y + 4, 62, 30);
    for (UIButton *b in @[self.took, self.passed, self.look, self.nav]) {
        CGRect r = b.frame; r.origin.y = CGRectGetMaxY(f) + 4; b.frame = r;
    }
    if (self.adjust) { CGRect r = self.adjust.frame; r.origin.y = CGRectGetMaxY(f) + 40; self.adjust.frame = r; }
}
- (void)expire { // 單卡早就沒了，舊結果不要留在下一張上面
    NSUInteger me = ++self.shown;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (me == self.shown && !self.adjust) [self dismiss];
    });
}
- (void)record:(UIButton *)b { // 不碰 Uber，只寫一行紀錄
    if (!self.cardTime) return;
    [self commitAdjust];
    BOOL saved = logAppend(UPActualLine(stamp(), gSet.mode, self.cardTime, b == self.took));
    self.cardTime = nil;
    if (!saved) { [self say:@"紀錄寫入失敗"]; return; }
    NSDictionary *p = self.pending;
    self.pending = nil;
    if (b == self.took && p) [self startAt:[p[@"at"] doubleValue] shop:p[@"shop"] how:@""]; // 按「我接了」直接開始計時
    else [self dismiss];
}
- (void)openRoute:(UIButton *)b { // 用戶點了才開；不碰 Uber
    NSDictionary *r = self.route;
    if (!r) return;
    NSArray *urls = b == self.nav ? @[UPNavURL(r) ?: @"", UPAppleURL(r) ?: @""]
                                  : @[UPAppURL(self.edited, r) ?: @"", UPWebURL(r) ?: @""];
    [self dismiss]; // 收框，免得蓋住開起來的畫面
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL ok = NO;
        for (NSString *u in urls) if (u.length && (ok = openURLString(u))) break;
        if (!ok) dispatch_async(dispatch_get_main_queue(), ^{ [self say:[@"開不了地圖\n" stringByAppendingString:r[@"to"]]]; });
    });
}
- (void)drag:(UIPanGestureRecognizer *)g {
    CGPoint d = [g translationInView:self.button.superview];
    CGRect b = UIScreen.mainScreen.bounds;
    self.button.center = CGPointMake(MIN(MAX(self.button.center.x + d.x, 30), b.size.width - 30),
                                     MIN(MAX(self.button.center.y + d.y, 60), b.size.height - 50));
    [g setTranslation:CGPointZero inView:self.button.superview];
    [self placeNames];
}
- (int)waited { return (int)(MAX(-self.since.timeIntervalSinceNow, 0) / 60); }
- (void)tick {
    int w = [self waited];
    double start = [self.trips.firstObject[@"start"] doubleValue];
    int run = self.trips.count ? (int)((nowEpoch() - start) / 60) : 0;
    NSString *title = self.trips.count ? [NSString stringWithFormat:self.mini ? @"%d" : @"計時\n%d分", run]
        : self.mini ? [NSString stringWithFormat:@"%d", w] : [NSString stringWithFormat:@"等%d分\n≥%.0f", w, UPThreshold(gSet, w)];
    [self.button setTitle:title forState:UIControlStateNormal];
    self.button.backgroundColor = self.trips.count ? [UIColor colorWithRed:0 green:0.55 blue:0.25 alpha:0.95]
        : w >= 10 ? [UIColor colorWithRed:0.85 green:0.1 blue:0.1 alpha:0.95] // 紅
        : w >= 5 ? [UIColor colorWithRed:0.85 green:0.4 blue:0 alpha:0.95]    // 橘
                 : [UIColor colorWithRed:0 green:0.45 blue:0.9 alpha:0.95];
    NSMutableArray *n = [NSMutableArray array];
    for (NSDictionary *tr in self.trips) [n addObject:tr[@"shop"] ?: hm([tr[@"start"] doubleValue])];
    self.names.text = [n componentsJoinedByString:@"\n"];
    self.names.hidden = !n.count || self.closed;
    [self placeNames];
}
- (void)placeNames {
    CGFloat w = 110, x = MIN(MAX(self.button.center.x - w / 2, 4), UIScreen.mainScreen.bounds.size.width - w - 4);
    self.names.frame = CGRectMake(x, CGRectGetMaxY(self.button.frame) + 2, w, 14 * MIN(MAX(self.trips.count, 1), 3));
}
- (void)reset { // 送完一單或剛上線：長按選單裡點
    [self closeMenu];
    BOOL saved = logAppend(UPResetLine(stamp(), gSet.mode, -self.since.timeIntervalSinceNow));
    self.since = NSDate.date;
    [self tick];
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self say:saved ? [NSString stringWithFormat:@"等單歸零\n門檻 %.0f", UPThreshold(gSet, 0)] : @"等單歸零\n紀錄寫入失敗"];
}
- (void)copyLog:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [self commitAdjust];
    NSString *all = [NSString stringWithContentsOfFile:logPath() encoding:NSUTF8StringEncoding error:NULL];
    if (all) UIPasteboard.generalPasteboard.string = all;
    [self say:all ? @"紀錄已複製\n到備忘錄貼上" : @"還沒有紀錄"];
}
- (NSAttributedString *)render:(UPCard)c judge:(UPJudge)j manual:(BOOL)manual saved:(BOOL)saved {
    NSString *head = j.verdict == UPTake ? @"接" : j.verdict == UPGrey ? @"灰區" : j.verdict == UPSkip ? @"不接" : @"讀不全";
    NSString *amt = c.amount < 0 ? @"?" : [NSString stringWithFormat:@"%.0f", c.amount];
    NSString *min = c.minutes < 0 ? @"?" : [NSString stringWithFormat:@"%.0f", c.minutes];
    NSString *km = c.km < 0 ? @"?" : [NSString stringWithFormat:@"%.1f", c.km];
    NSString *rate = j.rate < 0 ? @"?" : [NSString stringWithFormat:@"%.0f", floor(j.rate + 1e-9)];
    NSString *from = [NSString stringWithFormat:@"（起點%.0f）", gSet.uber];
    NSMutableString *body = [NSMutableString stringWithFormat:@"$%@　%@分　%@公里%@\n時薪%@／門檻%.0f%@%@",
                             amt, min, km, manual ? @"（手調）" : @"", rate, j.threshold, from,
                             j.type == UPTypeNormal ? @"" : [@"　" stringByAppendingString:UPTypeName(j.type)]];
    if (j.shortPass && j.rate < j.threshold - 1e-9) [body appendString:@"　短單直通"];
    if (c.flags) [body appendFormat:@"\n⚠%@%@%@", c.flags & UPFlagStairs ? @" 樓層" : @"",
                  c.flags & UPFlagCash ? @" 收現金" : @"", c.flags & UPFlagNote ? @" 備註" : @""];
    NSString *low = UPFloorWarning(nowEpoch(), c.amount, c.bonus, c.minutes, j.type);
    if (low) [body appendFormat:@"\n⚠%@", low];
    if (!saved) [body appendString:@"\n紀錄寫入失敗"];
    NSMutableParagraphStyle *mid = [NSMutableParagraphStyle new];
    mid.alignment = NSTextAlignmentCenter;
    NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:[head stringByAppendingString:@"\n"]
        attributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:30], NSForegroundColorAttributeName: UIColor.whiteColor,
                     NSParagraphStyleAttributeName: mid}];
    [t appendAttributedString:[[NSAttributedString alloc] initWithString:body
        attributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:15], NSForegroundColorAttributeName: UIColor.whiteColor,
                     NSParagraphStyleAttributeName: mid}]];
    return t;
}
- (void)paint:(UPCard)c manual:(BOOL)manual judge:(UPJudge)j saved:(BOOL)saved {
    [self.box setAttributedTitle:[self render:c judge:j manual:manual saved:saved] forState:UIControlStateNormal];
    self.box.backgroundColor = j.verdict == UPTake ? [UIColor colorWithRed:0 green:0.5 blue:0.2 alpha:0.95]
        : j.verdict == UPGrey ? [UIColor colorWithRed:0.6 green:0.45 blue:0 alpha:0.95]
        : j.verdict == UPSkip ? [UIColor colorWithRed:0.65 green:0.08 blue:0.08 alpha:0.95]
                              : [UIColor colorWithWhite:0 alpha:0.9];
    self.box.hidden = NO;
    [self fit];
}
- (UPJudge)judge:(UPCard)c {
    return UPDecide(nowEpoch(), gSet, c.amount, c.minutes, c.km, UPType(c.addon, c.dbl), self.cardWait);
}
- (void)show:(UPCard)c route:(NSDictionary *)route {
    if (!c.isCard) { [self say:UPText(c)]; return; }
    [self endCard];
    self.card = self.edited = c;
    self.cardWait = self.trips.count ? 0 : -self.since.timeIntervalSinceNow;
    UPJudge j = [self judge:c];
    NSString *at = stamp();
    BOOL saved = logAppend(UPLogLine(at, c.amount, c.minutes, c.km, c.bonus, c.addon, c.flags, gSet, j));
    self.cardTime = at;
    [self paint:c manual:NO judge:j saved:saved];
    self.check.backgroundColor = [UIColor colorWithWhite:0.35 alpha:1];
    self.check.hidden = self.took.hidden = self.passed.hidden = NO;
    [self expire];
    if (j.verdict == UPTake) AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    self.route = route;
    NSMutableDictionary *snap = [NSMutableDictionary dictionaryWithDictionary:@{@"at": @(nowEpoch()), @"amt": @(c.amount), @"min": @(c.minutes), @"km": @(c.km)}];
    if ([route[@"shop"] length]) snap[@"shop"] = route[@"shop"];
    [self.cards addObject:snap]; // 存底：按漏了可以從這裡回推開始時間
    while (self.cards.count > 10) [self.cards removeObjectAtIndex:0];
    [self.cards writeToFile:[kDir stringByAppendingPathComponent:@"cards.plist"] atomically:YES];
    self.pending = snap; self.hits = 0;
    for (UIButton *b in @[self.look, self.nav]) { // 地址沒讀到就變灰
        b.hidden = NO; b.enabled = route != nil; b.alpha = route ? 1 : 0.35;
    }
    [self tick];
}
- (BOOL)amountEdited { return self.edited.amount != self.card.amount || self.edited.bonus != self.card.bonus; }
- (void)toggleAdjust {
    if (self.adjust) { [self closeAdjust]; [self commitAdjust]; return; }
    CGFloat w = self.box.frame.size.width;
    self.adjust = [[UIView alloc] initWithFrame:CGRectMake(8, CGRectGetMaxY(self.box.frame) + 40, w, 120)];
    self.adjust.backgroundColor = [UIColor colorWithWhite:0 alpha:0.92];
    self.adjust.layer.cornerRadius = 14;
    NSArray *titles = @[@"−10", @"−1", @"+1", @"+10"];
    CGFloat xs[] = { 6, 56, w - 104, w - 54 };
    for (int i = 0; i < 8; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(xs[i % 4], 8 + (i / 4) * 56, 48, 48);
        b.tag = i;
        b.layer.cornerRadius = 10;
        b.backgroundColor = [UIColor colorWithWhite:0.3 alpha:1];
        b.titleLabel.font = [UIFont boldSystemFontOfSize:18];
        [b setTitle:titles[i % 4] forState:UIControlStateNormal];
        [b addTarget:self action:@selector(step:) forControlEvents:UIControlEventTouchUpInside];
        [self.adjust addSubview:b];
    }
    for (int i = 0; i < 2; i++) {
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(108, 8 + i * 56, w - 216, 48)];
        l.textColor = UIColor.whiteColor;
        l.font = [UIFont boldSystemFontOfSize:20];
        l.adjustsFontSizeToFitWidth = YES;
        l.textAlignment = NSTextAlignmentCenter;
        [self.adjust addSubview:l];
        if (i == 0) self.origLabel = l; else self.bonusLabel = l;
    }
    [self.box.superview addSubview:self.adjust];
    self.check.backgroundColor = [UIColor colorWithRed:0 green:0.45 blue:0.9 alpha:1];
    [self refreshAdjust];
}
- (void)refreshAdjust {
    double orig, bonus;
    UPSplit(self.edited, &orig, &bonus);
    self.origLabel.text = [NSString stringWithFormat:@"原價 %.0f", orig];
    self.bonusLabel.text = [NSString stringWithFormat:@"加成 %.0f", bonus];
}
- (void)step:(UIButton *)b {
    double d[] = { -10, -1, 1, 10 }, orig, bonus;
    UPSplit(self.edited, &orig, &bonus);
    if (b.tag < 4) orig += d[b.tag % 4]; else bonus += d[b.tag % 4];
    self.edited = UPManual(self.edited, orig, bonus);
    self.dirty = YES;
    [self paint:self.edited manual:[self amountEdited] judge:[self judge:self.edited] saved:YES];
    [self refreshAdjust];
}
- (void)commitAdjust { // 收起或換單時記一行，不是每按一下都記
    if (!self.dirty || !self.cardTime) return;
    UPCard c = self.edited;
    if (logAppend(UPAdjustLine(stamp(), self.cardTime, c.amount, c.minutes, c.km, c.bonus, c.addon, c.flags,
                               gSet, [self judge:c], self.card.amount, self.card.bonus))) self.dirty = NO;
}
- (void)closeAdjust {
    [self.adjust removeFromSuperview];
    self.adjust = nil;
    self.check.backgroundColor = [UIColor colorWithWhite:0.35 alpha:1];
}
- (void)endCard { // 離開目前這張卡的畫面
    [self commitAdjust];
    self.dirty = NO;
    [self closeAdjust];
    self.check.hidden = self.took.hidden = self.passed.hidden = YES;
    self.look.hidden = self.nav.hidden = YES;
}
- (void)dismiss { [self endCard]; self.route = nil; self.box.hidden = YES; }
- (void)say:(NSString *)t {
    [self endCard];
    self.box.backgroundColor = [UIColor colorWithWhite:0 alpha:0.9];
    [self.box setAttributedTitle:nil forState:UIControlStateNormal];
    [self.box setTitle:t forState:UIControlStateNormal];
    self.box.hidden = NO;
    [self fit];
    [self expire];
}
- (void)read {
    [self closeMenu];
    [self closeSettings];
    if (!uberFront()) { [self showMenu]; return; } // 別的 App 不判讀
    if (self.busy || self.peeking) return;
    self.busy = YES;
    [self dismiss]; // 按下就清掉上一張的結果
    self.win.hidden = YES; // 先藏自己，免得讀到自己的字
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 3), dispatch_get_main_queue(), ^{
        UPShot f = (UPShot)dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
        __attribute__((objc_precise_lifetime)) UIImage *shot = f ? f() : nil;
        self.win.hidden = NO;
        if (!shot.CGImage) { self.busy = NO; [self say:f ? @"抓圖失敗" : @"抓圖失敗\n系統沒有這個函式"]; return; }
        [self say:@"讀取中"];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UPCard card = { NO, NO, -1, -1, -1, -1, 0, NO };
            BOOL ok;
            NSDictionary *route = nil;
            @autoreleasepool {
                VNRecognizeTextRequest *req = [VNRecognizeTextRequest new];
                req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
                req.recognitionLanguages = @[@"zh-Hant", @"en-US"];
                req.customWords = @[@"公里", @"分鐘", @"接受", @"基本報酬加成"];
                NSError *err = nil;
                ok = [[[VNImageRequestHandler alloc] initWithCGImage:shot.CGImage options:@{}]
                           performRequests:@[req] error:&err];
                NSMutableString *text = [NSMutableString string]; // 只在記憶體，解析完就丟
                for (VNRecognizedTextObservation *o in req.results) {
                    NSString *s = [o topCandidates:1].firstObject.string;
                    if (s) [text appendFormat:@"%@\n", s];
                }
                if (ok) { card = UPParse(text); route = card.isCard ? UPRouteInfo(text) : nil; }
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                self.busy = NO;
                if (ok) [self show:card route:route]; else [self say:@"辨識失敗"];
            });
        });
    });
}
@end

static UPCtl *gCtl;
static void start(int triesLeft){
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        UPCtl *c = [UPCtl new];
        if ([c attach]) gCtl = c;
        else if (triesLeft > 0) start(triesLeft - 1);
    });
}
%ctor { start(10); }
