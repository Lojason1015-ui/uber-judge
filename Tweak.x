// Uber 判單測試版：按一下讀一次畫面。不點任何東西；紀錄只寫數字，不寫姓名地址。
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <AudioToolbox/AudioToolbox.h>
#import <Photos/Photos.h>
#import <dlfcn.h>
#import <spawn.h>
#import <sys/wait.h>
#import <roothide.h>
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

@interface SBLockScreenManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isUILocked;
@end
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
    req.customWords = @[@"公里", @"分鐘", @"接受", @"配對", @"基本報酬加成"];
    if (!shot.CGImage || ![[[VNImageRequestHandler alloc] initWithCGImage:shot.CGImage options:@{}] performRequests:@[req] error:NULL]) return nil;
    NSMutableString *text = [NSMutableString string];
    for (VNRecognizedTextObservation *o in req.results) {
        NSString *s = [o topCandidates:1].firstObject.string;
        if (s) [text appendFormat:@"%@\n", s];
    }
    return text;
}
static NSString *UPCardKey(UPCard c){ return [NSString stringWithFormat:@"%.0f/%.0f/%.1f", c.amount, c.minutes, c.km]; }
static NSString *const kDir = @"/var/mobile/Documents/UberJudge";
static double gDelay = 8; // 雙單／加單拖延分鐘（用戶估 5～10），設定頁可調
static double gFat = 282, gNormal = 250.2; // 跟熊貓同一套門檻，設定頁可調
static NSTimeInterval nowEpoch(void){ return NSDate.date.timeIntervalSince1970; }
static NSString *stamp(void){
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [f stringFromDate:NSDate.date];
}
static NSString *logPath(void){ return [kDir stringByAppendingPathComponent:@"log-v028-3.csv"]; }
static NSString *payPath(void){ return [kDir stringByAppendingPathComponent:@"pay.csv"]; } // 薪水紀錄：不自動刪
static BOOL payAppend(NSArray *orders){
    [NSFileManager.defaultManager createDirectoryAtPath:kDir withIntermediateDirectories:YES attributes:nil error:NULL];
    if (![NSFileManager.defaultManager fileExistsAtPath:payPath()] &&
        ![[UPPayHeader stringByAppendingString:@"\n"] writeToFile:payPath() atomically:YES encoding:NSUTF8StringEncoding error:NULL]) return NO;
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:payPath()];
    if (!h) return NO;
    [h seekToEndOfFile];
    BOOL ok = YES;
    for (NSDictionary *o in orders)
        ok = [h writeData:[[UPPayRow(o) stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding] error:NULL] && ok;
    [h closeFile];
    return ok;
}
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
@property(nonatomic, strong) UIButton *button, *box;
@property(nonatomic) BOOL slowDue;
@property(nonatomic) BOOL busy, mini, closed; // 縮小／關閉（只是藏起來）
@property(nonatomic, strong) UIButton *tab;    // 關閉後右邊的小條，長按叫回
@property(nonatomic, strong) UIView *menu, *settings;
@property(nonatomic, strong) UILabel *fatLabel, *normalLabel, *names;
@property(nonatomic, strong) UILabel *delayLabel;
@property(nonatomic, strong) NSMutableArray *cards, *trips; // 最近派單（存底）、計時中
@property(nonatomic, strong) NSMutableArray *done, *rests;  // 24 小時內送完的單、暫停區間
@property(nonatomic) double online, alerted;                // 連續上線起點（0＝沒在算）、上次提醒
@property(nonatomic, strong) NSDictionary *pending;         // 等著看有沒有接單的那張
@property(nonatomic, strong) NSString *firstRead;      // 派單卡第一次讀到的值，要再讀到一樣的才判
@property(nonatomic) double since30;                  // 這次浮框從何時開始出現
@property(nonatomic) int font;                          // 字體大小 0/1/2
@property(nonatomic) double shift, seen;                  // 這一班從何時起、最後一次派單
@property(nonatomic, strong) UIView *viewer;          // 看原圖時
@property(nonatomic) BOOL dotBig;
@property(nonatomic) double dotAlpha;
@property(nonatomic, strong) UIView *preview;
@property(nonatomic) BOOL dot;                          // 平常只剩淡黑點
@property(nonatomic) int hits, beats;
@property(nonatomic) BOOL onTrip;                          // 畫面是取餐／外送中：不算等單
@property(nonatomic) BOOL away, peeking, manualOnly; // manualOnly＝關掉自動判單
@property(nonatomic, strong) NSString *lastKey;      // 目前畫面上已判過的卡
@property(nonatomic) int gone;                       // 連續幾次沒看到卡
@property(nonatomic) NSUInteger shown;            // 第幾次顯示，逾時收框用
@property(nonatomic, strong) UIButton *look, *nav; // 查門牌／導航
@property(nonatomic, strong) NSDictionary *route;  // 店名、送餐地址；只在記憶體
@property(nonatomic) UPCard card;
@property(nonatomic) double boxY; // 用戶拖過的判單框高度；0＝沒拖過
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
    [self.button addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapButton)]]; // 輕點：縮成黑點／展開
    self.button.accessibilityLabel = @"UberJudge";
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
    self.box.contentEdgeInsets = UIEdgeInsetsMake(4, 8, 4, 8);
