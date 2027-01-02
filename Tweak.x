// 達標欄：讀 PandaJudge 的紀錄（唯讀）和熊貓「達標/推薦活動」頁，顯示今天賺多少、達標到哪。不點任何東西、不連網。
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <AudioToolbox/AudioToolbox.h>
#import <dlfcn.h>
#import "PGCore.h"

@interface SBApplication : NSObject
- (NSString *)bundleIdentifier;
@end
@interface SpringBoard : UIApplication
- (id)_accessibilityFrontMostApplication;
@end
@interface SBLockScreenManager : NSObject
+ (instancetype)sharedInstance;
- (BOOL)isUILocked;
@end
static NSString *const kTrips = @"/var/mobile/Library/Preferences/com.pandajudge.trips.plist";
static NSString *const kDir = @"/var/mobile/Documents/PandaGoal";
static double nowSec(void){ return NSDate.date.timeIntervalSince1970; }
static BOOL pandaFront(void){
    SpringBoard *sb = (SpringBoard *)UIApplication.sharedApplication;
    if (![sb respondsToSelector:@selector(_accessibilityFrontMostApplication)]) return NO;
    SBApplication *a = [sb _accessibilityFrontMostApplication];
    if (![a respondsToSelector:@selector(bundleIdentifier)] || ![a.bundleIdentifier isEqualToString:@"com.logistics.rider.foodpanda"]) return NO;
    SBLockScreenManager *lock = [NSClassFromString(@"SBLockScreenManager") sharedInstance];
    return ![lock respondsToSelector:@selector(isUILocked)] || ![lock isUILocked];
}
static NSString *readText(CGImageRef img){ // 只在記憶體，讀完就丟
    if (!img) return nil;
    VNRecognizeTextRequest *req = [VNRecognizeTextRequest new];
    req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    req.recognitionLanguages = @[@"zh-Hant", @"en-US"];
    req.customWords = @[@"達標", @"推薦活動", @"獎勵金額", @"件數"];
    if (![[[VNImageRequestHandler alloc] initWithCGImage:img options:@{}] performRequests:@[req] error:NULL]) return nil;
    NSArray *obs = [req.results sortedArrayUsingComparator:^NSComparisonResult(VNRecognizedTextObservation *a, VNRecognizedTextObservation *b){
        return [@(CGRectGetMidY(b.boundingBox)) compare:@(CGRectGetMidY(a.boundingBox))]; // 由上往下
    }];
    NSMutableString *t = [NSMutableString string];
    for (VNRecognizedTextObservation *o in obs) { NSString *s = [o topCandidates:1].firstObject.string; if (s) [t appendFormat:@"%@\n", s]; }
    return t;
}
typedef UIImage *(*PGShot)(void) __attribute__((ns_returns_retained));

@interface PGWindow : UIWindow @end
@implementation PGWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { // 只有橫條和選單吃觸控
    UIView *v = [super hitTest:p withEvent:e];
    return (v == self || v == self.rootViewController.view) ? nil : v;
}
- (BOOL)_canBecomeKeyWindow { return NO; }
@end