#pragma clang diagnostic pop
    self.box.hidden = YES;
    [self.box addTarget:self action:@selector(vanish) forControlEvents:UIControlEventTouchUpInside];
    [self.box addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyLog:)]];
    [self.box addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dragBox:)]];
    [root addSubview:self.box];
    self.look = [self mark:@"查門牌" slot:0];
    self.nav = [self mark:@"導航" slot:1];
    for (UIButton *b in @[self.look, self.nav]) [root addSubview:b];
    self.tab = [UIButton buttonWithType:UIButtonTypeCustom];
    self.tab.frame = CGRectMake(UIScreen.mainScreen.bounds.size.width - 14, 160, 14, 60);
    self.tab.layer.cornerRadius = 6;
    self.tab.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.5];
    [self.tab addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(restore:)]];
    [root addSubview:self.tab];
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:uiPath()];
    self.mini = [saved[@"mini"] boolValue];
    self.dotBig = [saved[@"dotBig"] boolValue]; self.dotAlpha = UPDotAlpha([saved[@"dotAlpha"] doubleValue]);
    self.font = saved[@"font"] ? [saved[@"font"] intValue] : 1;
    self.closed = [saved[@"closed"] boolValue];
    self.manualOnly = [saved[@"manual"] boolValue];
    self.boxY = [saved[@"boxY"] doubleValue];
    if (saved[@"delay"]) gDelay = MIN(MAX([saved[@"delay"] doubleValue], 0), 30);
    if ([saved[@"fat"] doubleValue] >= 100) gFat = [saved[@"fat"] doubleValue];
    if ([saved[@"normal"] doubleValue] >= 100) gNormal = MIN([saved[@"normal"] doubleValue], gFat);
    if (gFat == 280 && gNormal == 250) { gFat = 282; gNormal = 250.2; } // 舊預設改成跟熊貓同一套（每分鐘 4.70）
    self.names = [UILabel new]; // 計時中的店名
    self.names.font = [UIFont boldSystemFontOfSize:11];
    self.names.textColor = UIColor.whiteColor;
    self.names.backgroundColor = [UIColor colorWithWhite:0 alpha:0.7];
    self.names.textAlignment = NSTextAlignmentCenter;
    self.names.numberOfLines = 3;
    self.names.userInteractionEnabled = YES;
    [self.names addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(vanish)]];
    [root addSubview:self.names];
    [root bringSubviewToFront:self.button]; // 浮標永遠點得到
    self.cards = [NSMutableArray arrayWithContentsOfFile:[kDir stringByAppendingPathComponent:@"cards.plist"]] ?: [NSMutableArray array];
    self.trips = [NSMutableArray arrayWithContentsOfFile:[kDir stringByAppendingPathComponent:@"trips.plist"]] ?: [NSMutableArray array];
    self.since = NSDate.date;
    self.done = [NSMutableArray arrayWithContentsOfFile:[kDir stringByAppendingPathComponent:@"done.plist"]] ?: [NSMutableArray array];
    if (self.done.count && ![NSFileManager.defaultManager fileExistsAtPath:payPath()]) payAppend(self.done); // 升級：先把還在的 7 天抄進薪水紀錄
    self.rests = [NSMutableArray array];
    NSDictionary *clk = [NSDictionary dictionaryWithContentsOfFile:[kDir stringByAppendingPathComponent:@"clock.plist"]];
    for (NSArray *r in clk[@"rests"]) [self.rests addObject:r];
    self.shift = [clk[@"shift"] doubleValue]; self.seen = [clk[@"seen"] doubleValue];
    self.online = [clk[@"on"] doubleValue]; self.alerted = [clk[@"alerted"] doubleValue];
    self.dot = YES;
    [self apply];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(beat) userInfo:nil repeats:YES];
    [NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(front) userInfo:nil repeats:YES]; // 切 App 立刻收
    self.win.hidden = NO;
    [self save];
    return YES;
}
- (void)save {
    [NSFileManager.defaultManager createDirectoryAtPath:kDir withIntermediateDirectories:YES attributes:nil error:NULL];
    [@{@"dotBig": @(self.dotBig), @"dotAlpha": @(self.dotAlpha), @"mini": @(self.mini), @"font": @(self.font), @"closed": @(self.closed), @"fat": @(gFat), @"normal": @(gNormal), @"manual": @(self.manualOnly), @"boxY": @(self.boxY), @"delay": @(gDelay)}
        writeToFile:uiPath() atomically:YES];
}
- (void)apply { // 依兩個開關更新外觀
    CGPoint at = self.button.center;
    CGFloat k = UPScale(self.font);
    CGFloat d = self.dot ? 44 : (self.mini ? 36 : 60) * k; // 黑點：觸控範圍 44
    self.button.titleLabel.font = [UIFont boldSystemFontOfSize:14 * k];
    self.names.font = [UIFont boldSystemFontOfSize:11 * k];
    self.box.titleLabel.font = [UIFont boldSystemFontOfSize:15 * k];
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
    CGFloat row = UPRowHeight(titles.count, b.size.height), h = titles.count * row;
    CGFloat x = MIN(MAX(self.button.center.x - 100, 8), b.size.width - 208);
    CGFloat y = MAX(MIN(CGRectGetMaxY(self.button.frame) + 6, b.size.height - h - 40), 50);
    self.menu = [[UIView alloc] initWithFrame:CGRectMake(x, y, 200, h)];
    for (NSUInteger i = 0; i < titles.count; i++) {
        UIButton *m = [UIButton buttonWithType:UIButtonTypeCustom];
        m.frame = CGRectMake(0, i * row, 200, row - 3);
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
    if (uberFront()) { [titles addObject:@"判讀這張"]; [acts addObject:^{ [self read]; }]; } // 原本是輕點浮標
    for (NSDictionary *tr in self.trips) {
        [titles addObject:[NSString stringWithFormat:@"送達 %@ %.0f分", tr[@"shop"] ?: hm([tr[@"start"] doubleValue]), floor((now - [tr[@"start"] doubleValue]) / 60)]];
        [acts addObject:^{ [self endTrip:tr done:YES]; }];
    }
    [titles addObject:@"複製今日薪水"]; [acts addObject:^{ [self copyPay]; }];
    [titles addObject:@"看派單原圖"]; [acts addObject:^{ [self showShots:0]; }];
    [titles addObject:@"開始計時"]; [acts addObject:^{ [self chooseStart]; }];
    if (self.resting) { [titles addObject:@"上線"]; [acts addObject:^{ [self resume]; }]; }
    else { [titles addObject:@"暫停休息"]; [acts addObject:^{ [self pause]; }]; }
    if (self.trips.count) { NSDictionary *last = self.trips.lastObject; [titles addObject:@"取消最後一筆計時"]; [acts addObject:^{ [self endTrip:last done:NO]; }]; }
    [titles addObject:self.manualOnly ? @"自動判單：關（點一下開）" : @"自動判單：開（點一下關）"];
    [acts addObject:^{ self.manualOnly = !self.manualOnly; [self save]; [self say:self.manualOnly ? @"改成長按選「判讀這張」才判" : @"自動判單已開"]; }];
    [titles addObject:self.mini ? @"浮標放大" : @"浮標縮小"]; [acts addObject:^{ [self toggleMini]; }]; // 原本是雙擊
    [titles addObject:[NSString stringWithFormat:@"字體：%@（點一下換）", @[@"標準", @"大", @"特大"][MIN(MAX(self.font, 0), 2)]]];
    [acts addObject:^{ self.font = (self.font + 1) % 3; [self save]; [self apply]; [self say:[NSString stringWithFormat:@"字體：%@", @[@"標準", @"大", @"特大"][self.font]]]; }];
    [titles addObject:@"浮標設定"]; [acts addObject:^{ [self openLook]; }];
    [titles addObject:@"設定"]; [acts addObject:^{ [self openSettings]; }];
    [titles addObject:@"關閉浮標"]; [acts addObject:^{ [self closeFloat]; }];
    [titles addObject:@"🔄 重啟 SpringBoard"]; [acts addObject:^{ [self confirm:@"確定重啟 SpringBoard" then:^{ exit(0); }]; }]; // launchd 會自動拉起來
    [titles addObject:@"🔁 重啟使用者空間"]; [acts addObject:^{ [self confirm:@"確定重啟使用者空間" then:^{ [self rebootUserspace]; }]; }];
    [titles addObject:@"取消"]; [acts addObject:^{}];
    [self list:titles pick:^(NSUInteger i){ ((void (^)(void))acts[i])(); }];
}
- (void)confirm:(NSString *)yes then:(void (^)(void))go { // 重啟要點兩下，免得跑單中誤觸
    [self list:@[yes, @"取消"] pick:^(NSUInteger i){ if (i == 0) { [self save]; [self saveTrips]; go(); } }];
}
- (void)rebootUserspace {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        const char *path = jbroot("/usr/libexec/ujreboot");
        char *const argv[] = { (char *)"ujreboot", NULL };
        pid_t pid = 0; int status = 0;
        BOOL ok = posix_spawn(&pid, path, NULL, NULL, argv, NULL) == 0 && waitpid(pid, &status, 0) == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0;
        if (!ok) dispatch_async(dispatch_get_main_queue(), ^{ [self say:@"重啟使用者空間失敗\n請用 Dopamine 按"]; });
    });
}
// ---------- 一小時倒數、暫停、12 小時 ----------
- (BOOL)resting { return self.rests.count && [self.rests.lastObject[1] doubleValue] <= 0; }
- (void)saveClock {
    [NSFileManager.defaultManager createDirectoryAtPath:kDir withIntermediateDirectories:YES attributes:nil error:NULL];
    [@{@"shift": @(self.shift), @"seen": @(self.seen), @"on": @(self.online), @"alerted": @(self.alerted), @"rests": self.rests}
        writeToFile:[kDir stringByAppendingPathComponent:@"clock.plist"] atomically:YES];
    [self.done writeToFile:[kDir stringByAppendingPathComponent:@"done.plist"] atomically:YES];
}
- (void)touchShift { self.shift = UPShiftStart(self.shift, self.seen, nowEpoch()); self.seen = nowEpoch(); [self saveClock]; }
- (void)goOnline { [self touchShift]; if (self.online <= 0 && !self.resting) { self.online = nowEpoch(); self.alerted = 0; [self saveClock]; } }
- (void)pause {
    if (self.resting) return;
    [self.rests addObject:@[@(nowEpoch()), @0]];
    while (self.rests.count > 30) [self.rests removeObjectAtIndex:0];
    self.online = 0; self.pending = nil;
    [self saveClock]; [self tick];
    [self say:@"休息中\n計時停住，長按浮標→上線"];
}
- (void)resume {
    if (!self.resting) return;
    NSArray *r = self.rests.lastObject;
    self.rests[self.rests.count - 1] = @[r[0], @(nowEpoch())];
    self.since = NSDate.date; // 等單從現在算
    [self goOnline]; [self saveClock]; [self tick];
    [self say:@"已上線"];
}
- (NSString *)hourLine { // 時薪一行：最近一小時、只算基本金額
    NSMutableArray *o = [NSMutableArray array], *offers = [NSMutableArray array];
    for (NSDictionary *t in [self.done arrayByAddingObjectsFromArray:self.trips])
        [o addObject:@{@"ts": t[@"start"], @"amt": t[@"amt"] ?: @0, @"min": t[@"min"] && t[@"end"] ? t[@"min"] : @0}];
    for (NSDictionary *c in self.cards) [offers addObject:c[@"at"]];
    return UPPaceLine(o, offers, self.rests, self.shift, nowEpoch(), gFat, gNormal);
}
- (void)forceRest { // 沒按暫停連續 12 小時：之後每小時提醒一次
    if (self.online <= 0 || self.resting) return;
    double h = (nowEpoch() - self.online) / 3600;
    if (h < 12 || nowEpoch() - self.alerted < 3600) return;
    self.alerted = nowEpoch(); [self saveClock];
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    typedef SInt32 (*Notice)(CFTimeInterval, CFOptionFlags, CFURLRef, CFURLRef, CFURLRef, CFStringRef, CFStringRef, CFStringRef);
    Notice notice = (Notice)dlsym(RTLD_DEFAULT, "CFUserNotificationDisplayNotice");
    NSString *msg = [NSString stringWithFormat:@"已連續上線 %.0f 小時，請停車休息，長按浮標→暫停休息。", floor(h)];
    if (notice) notice(0, 0, NULL, NULL, NULL, CFSTR("強制休息提醒"), (__bridge CFStringRef)msg, CFSTR("好"));
}
// ---------- 計時 ----------
- (void)saveTrips {
    [NSFileManager.defaultManager createDirectoryAtPath:kDir withIntermediateDirectories:YES attributes:nil error:NULL];
    [self.trips writeToFile:[kDir stringByAppendingPathComponent:@"trips.plist"] atomically:YES];
}
- (void)startAt:(double)start shop:(NSString *)shop amt:(double)amt min:(double)min card:(NSDictionary *)card how:(NSString *)how {
    if (self.resting) [self resume];
    [self goOnline];
    NSMutableDictionary *tr = [NSMutableDictionary dictionaryWithObject:@(start) forKey:@"start"];
    if (shop.length) tr[@"shop"] = shop;
    if (amt > 0) tr[@"amt"] = @(amt);
    if (min > 0) tr[@"min"] = @(min);
    if (card[@"bonus"]) tr[@"bonus"] = card[@"bonus"];
    tr[@"type"] = card[@"type"] ?: @0;
    [self.trips addObject:tr];
    [self saveTrips];
    logAppend(UPTripLine(stamp(), @"開始", UPModeUber, (nowEpoch() - start) / 60));
    self.pending = nil; self.since = NSDate.date;
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self tick];
    [self say:[NSString stringWithFormat:@"%@開始計時 %@\n從 %@ 算", how, shop ?: @"（沒讀到店名）", hm(start)]];
}
- (void)endTrip:(NSDictionary *)tr done:(BOOL)done {
    double m = (nowEpoch() - [tr[@"start"] doubleValue]) / 60;
    BOOL kept = YES;
    if (done) {
        NSMutableDictionary *o = [NSMutableDictionary dictionaryWithDictionary:@{@"start": tr[@"start"], @"amt": tr[@"amt"] ?: @0, @"min": @(m), @"end": @(nowEpoch()), @"est": @NO, @"type": tr[@"type"] ?: @0}];
        if (tr[@"bonus"]) o[@"bonus"] = tr[@"bonus"];
        [self.done addObject:o];
        kept = payAppend(@[o]);
    }
    while (self.done.count && [self.done.firstObject[@"start"] doubleValue] < nowEpoch() - 7 * 86400) [self.done removeObjectAtIndex:0];
    [self.trips removeObject:tr];
    [self saveTrips]; [self saveClock];
    logAppend(UPTripLine(stamp(), done ? @"送達" : @"取消", UPModeUber, m));
    self.since = NSDate.date;
    [self tick];
    [self say:done ? [NSString stringWithFormat:@"送達 %@\n用了 %.0f 分\n%@", tr[@"shop"] ?: @"", floor(m), kept ? [self hourLine] ?: @"" : @"薪水紀錄沒寫進去"] : @"已取消計時"];
}
- (NSDictionary *)cardNear:(double)t {
    for (NSDictionary *c in self.cards.reverseObjectEnumerator)
        if (!c[@"gone"] && fabs([c[@"at"] doubleValue] - t) < 300) return c;
    return nil;
}
- (void)chooseStart { // 沒自動抓到接單時：現在、存底派單卡、或截圖時間
    NSMutableArray *titles = [NSMutableArray arrayWithObject:@"現在開始"], *picked = [NSMutableArray array];
    double now = nowEpoch();
    for (NSDictionary *c in self.cards.reverseObjectEnumerator) {
        if (c[@"gone"]) continue;
        if (picked.count >= 4 || now - [c[@"at"] doubleValue] > 3600) break;
        [picked addObject:c];
        [titles addObject:[NSString stringWithFormat:@"%@ $%.0f %@", hm([c[@"at"] doubleValue]), [c[@"amt"] doubleValue], c[@"shop"] ?: @""]];
    }
    [titles addObject:@"用最新截圖的時間"]; [titles addObject:@"返回"];
    [self list:titles pick:^(NSUInteger i){
        if (i == 0) { NSDictionary *c = [self cardNear:nowEpoch()]; [self startAt:nowEpoch() shop:c[@"shop"] amt:[c[@"amt"] doubleValue] min:[c[@"min"] doubleValue] card:c how:@""]; }
        else if (i <= picked.count) { NSDictionary *c = picked[i - 1]; [self startAt:[c[@"at"] doubleValue] shop:c[@"shop"] amt:[c[@"amt"] doubleValue] min:[c[@"min"] doubleValue] card:c how:@"存底："]; }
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
    NSDictionary *c = [self cardNear:ts];
    [self startAt:ts shop:c[@"shop"] amt:[c[@"amt"] doubleValue] min:[c[@"min"] doubleValue] card:c how:@"截圖："];
}
// ---------- 前景與接單偵測 ----------
// 浮框只在 Uber 前景（且沒鎖屏）顯示；計時看的是開始時間，藏起來照算
- (void)front {
    if (self.busy && uberFront()) return; // 手動抓圖時自己藏、自己放回
    SBLockScreenManager *lock = [NSClassFromString(@"SBLockScreenManager") sharedInstance];
    BOOL on = uberFront() && ![lock isUILocked];
    if (!on) self.since30 = 0; // 切回只留黑點，不自己跳出來
    self.win.hidden = !on;
    if (!on) [self.viewer removeFromSuperview];
    BOOL dot = !UPShow(on, self.since30, nowEpoch(), self.menu || self.settings || self.viewer.superview);
    if (dot != self.dot) { self.dot = dot; if (dot) [self dismiss]; [self apply]; }
}
// 輕點任何浮框：縮成淡黑點；點黑點展開 30 秒
- (void)vanish { [self closeMenu]; [self closeSettings]; [self dismiss]; self.since30 = 0; [self front]; }
- (void)tapButton { if (self.dot) { self.since30 = nowEpoch(); [self front]; } else [self vanish]; }
- (void)beat {
    [self forceRest];
    if (self.busy) return;
    BOOL away = !uberFront();
    if (away && !self.away) { [self closeMenu]; [self closeSettings]; [self dismiss]; }
    self.away = away;
    [self front];
    BOOL slow = ++self.beats % 3 == 0;
    if (slow) [self tick];
    // 新派單每秒找一次；接單偵測、收框照舊 3 秒一次。上一輪還沒讀完就等下一秒
    if (!away && !self.peeking && !self.manualOnly && !self.closed) { if (slow) self.slowDue = YES; [self scan]; }
}
// ---------- 派單原圖：一看到就存，留 7 天，事後對單用 ----------
static NSString *shotDir(void){ return [kDir stringByAppendingPathComponent:@"shots"]; }
static void saveShot(UIImage *img, UPCard c){ // 背景執行緒呼叫
    if (!img) return;
    static NSString *lastSig; static double lastAt;
    NSString *sig = UPCardKey(c);
    @synchronized (shotDir()) {
        if ([sig isEqualToString:lastSig] && nowEpoch() - lastAt < 60) return; // 同一張不重複存
        NSDateFormatter *f = [NSDateFormatter new];
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; f.dateFormat = @"MMdd-HHmmss";
        NSFileManager *fm = NSFileManager.defaultManager;
        [fm createDirectoryAtPath:shotDir() withIntermediateDirectories:YES attributes:nil error:NULL];
        NSData *d = UIImageJPEGRepresentation(img, 0.6);
        if (![d writeToFile:[shotDir() stringByAppendingPathComponent:UPShotName([f stringFromDate:NSDate.date], c.amount < 0 ? -1 : UPBase(c.amount, MAX(c.bonus, 0)), c.km, c.minutes)] atomically:YES]) return;
        lastSig = sig; lastAt = nowEpoch();
        for (NSString *n in [fm contentsOfDirectoryAtPath:shotDir() error:NULL]) {
            NSString *p = [shotDir() stringByAppendingPathComponent:n];
            NSDate *m = [fm attributesOfItemAtPath:p error:NULL].fileModificationDate;
            if (m && -m.timeIntervalSinceNow > 7 * 86400) [fm removeItemAtPath:p error:NULL];
        }
    }
}
- (void)showShots:(NSUInteger)from { // 新的在前，一頁 8 張
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *all = [[fm contentsOfDirectoryAtPath:shotDir() error:NULL] ?: @[] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b){
        NSDate *da = [fm attributesOfItemAtPath:[shotDir() stringByAppendingPathComponent:a] error:NULL].fileModificationDate;
        NSDate *db = [fm attributesOfItemAtPath:[shotDir() stringByAppendingPathComponent:b] error:NULL].fileModificationDate;
        return [db compare:da]; }];
    if (!all.count) { [self say:@"還沒有存到派單圖"]; return; }
    NSMutableArray *titles = [NSMutableArray array], *files = [NSMutableArray array];
    for (NSUInteger i = from; i < all.count && files.count < 8; i++) {
        NSString *label = UPShotLabel(all[i]);
        if (label) { [titles addObject:label]; [files addObject:all[i]]; }
    }
    if (from + 8 < all.count) [titles addObject:@"更早的"];
    NSMutableArray *loose = [NSMutableArray array];
    NSArray *took = [self.done arrayByAddingObjectsFromArray:self.trips];
    for (NSString *n in all) {
        NSDate *m = [fm attributesOfItemAtPath:[shotDir() stringByAppendingPathComponent:n] error:NULL].fileModificationDate;
        if (m && !UPShotTaken(took, m.timeIntervalSince1970)) [loose addObject:n];
    }
    NSUInteger wipe = NSNotFound;
    if (loose.count) { wipe = titles.count; [titles addObject:[NSString stringWithFormat:@"清掉沒接的（%lu張）", (unsigned long)loose.count]]; }
    [titles addObject:@"取消"];
    [self list:titles pick:^(NSUInteger i){
        if (i == wipe) [self confirm:[NSString stringWithFormat:@"刪掉沒接的%lu張（含沒補記的）", (unsigned long)loose.count] then:^{ [self dropShots:loose]; [self showShots:0]; }];
        else if (i < files.count) [self viewShot:[shotDir() stringByAppendingPathComponent:files[i]]];
        else if (from + 8 < all.count && i == files.count) [self showShots:from + 8];
    }];
}
- (void)dropShots:(NSArray *)names { // 刪原圖；那張卡的紀錄只留時間（算進單量用）
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *n in names) {
        NSString *p = [shotDir() stringByAppendingPathComponent:n];
        double ts = [fm attributesOfItemAtPath:p error:NULL].fileModificationDate.timeIntervalSince1970;
        for (NSUInteger i = 0; i < self.cards.count; i++)
            if (fabs([self.cards[i][@"at"] doubleValue] - ts) < 30) self.cards[i] = @{@"at": self.cards[i][@"at"], @"gone": @YES};
        [fm removeItemAtPath:p error:NULL];
    }
    [self.cards writeToFile:[kDir stringByAppendingPathComponent:@"cards.plist"] atomically:YES];
}
- (void)viewShot:(NSString *)path { // 全螢幕看原圖，點一下關
    UIImage *img = [UIImage imageWithContentsOfFile:path];
    if (!img) return;
    UIButton *v = [UIButton buttonWithType:UIButtonTypeCustom];
    v.frame = UIScreen.mainScreen.bounds;
    v.backgroundColor = UIColor.blackColor;
    [v setImage:img forState:UIControlStateNormal];
    v.imageView.contentMode = UIViewContentModeScaleAspectFit;
    v.contentHorizontalAlignment = UIControlContentHorizontalAlignmentFill;
    v.contentVerticalAlignment = UIControlContentVerticalAlignmentFill;
    [self.viewer removeFromSuperview]; self.viewer = v; // 看圖時不掃畫面，免得把舊圖當新派單
    __weak UIButton *old = v;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 90 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [old removeFromSuperview]; });
    __weak UIButton *weakV = v;
    [v addAction:[UIAction actionWithHandler:^(UIAction *a){ [weakV removeFromSuperview]; }] forControlEvents:UIControlEventTouchUpInside];
    NSArray *p = [[path.lastPathComponent stringByDeletingPathExtension] componentsSeparatedByString:@"_"];
    double ts = [[NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL].fileModificationDate timeIntervalSince1970];
    double amt = p.count == 4 ? MAX([p[1] doubleValue], 0) : 0, min = p.count == 4 ? MAX([p[3] doubleValue], 0) : 0;
    CGRect s = v.bounds;
    NSArray *names = @[@"用這張開始計時", @"補記這單（已送完）", @"刪這張"];
    for (NSUInteger i = 0; i < names.count; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(16, s.size.height - 196 + i * 56, s.size.width - 32, 48);
        b.layer.cornerRadius = 10;
        b.backgroundColor = [UIColor colorWithRed:0 green:0.45 blue:0.9 alpha:0.97];
        b.titleLabel.font = [UIFont boldSystemFontOfSize:18];
        [b setTitle:names[i] forState:UIControlStateNormal];
        [b addAction:[UIAction actionWithHandler:^(UIAction *a){ [weakV removeFromSuperview]; if (i == 2) [self confirm:@"刪掉這張（救不回來）" then:^{ [self dropShots:@[path.lastPathComponent]]; [self showShots:0]; }];
            else [self addFromShot:ts amt:amt min:min done:i == 1]; }] forControlEvents:UIControlEventTouchUpInside];
        [v addSubview:b];
    }
    [self.button.superview addSubview:v];
}
- (NSDictionary *)shotCard:(double)ts amt:(double)amt { // 原圖檔名沒有加成和單型，找同一張派單的存底
    for (NSDictionary *c in self.cards.reverseObjectEnumerator)
        if (!c[@"gone"] && fabs([c[@"at"] doubleValue] - ts) < 60 && fabs([c[@"amt"] doubleValue] - amt) < 1) return c;
    return nil;
}
- (void)copyPay { // 近 7 天全複製：昨天忘了貼也補得到
    if (!self.done.count) { [self say:@"還沒有送完的單"]; return; }
    UIPasteboard.generalPasteboard.string = UPPayText(self.done, @"0.9.4");
    NSString *line = UPPayDayLine(self.done, UPPayDay(nowEpoch()));
    [self say:[@"薪水已複製，貼給 AI\n" stringByAppendingString:[line stringByReplacingOccurrencesOfString:@"，" withString:@"\n"]]];
}
- (void)addFromShot:(double)ts amt:(double)amt min:(double)min done:(BOOL)done {
    if (UPNear([self.done arrayByAddingObjectsFromArray:self.trips], ts, amt)) { [self say:@"這單已經記過了"]; return; }
    double age = nowEpoch() - ts;
    if (!done) {
        if (age > 3 * 3600) { [self say:@"超過 3 小時，只能用補記"]; return; }
        [self startAt:ts shop:nil amt:amt min:min card:[self shotCard:ts amt:amt] how:@"原圖："];
        return;
    }
    if (age > 86400) { [self say:@"超過一天，不補記"]; return; }
    NSDictionary *c = [self shotCard:ts amt:amt];
    NSMutableDictionary *o = [NSMutableDictionary dictionaryWithDictionary:@{@"start": @(ts), @"amt": @(amt), @"min": @(min), @"end": @(ts + min * 60), @"est": @YES, @"type": c[@"type"] ?: @0}];
    if (c[@"bonus"]) o[@"bonus"] = c[@"bonus"];
    [self.done addObject:o];
    BOOL kept = payAppend(@[o]);
    [self touchShift];
    if (ts < self.shift) self.shift = ts;
    [self saveClock]; [self saveTrips]; [self tick];
    logAppend(UPTripLine(stamp(), @"補記", UPModeUber, min));
    [self say:[NSString stringWithFormat:@"已補記 %@ 那單\n$%.0f%@", hm(ts), amt, kept ? @"" : @"\n薪水紀錄沒寫進去"]];
}
- (void)scan { // 在 Uber 畫面定時讀一次：有新派單就跳判讀；沒卡片再看是不是接單了。文字只在記憶體
    if (self.menu || self.settings || self.viewer.superview || self.resting) return;
    UPShot f = (UPShot)dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
    if (!f) return;
    self.peeking = YES;
    self.names.hidden = YES; // 不要讀到自己寫的店名
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 10), dispatch_get_main_queue(), ^{
        __attribute__((objc_precise_lifetime)) UIImage *shot = f();
        self.names.hidden = !self.names.text.length || self.closed;
        // 判讀框還在時只讀它下面，免得把自己寫的「現金、上樓」當成卡片內容
        BOOL moved = self.boxY > 0 && !self.box.hidden; // 框拖過：讀整個畫面，只把自己的框塗掉
        CGFloat top = self.box.hidden || moved ? 0 : CGRectGetMaxY(self.box.frame) + 40;
        CGRect own = moved ? CGRectMake(0, self.box.frame.origin.y, UIScreen.mainScreen.bounds.size.width, self.box.frame.size.height + 40) : CGRectZero;
        CGFloat px = shot.CGImage ? CGImageGetHeight(shot.CGImage) / UIScreen.mainScreen.bounds.size.height : 1; // 每點幾像素
        CGImageRef cut = shot.CGImage ? CGImageCreateWithImageInRect(shot.CGImage,
            CGRectMake(0, top * px, CGImageGetWidth(shot.CGImage), CGImageGetHeight(shot.CGImage) - top * px)) : NULL;
        UIImage *part = cut ? [UIImage imageWithCGImage:cut] : nil;
        if (part && moved) {
            UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
            fmt.scale = 1; fmt.opaque = YES;
            CGSize size = CGSizeMake(CGImageGetWidth(shot.CGImage), CGImageGetHeight(shot.CGImage));
            UIImage *whole = part;
            part = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *c){
                [whole drawInRect:CGRectMake(0, 0, size.width, size.height)];
                [UIColor.blackColor setFill];
                [c fillRect:CGRectMake(0, own.origin.y * px, size.width, own.size.height * px)];
            }];
        }
        if (cut) CGImageRelease(cut);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UPCard card = { NO, NO, -1, -1, -1, -1, 0, NO };
            NSDictionary *route = nil;
            NSString *text = nil;
            @autoreleasepool {
                text = readText(part);
                if (text) { card = UPParse(text); route = card.isCard ? UPRouteInfo(text) : nil; }
                if (UPWorthSaving(text, card.isCard)) saveShot(shot, card); // 判之前先留圖，閃一下就沒的也有
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                self.peeking = NO;
                if (self.busy || self.viewer.superview || !text || !uberFront()) return; // 手動判讀中：以手動為準
                if (card.isCard) {
                    self.gone = 0;
                    if (card.amount < 0 || card.km < 0 || card.minutes < 0) return; // 還在跳出來，下一輪再讀
                    if (![UPCardKey(card) isEqualToString:self.lastKey]) {
                        NSString *read = [NSString stringWithFormat:@"%@/%.0f", UPCardKey(card), card.bonus];
                        int r = UPTwoReads(self.firstRead, read);
                        self.firstRead = r == 1 ? nil : read;
                        if (r == 1) [self show:card route:route];
                        else if (r < 0) [self say:@"讀取異常"];
                    }
                    return;
                }
                self.firstRead = nil;
                if (!self.slowDue) return;
                self.slowDue = NO;
                self.onTrip = UPTripScreen(text);
                if (self.onTrip) { self.since = NSDate.date; [self tick]; } // 接單後停等單；回到地圖才重新算
                if (!(self.boxY > 0 && !self.box.hidden) && ++self.gone >= 2 && self.lastKey) { self.lastKey = nil; if (!self.look.hidden) [self dismiss]; }
                NSDictionary *p = self.pending; // 剛看過的單：畫面出現店名兩次＝接了
                if (![p[@"shop"] length] || nowEpoch() - [p[@"at"] doubleValue] > 180) return;
                self.hits = UPPickupSeen(text, p[@"shop"]) ? self.hits + 1 : 0;
                if (self.hits >= 2) [self startAt:[p[@"at"] doubleValue] shop:p[@"shop"] amt:[p[@"amt"] doubleValue] min:[p[@"min"] doubleValue] card:p how:@"自動："];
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
    self.settings = [[UIView alloc] initWithFrame:CGRectMake(20, 100, w, 292)];
    self.settings.backgroundColor = [UIColor colorWithWhite:0 alpha:0.92];
    self.settings.layer.cornerRadius = 16;
    SEL down[] = { @selector(fatDown), @selector(normalDown) };
    SEL up[] = { @selector(fatUp), @selector(normalUp) };
    for (int i = 0; i < 2; i++) {
        CGFloat y = 12 + i * 60;
        [self panelButton:@"−5" frame:CGRectMake(12, y, 64, 48) action:down[i]];
        [self panelButton:@"+5" frame:CGRectMake(w - 76, y, 64, 48) action:up[i]];
        UILabel *l = [self valueLabel:CGRectMake(80, y, w - 160, 48)];
        l.adjustsFontSizeToFitWidth = YES;
        if (i == 0) self.fatLabel = l; else self.normalLabel = l;
    }
    [self panelButton:@"−1" frame:CGRectMake(12, 132, 64, 48) action:@selector(delayDown)];
    [self panelButton:@"+1" frame:CGRectMake(w - 76, 132, 64, 48) action:@selector(delayUp)];
    self.delayLabel = [self valueLabel:CGRectMake(80, 132, w - 160, 48)];
    self.delayLabel.adjustsFontSizeToFitWidth = YES;
    [self panelButton:@"恢復預設" frame:CGRectMake(12, 192, w - 24, 40) action:@selector(defaults)];
    [self panelButton:@"完成" frame:CGRectMake(12, 240, w - 24, 40) action:@selector(closeSettings)];
    [self.button.superview addSubview:self.settings];
    [self refreshSettings];
}
// 浮標設定：跟熊貓同一套（小／中、透明度、完成）
- (void)openLook {
    [self closeMenu]; [self dismiss]; [self closeSettings];
    CGRect s = UIScreen.mainScreen.bounds;
    CGFloat w = s.size.width - 32;
    self.settings = [[UIView alloc] initWithFrame:CGRectMake(16, s.size.height * 0.28, w, 256)];
    self.settings.backgroundColor = [UIColor colorWithWhite:0 alpha:0.93];
    self.settings.layer.cornerRadius = 16;
    [self valueLabel:CGRectMake(12, 8, w - 24, 30)].text = @"浮標設定";
    self.preview = [UIView new]; [self.settings addSubview:self.preview];
    CGFloat half = (w - 24) / 2;
    [self panelButton:@"小" frame:CGRectMake(12, 96, half - 4, 48) action:@selector(dotSmall)];
    [self panelButton:@"中" frame:CGRectMake(16 + half, 96, half - 4, 48) action:@selector(dotLarge)];
    UISlider *sl = [[UISlider alloc] initWithFrame:CGRectMake(12, 154, w - 24, 36)];
    sl.minimumValue = 0.2; sl.maximumValue = 0.9; sl.value = self.dotAlpha;
    [sl addTarget:self action:@selector(slid:) forControlEvents:UIControlEventValueChanged];
    [self.settings addSubview:sl];
    [self panelButton:@"完成" frame:CGRectMake(12, 198, w - 24, 46) action:@selector(closeSettings)];
    [self.button.superview addSubview:self.settings];
    [self drawPreview];
    __weak UIView *panel = self.settings; // 忘了按完成：60 秒自己關
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (panel && panel == self.settings) [self closeSettings];
    });
}
- (void)drawPreview { // 白色預覽：深色面板上看得出深淺
    CGFloat d = UPDotSize(self.dotBig);
    self.preview.frame = CGRectMake((self.settings.bounds.size.width - d) / 2, 66 - d / 2, d, d);
    self.preview.layer.cornerRadius = d / 2;
    self.preview.backgroundColor = [UIColor colorWithWhite:1 alpha:self.dotAlpha];
}
- (void)changedLook { [self drawPreview]; [self save]; [self tick]; }
- (void)dotSmall { self.dotBig = NO; [self changedLook]; }
- (void)dotLarge { self.dotBig = YES; [self changedLook]; }
- (void)slid:(UISlider *)sl { self.dotAlpha = UPDotAlpha(sl.value); [self changedLook]; }
- (void)refreshSettings {
    self.fatLabel.text = [NSString stringWithFormat:@"肥單 %.0f", gFat];
    self.normalLabel.text = [NSString stringWithFormat:@"普通 %.0f", gNormal];
    self.delayLabel.text = [NSString stringWithFormat:@"雙單拖延 %.0f分", gDelay];
}
- (void)change:(double)f normal:(double)n {
    gFat = MIN(MAX(gFat + f, 100), 1000);
    gNormal = MIN(MAX(gNormal + n, 100), gFat);
    [self refreshSettings]; [self save];
}
- (void)fatDown { [self change:-5 normal:0]; }
- (void)fatUp { [self change:5 normal:0]; }
- (void)normalDown { [self change:0 normal:-5]; }
- (void)normalUp { [self change:0 normal:5]; }
- (void)delayDown { gDelay = MAX(gDelay - 1, 0); [self change:0 normal:0]; }
- (void)delayUp { gDelay = MIN(gDelay + 1, 30); [self change:0 normal:0]; }
- (void)defaults { gDelay = 8; gFat = 282; gNormal = 250.2; [self change:0 normal:0]; }
- (void)closeSettings { [self.settings removeFromSuperview]; self.settings = nil; }
- (UIButton *)mark:(NSString *)title slot:(int)i { // 小條下面一排，右邊留給浮標
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    CGFloat w = (UIScreen.mainScreen.bounds.size.width - 92 - 18) / 4;
    b.frame = CGRectMake(8 + i * (w + 6), 150, w, 32);
    b.layer.cornerRadius = 8;
    b.backgroundColor = [UIColor colorWithWhite:0.25 alpha:0.95];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:14];
    [b setTitle:title forState:UIControlStateNormal];
    [b addTarget:self action:@selector(openRoute:) forControlEvents:UIControlEventTouchUpInside];
    b.hidden = YES;
    return b;
}
- (void)fit { // 浮框貼著狀態列下緣，高度剛好包住文字
    CGRect f = self.box.frame;
    f.origin.y = MAX(self.win.safeAreaInsets.top, 20) + 2;
    NSAttributedString *a = [self.box attributedTitleForState:UIControlStateNormal];
    CGSize room = CGSizeMake(f.size.width - 16, 400);
    CGFloat h = a ? [a boundingRectWithSize:room options:NSStringDrawingUsesLineFragmentOrigin context:nil].size.height
                  : [[self.box titleForState:UIControlStateNormal] boundingRectWithSize:room options:NSStringDrawingUsesLineFragmentOrigin
                        attributes:@{NSFontAttributeName: self.box.titleLabel.font} context:nil].size.height;
    f.size.height = MAX(ceil(h) + 12, 44);
    if (self.boxY > 0) f.origin.y = MIN(MAX(self.boxY, f.origin.y), UIScreen.mainScreen.bounds.size.height - f.size.height - 40);
    self.box.frame = f;
    for (UIButton *b in @[self.look, self.nav]) {
        CGRect r = b.frame; r.origin.y = CGRectGetMaxY(f) + 4; b.frame = r;
    }
}
- (void)dragBox:(UIPanGestureRecognizer *)g { // 上下拖；停哪就記哪
    CGPoint d = [g translationInView:self.box.superview];
    [g setTranslation:CGPointZero inView:self.box.superview];
    self.boxY = MAX(self.box.frame.origin.y + d.y, 1);
    [self fit];
    self.boxY = self.box.frame.origin.y;
    self.shown++; // 拖的時候不要收掉
    if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) { [self save]; [self expire]; }
}
- (void)expire { // 單卡早就沒了，舊結果不要留在下一張上面
    NSUInteger me = ++self.shown;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (me == self.shown) [self dismiss];
    });
}
- (void)openRoute:(UIButton *)b { // 用戶點了才開；不碰 Uber
    NSDictionary *r = self.route;
    if (!r) return;
    NSArray *urls = b == self.nav ? @[UPNavURL(r) ?: @"", UPAppleURL(r) ?: @""]
                                  : @[UPAppURL(self.card, r) ?: @"", UPWebURL(r) ?: @""];
    [self dismiss]; // 收框，免得蓋住開起來的畫面
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL ok = NO;
        for (NSString *u in urls) if (u.length && (ok = openURLString(u))) break;
        if (!ok) dispatch_async(dispatch_get_main_queue(), ^{ [self say:[@"開不了地圖\n" stringByAppendingString:r[b == self.nav ? @"shop" : @"to"] ?: @""]]; });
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
    UIView *mark = [self.button viewWithTag:77];
    if (!mark) {
        mark = [UIView new]; mark.tag = 77; mark.userInteractionEnabled = NO;
        mark.backgroundColor = UIColor.blackColor;
        [self.button addSubview:mark];
    }
    CGFloat md = UPDotSize(self.dotBig);
    mark.frame = CGRectMake(22 - md / 2, 22 - md / 2, md, md); mark.layer.cornerRadius = md / 2;
    mark.alpha = self.dotAlpha;
    mark.hidden = !self.dot;
    if (self.dot) {
        [self.button setTitle:@"" forState:UIControlStateNormal];
        self.button.backgroundColor = UIColor.clearColor;
        self.names.hidden = YES;
        return;
    }
    int w = [self waited];
    double start = [self.trips.firstObject[@"start"] doubleValue];
    int run = self.trips.count ? (int)((nowEpoch() - start) / 60) : 0;
    double mins = [self.trips.firstObject[@"min"] doubleValue]; // 卡片寫的預估分鐘
    int left = mins > 0 ? UPLeft(start, mins, nowEpoch()) : 0;
    NSString *title = self.trips.count && mins > 0 ? [NSString stringWithFormat:self.mini ? @"%d" : left < 0 ? @"超時\n%d分" : @"剩\n%d分", self.mini ? left : abs(left)]
        : self.trips.count ? [NSString stringWithFormat:self.mini ? @"%d" : @"這單\n%d分", run]
        : self.resting ? @"休息"
        : self.onTrip ? @"接單中"
        : self.mini ? [NSString stringWithFormat:@"%d", w] : [NSString stringWithFormat:@"等單\n%d分", w];
    [self.button setTitle:title forState:UIControlStateNormal];
    self.button.backgroundColor = self.trips.count && left < 0 ? [UIColor colorWithRed:0.85 green:0.1 blue:0.1 alpha:0.95] // 超時紅
        : self.trips.count ? [UIColor colorWithRed:0 green:0.55 blue:0.25 alpha:0.95]
        : self.resting ? [UIColor colorWithWhite:0.4 alpha:0.95]
        : w >= 10 ? [UIColor colorWithRed:0.85 green:0.1 blue:0.1 alpha:0.95] // 紅
        : w >= 5 ? [UIColor colorWithRed:0.85 green:0.4 blue:0 alpha:0.95]    // 橘
                 : [UIColor colorWithRed:0 green:0.45 blue:0.9 alpha:0.95];
    NSMutableArray *n = [NSMutableArray array];
    for (NSDictionary *tr in self.trips) [n addObject:tr[@"shop"] ?: hm([tr[@"start"] doubleValue])];
    NSString *hour = [self hourLine];
    if (hour) [n insertObject:hour atIndex:0];
    self.names.text = [n componentsJoinedByString:@"\n"];
    self.names.hidden = !n.count || self.closed;
    [self placeNames];
}
- (void)placeNames {
    CGFloat k = UPScale(self.font), w = 170 * k, x = MIN(MAX(self.button.center.x - w / 2, 4), UIScreen.mainScreen.bounds.size.width - w - 4);
    self.names.frame = CGRectMake(x, CGRectGetMaxY(self.button.frame) + 2, w, 14 * k * MIN(MAX([self.names.text componentsSeparatedByString:@"\n"].count, 1), 4));
}
- (void)reset { // 送完一單或剛上線：長按選單裡點
    [self closeMenu];
    BOOL saved = logAppend(UPResetLine(stamp(), UPModeUber, -self.since.timeIntervalSinceNow));
    self.since = NSDate.date;
    [self tick];
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self say:saved ? @"等單歸零" : @"等單歸零\n紀錄寫入失敗"];
}
- (void)copyLog:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSString *all = [NSString stringWithContentsOfFile:logPath() encoding:NSUTF8StringEncoding error:NULL];
    if (all) UIPasteboard.generalPasteboard.string = all;
    [self say:all ? @"紀錄已複製\n到備忘錄貼上" : @"還沒有紀錄"];
}
- (void)paint:(UPCard)c tier:(int)tier idle:(double)idle saved:(BOOL)saved {
    int type = UPType(c.addon, c.dbl);
    BOOL errand = (c.flags & (UPFlagStairs | UPFlagCash)) != 0;
    double base = UPBase(c.amount, c.bonus); // 判單、差額、每分鐘賺只算基本報酬
    BOOL night = type == UPTypeNormal && !errand && UPNightTier(c.amount, c.minutes, c.bonus, nowEpoch(), idle) >= 0;
    BOOL stacked = type != UPTypeNormal && tier >= 0;
    NSMutableString *body = [NSMutableString stringWithString:night ? UPNightText(c.amount, c.minutes, c.bonus, c.km, idle) : stacked ? UPStackText(base, c.minutes, c.km, errand, gDelay, gNormal - UPDrop(idle), type)
        : UPSimpleText(base, c.minutes, c.km, (errand ? gNormal : gFat) - UPDrop(idle), tier, type, nowEpoch(), errand)];
    if (!night && c.bonus > 0 && c.amount >= 0) [body insertString:[NSString stringWithFormat:@"$%.0f＝基本%.0f＋加成%.0f\n", c.amount, base, c.bonus] atIndex:0];
    if (UPDrop(idle) > 0) [body appendFormat:@"\n等單中 門檻降%.0f", UPDrop(idle)];
    if (c.flags) [body appendFormat:@"\n⚠%@%@%@", c.flags & UPFlagStairs ? @" 上樓/電話" : @"",
                  c.flags & UPFlagCash ? @" 現金/找錢" : @"", c.flags & UPFlagNote ? @" 備註" : @""];
    if (!saved) [body appendString:@"\n紀錄寫入失敗"];
    NSMutableParagraphStyle *mid = [NSMutableParagraphStyle new];
    mid.alignment = NSTextAlignmentCenter;
    NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:[((errand || stacked || night) && tier >= 0 ? (tier == UPGrind ? @"不接" : @"接") : UPTierName(tier)) stringByAppendingString:@"\n"]
        attributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:34 * UPScale(self.font)], NSForegroundColorAttributeName: UIColor.whiteColor,
                     NSParagraphStyleAttributeName: mid}];
    [t appendAttributedString:[[NSAttributedString alloc] initWithString:body
        attributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:16 * UPScale(self.font)], NSForegroundColorAttributeName: UIColor.whiteColor,
                     NSParagraphStyleAttributeName: mid}]];
    [self.box setAttributedTitle:t forState:UIControlStateNormal];
    self.box.backgroundColor = tier == UPFat ? [UIColor colorWithRed:0 green:0.5 blue:0.2 alpha:0.95]
        : tier == UPNormalTier ? [UIColor colorWithRed:0.6 green:0.45 blue:0 alpha:0.95]
        : tier == UPGrind ? [UIColor colorWithRed:0.65 green:0.08 blue:0.08 alpha:0.95]
                          : [UIColor colorWithWhite:0 alpha:0.9];
    self.box.hidden = NO;
    [self fit];
}
- (void)show:(UPCard)c route:(NSDictionary *)route {
    self.since30 = nowEpoch(); // 新派單：重新出現 30 秒
    if (!c.isCard) { [self say:UPText(c)]; return; }
    [self endCard];
    self.card = c;
    self.lastKey = UPCardKey(c); self.gone = 0;
    if (self.resting) [self resume]; // 看到派單就是在線上
    [self goOnline];
    double idle = self.trips.count || self.onTrip ? 0 : -self.since.timeIntervalSinceNow;
    double base = UPBase(c.amount, c.bonus);
    BOOL errand = (c.flags & (UPFlagStairs | UPFlagCash)) != 0;
    double amt = errand && c.km >= 0 && base >= 0 ? base * (6.0 + 2.2 * c.km) / UPJudgeMinutes(c.km, c.minutes) : base;
    int tier = UPTier(amt, c.km, gFat, gNormal, idle);
    int nt = !c.addon && !c.dbl && !errand ? UPNightTier(c.amount, c.minutes, c.bonus, nowEpoch(), idle) : -1;
    if (nt >= 0) tier = nt;
    if (c.addon || c.dbl) tier = UPStackTier(base, c.km, c.minutes, errand, gDelay, gNormal - UPDrop(idle));
    BOOL saved = logAppend(UPCardLine(stamp(), c.amount, c.minutes, c.km, c.bonus, UPType(c.addon, c.dbl), gFat, tier));
    BOOL closedZone = UPClosed(route[@"to"], nowEpoch());
    [self paint:c tier:closedZone ? UPGrind : tier idle:idle saved:saved];
    if (closedZone) { // 蓋掉接／不接：管制區不要去
        NSMutableAttributedString *t = [[self.box attributedTitleForState:UIControlStateNormal] mutableCopy];
        NSRange nl = [t.string rangeOfString:@"\n"];
        [t replaceCharactersInRange:NSMakeRange(0, nl.location) withString:@"別去"];
        NSRange body = [t.string rangeOfString:@"\n"];
        [t insertAttributedString:[[NSAttributedString alloc] initWithString:@"⚠送餐在跨年管制區\n" attributes:[t attributesAtIndex:body.location + 1 effectiveRange:NULL]] atIndex:body.location + 1];
        [self.box setAttributedTitle:t forState:UIControlStateNormal];
        [self fit];
    }
    [self expire];
    if (tier == UPFat) AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    self.route = route;
    NSMutableDictionary *snap = [NSMutableDictionary dictionaryWithDictionary:@{@"at": @(nowEpoch()), @"amt": @(base), @"min": @(c.minutes), @"km": @(c.km), @"bonus": @(MAX(c.bonus, 0)), @"type": @(UPType(c.addon, c.dbl))}];
    if ([route[@"shop"] length]) snap[@"shop"] = route[@"shop"];
    [self.cards addObject:snap]; // 存底：按漏了可以從這裡回推開始時間
    while (self.cards.count > 60) [self.cards removeObjectAtIndex:0];
    [self.cards writeToFile:[kDir stringByAppendingPathComponent:@"cards.plist"] atomically:YES];
    self.pending = snap; self.hits = 0;
    for (UIButton *b in @[self.look, self.nav]) { // 地址沒讀到就變灰
        BOOL on = route != nil && (b != self.nav || UPNavURL(route));
        b.hidden = NO; b.enabled = on; b.alpha = on ? 1 : 0.35;
    }
    [self tick];
}
- (void)endCard { self.look.hidden = self.nav.hidden = YES; } // 離開目前這張卡的畫面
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
    if (self.busy) return; // 背景讀取中也照樣判，按鈕不能被吃掉
    self.since30 = nowEpoch();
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
                req.customWords = @[@"公里", @"分鐘", @"接受", @"配對", @"基本報酬加成"];
                NSError *err = nil;
                ok = [[[VNImageRequestHandler alloc] initWithCGImage:shot.CGImage options:@{}]
                           performRequests:@[req] error:&err];
                NSMutableString *text = [NSMutableString string]; // 只在記憶體，解析完就丟
                for (VNRecognizedTextObservation *o in req.results) {
                    NSString *s = [o topCandidates:1].firstObject.string;
                    if (s) [text appendFormat:@"%@\n", s];
                }
                if (ok) { card = UPParse(text); route = card.isCard ? UPRouteInfo(text) : nil; }
                saveShot(shot, card); // 手動判讀也留圖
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