@interface PGCtl : NSObject
@property(nonatomic, strong) PGWindow *win;
@property(nonatomic, strong) UILabel *bar, *toast;
@property(nonatomic, strong) UIView *menu;
@property(nonatomic, strong) PGPlan *plan;
@property(nonatomic, strong) NSArray *recs;
@property(nonatomic, strong) NSDate *stampOfRecs;
@property(nonatomic, strong) NSMutableDictionary *st; // plan, anchor, told, x, y, mute, mini
@property(nonatomic, strong) NSString *lastRead;      // 官方頁上一次讀到的，連兩次一樣才採用
@property(nonatomic) BOOL busy;
@property(nonatomic) int beats, toastId;
@end
@implementation PGCtl
- (NSString *)path { return [kDir stringByAppendingPathComponent:@"state.plist"]; }
- (void)save {
    [NSFileManager.defaultManager createDirectoryAtPath:kDir withIntermediateDirectories:YES attributes:nil error:NULL];
    [self.st writeToFile:[self path] atomically:YES];
}
- (UILabel *)label:(CGFloat)size {
    UILabel *l = [UILabel new];
    l.font = [UIFont boldSystemFontOfSize:size];
    l.textColor = UIColor.whiteColor;
    l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.78];
    l.textAlignment = NSTextAlignmentCenter;
    l.layer.cornerRadius = 7; l.clipsToBounds = YES;
    l.hidden = YES;
    [self.win.rootViewController.view addSubview:l];
    return l;
}
- (BOOL)attach {
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (!scene || s.activationState == UISceneActivationStateForegroundActive) scene = (UIWindowScene *)s;
    }
    if (!scene) return NO;
    self.win = [[PGWindow alloc] initWithWindowScene:scene];
    self.win.windowLevel = 9000;
    self.win.backgroundColor = UIColor.clearColor;
    self.win.rootViewController = [UIViewController new];
    self.st = [NSMutableDictionary dictionaryWithContentsOfFile:[self path]] ?: [NSMutableDictionary dictionary];
    self.plan = [PGPlan parse:self.st[@"plan"]] ?: [PGPlan parse:PGBuiltIn];
    self.bar = [self label:12];
    self.bar.adjustsFontSizeToFitWidth = YES; self.bar.minimumScaleFactor = 0.7;
    self.bar.userInteractionEnabled = YES;
    [self.bar addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tap)]];
    [self.bar addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(hold:)]];
    [self.bar addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    self.toast = [self label:19];
    self.toast.numberOfLines = 0;
    self.win.hidden = NO;
    [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(beat) userInfo:nil repeats:YES];
    return YES;
}
// ---------- 數字 ----------
- (void)reload { // PandaJudge 有寫檔才重讀；讀壞了就沿用上一次的
    NSDate *d = [NSFileManager.defaultManager attributesOfItemAtPath:kTrips error:NULL].fileModificationDate;
    if (!d || [d isEqual:self.stampOfRecs]) return;
    NSArray *a = [NSArray arrayWithContentsOfFile:kTrips];
    if (a) { self.recs = a; self.stampOfRecs = d; }
}
- (BOOL)active { double t = nowSec(); return self.plan && t >= self.plan.from && t < self.plan.to; }
- (int)own { return self.plan ? PGCount(self.recs, self.plan.from, self.plan.to) : 0; }
- (int)count { return PGNow(self.st[@"anchor"], [self own]); }
- (int)reward:(int)n {
    NSDictionary *a = self.st[@"anchor"];
    return a[@"reward"] && [a[@"n"] intValue] == n ? [a[@"reward"] intValue] : PGReward(self.plan, n);
}
- (void)anchor:(int)n reward:(NSNumber *)g src:(NSString *)src {
    NSMutableDictionary *a = [NSMutableDictionary dictionaryWithDictionary:@{@"n": @(n), @"own": @([self own]), @"src": src}];
    if (g) a[@"reward"] = g;
    self.st[@"anchor"] = a;
    [self save];
}
// ---------- 畫面 ----------
- (void)beat {
    BOOL front = pandaFront();
    if (!front) { self.bar.hidden = YES; self.toast.hidden = YES; [self closeMenu]; return; }
    [self reload];
    [self draw];
    if ([self active]) {
        int n = [self count];
        NSNumber *told = self.st[@"told"];
        if (!told || n != told.intValue) {
            self.st[@"told"] = @(n); [self save];
            if (told && n > told.intValue && ![self.st[@"mute"] boolValue]) [self say:PGTell(self.plan, n, [self reward:n])];
        }
        if (++self.beats % 4 == 0) [self scan];
    }
}
- (void)draw {
    int n = [self count];
    NSString *src = self.st[@"anchor"][@"src"] ?: @"估";
    self.bar.text = [self.st[@"mini"] boolValue] ? @"達標" : PGBar(PGMoney(self.recs, nowSec()), self.plan, n, [self reward:n], src, nowSec());
    CGSize scr = UIScreen.mainScreen.bounds.size;
    CGFloat w = MIN([self.bar sizeThatFits:CGSizeMake(9999, 20)].width + 14, scr.width - 8), h = 19;
    CGFloat cx = self.st[@"x"] ? [self.st[@"x"] doubleValue] : scr.width / 2, y = self.st[@"y"] ? [self.st[@"y"] doubleValue] : 20;
    cx = MIN(MAX(cx, w / 2 + 2), scr.width - w / 2 - 2);
    y = MIN(MAX(y, 0), scr.height - h);
    self.bar.frame = CGRectMake(cx - w / 2, y, w, h);
    self.bar.hidden = NO;
}
- (void)say:(NSString *)t {
    CGFloat sw = UIScreen.mainScreen.bounds.size.width;
    self.toast.text = t;
    CGSize s = [self.toast sizeThatFits:CGSizeMake(sw - 40, 9999)];
    CGFloat y = CGRectGetMaxY(self.bar.frame) + 6;
    if (y + s.height + 16 > UIScreen.mainScreen.bounds.size.height) y = self.bar.frame.origin.y - s.height - 22;
    self.toast.frame = CGRectMake((sw - s.width - 24) / 2, y, s.width + 24, s.height + 16);
    self.toast.hidden = NO;
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    int me = ++self.toastId;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (me == self.toastId) self.toast.hidden = YES; });
}
- (void)drag:(UIPanGestureRecognizer *)g {
    CGPoint d = [g translationInView:self.win];
    [g setTranslation:CGPointZero inView:self.win];
    self.st[@"x"] = @(CGRectGetMidX(self.bar.frame) + d.x); self.st[@"y"] = @(self.bar.frame.origin.y + d.y);
    [self draw];
    if (g.state == UIGestureRecognizerStateEnded) { self.st[@"x"] = @(CGRectGetMidX(self.bar.frame)); self.st[@"y"] = @(self.bar.frame.origin.y); [self save]; }
}
- (void)tap { self.st[@"mini"] = @(![self.st[@"mini"] boolValue]); [self save]; [self draw]; }
- (void)closeMenu { [self.menu removeFromSuperview]; self.menu = nil; }
- (void)hold:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [self closeMenu];
    BOOL on = [self active];
    NSMutableArray *items = [NSMutableArray array];
    void (^add)(NSString *, void (^)(void)) = ^(NSString *t, void (^go)(void)){ [items addObject:@[t, [go copy]]]; };
    if (on) {
        add(@"單數 +1", ^{ [self anchor:[self count] + 1 reward:nil src:@"手動"]; });
        add(@"單數 −1", ^{ [self anchor:MAX([self count] - 1, 0) reward:nil src:@"手動"]; });
    }
    add([self.st[@"mute"] boolValue] ? @"提醒：關" : @"提醒：開", ^{ self.st[@"mute"] = @(![self.st[@"mute"] boolValue]); [self save]; });
    add(@"匯入新活動（剪貼簿）", ^{ [self importPlan]; });
    add(@"放回最上面", ^{ [self.st removeObjectForKey:@"x"]; [self.st removeObjectForKey:@"y"]; [self save]; });
    add(@"關閉選單", ^{ [self closeMenu]; });
    CGSize scr = UIScreen.mainScreen.bounds.size;
    CGFloat w = 230, h = 44;
    UIView *m = [[UIView alloc] initWithFrame:CGRectMake((scr.width - w) / 2, 110, w, h * items.count)];
    m.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.96]; m.layer.cornerRadius = 12; m.clipsToBounds = YES;
    [items enumerateObjectsUsingBlock:^(NSArray *it, NSUInteger i, BOOL *stop){
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.frame = CGRectMake(0, h * i, w, h);
        b.titleLabel.font = [UIFont boldSystemFontOfSize:17];
        [b setTitle:it[0] forState:UIControlStateNormal];
        void (^go)(void) = it[1];
        __weak PGCtl *me = self;
        BOOL stay = [it[0] hasPrefix:@"單數"];
        [b addAction:[UIAction actionWithHandler:^(UIAction *a){ go(); if (!stay) [me closeMenu]; [me draw]; }] forControlEvents:UIControlEventTouchUpInside];
        [m addSubview:b];
    }];
    [self.win.rootViewController.view addSubview:m];
    self.menu = m;
    __weak UIView *old = m;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [old removeFromSuperview]; });
}
- (void)importPlan {
    PGPlan *p = [PGPlan parse:UIPasteboard.generalPasteboard.string];
    if (!p) { [self say:@"本時段 剪貼簿不是活動設定\n沒有改"]; return; }
    self.plan = p;
    self.st[@"plan"] = p.text;
    [self.st removeObjectForKey:@"anchor"]; [self.st removeObjectForKey:@"told"];
    [self save];
    [self say:[NSString stringWithFormat:@"本時段 新活動已匯入\n最高%d元", p.top]];
}
// ---------- 讀官方頁 ----------
- (void)scan {
    if (self.busy || self.menu) return;
    PGShot f = (PGShot)dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
    __attribute__((objc_precise_lifetime)) UIImage *shot = f ? f() : nil;
    if (!shot.CGImage) return;
    self.busy = YES;
    PGPlan *p = self.plan;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        int n = 0, g = 0; BOOL ok = NO;
        @autoreleasepool {
            CGImageRef img = shot.CGImage; // 先只讀標題那一條，是達標頁才讀整張，省電
            CGImageRef head = CGImageCreateWithImageInRect(img, CGRectMake(0, 0, CGImageGetWidth(img), CGImageGetHeight(img) * 0.13));
            NSString *t = readText(head);
            if (head) CGImageRelease(head);
            if ([t containsString:@"達標"] && [t containsString:@"推薦"]) ok = PGOfficial(readText(img), p, &n, &g);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            if (p != self.plan) return;
            NSString *now = ok ? [NSString stringWithFormat:@"%d/%d", n, g] : nil;
            BOOL same = now && [now isEqualToString:self.lastRead];
            self.lastRead = now;
            NSDictionary *a = self.st[@"anchor"];
            if (!same || ([a[@"src"] isEqual:@"官方"] && [self count] == n && [self reward:n] == g)) return;
            [self anchor:n reward:@(g) src:@"官方"];
            [self draw];
        });
    });
}
@end

static PGCtl *gCtl;
static void start(int left){
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        PGCtl *c = [PGCtl new];
        if ([c attach]) gCtl = c; else if (left > 0) start(left - 1);
    });
}
%ctor { start(10); }
