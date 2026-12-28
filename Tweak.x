// Uber 判單測試版：按一下讀一次畫面。不點任何東西；紀錄只寫數字，不寫姓名地址。
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <AudioToolbox/AudioToolbox.h>
#import <dlfcn.h>
#import "UPParse.h"
#import "UPCore.h"

static NSString *const kDir = @"/var/mobile/Documents/UberJudge";
static double gStart = UPDefaultStart, gFloor = UPDefaultFloor; // 設定頁可調
static UPRules rulesNow(void){ return UPRulesWith(UPRulesAt(NSDate.date.timeIntervalSince1970), gStart, gFloor); }
static NSString *stamp(void){
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [f stringFromDate:NSDate.date];
}
static NSString *logPath(void){ return [kDir stringByAppendingPathComponent:@"log-v026.csv"]; }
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
@property(nonatomic, strong) UILabel *startLabel, *floorLabel;
@property(nonatomic, strong) UIButton *check;       // ✓：展開／收起手動調整
@property(nonatomic, strong) UIView *adjust;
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
    self.box.frame = CGRectMake(20, 60, UIScreen.mainScreen.bounds.size.width - 40, 380);
    self.box.layer.cornerRadius = 16;
    self.box.backgroundColor = [UIColor colorWithWhite:0 alpha:0.9];
    self.box.titleLabel.font = [UIFont boldSystemFontOfSize:22];
    self.box.titleLabel.adjustsFontSizeToFitWidth = YES;
    self.box.titleLabel.numberOfLines = 0;
    self.box.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.box.hidden = YES;
    [self.box addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [self.box addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyLog:)]];
    [root addSubview:self.box];
    CGFloat half = (self.box.frame.size.width - 10) / 2;
    self.took = [self mark:@"我接了" x:20 width:half];
    self.passed = [self mark:@"我拒了" x:30 + half width:half];
    [root addSubview:self.took];
    [root addSubview:self.passed];
    self.tab = [UIButton buttonWithType:UIButtonTypeCustom];
    self.tab.frame = CGRectMake(UIScreen.mainScreen.bounds.size.width - 14, 160, 14, 60);
    self.tab.layer.cornerRadius = 6;
    self.tab.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.5];
    [self.tab addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(restore:)]];
    [root addSubview:self.tab];
    NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:uiPath()];
    self.mini = [saved[@"mini"] boolValue];
    self.closed = [saved[@"closed"] boolValue];
    if (saved[@"start"] && saved[@"floor"]) {
        gStart = [saved[@"start"] doubleValue]; gFloor = [saved[@"floor"] doubleValue];
        UPAdjust(&gStart, &gFloor, 0, 0); // 檔案值超出範圍就拉回來
    }
    self.check = [UIButton buttonWithType:UIButtonTypeCustom];
    self.check.frame = CGRectMake(CGRectGetMaxX(self.box.frame) - 52, CGRectGetMinY(self.box.frame) + 8, 44, 44);
    self.check.layer.cornerRadius = 22;
    self.check.titleLabel.font = [UIFont boldSystemFontOfSize:24];
    [self.check setTitle:@"✓" forState:UIControlStateNormal];
    [self.check addTarget:self action:@selector(toggleAdjust) forControlEvents:UIControlEventTouchUpInside];
    self.check.hidden = YES;
    [root addSubview:self.check];
    self.since = NSDate.date;
    [self apply];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:5 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    self.win.hidden = NO;
    return YES;
}
- (void)save {
    [NSFileManager.defaultManager createDirectoryAtPath:kDir withIntermediateDirectories:YES attributes:nil error:NULL];
    [@{@"mini": @(self.mini), @"closed": @(self.closed), @"start": @(gStart), @"floor": @(gFloor)}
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
- (void)openMenu:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [self closeMenu];
    [self dismiss];
    CGRect b = UIScreen.mainScreen.bounds;
    CGFloat x = MIN(MAX(self.button.center.x - 80, 8), b.size.width - 168);
    CGFloat y = MIN(CGRectGetMaxY(self.button.frame) + 8, b.size.height - 240);
    self.menu = [[UIView alloc] initWithFrame:CGRectMake(x, y, 160, 210)];
    NSArray *titles = @[@"等單歸零", @"設定", @"關閉浮標", @"取消"];
    SEL actions[] = { @selector(reset), @selector(openSettings), @selector(closeFloat), @selector(closeMenu) };
    for (NSUInteger i = 0; i < 4; i++) {
        UIButton *m = [UIButton buttonWithType:UIButtonTypeCustom];
        m.frame = CGRectMake(0, i * 54, 160, 48);
        m.layer.cornerRadius = 12;
        m.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.95];
        m.titleLabel.font = [UIFont boldSystemFontOfSize:20];
        [m setTitle:titles[i] forState:UIControlStateNormal];
        [m addTarget:self action:actions[i] forControlEvents:UIControlEventTouchUpInside];
        [self.menu addSubview:m];
    }
    [self.button.superview addSubview:self.menu];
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
    CGFloat w = UIScreen.mainScreen.bounds.size.width - 40;
    self.settings = [[UIView alloc] initWithFrame:CGRectMake(20, 100, w, 250)];
    self.settings.backgroundColor = [UIColor colorWithWhite:0 alpha:0.92];
    self.settings.layer.cornerRadius = 16;
    [self panelButton:@"−5" frame:CGRectMake(12, 16, 64, 52) action:@selector(startDown)];
    [self panelButton:@"+5" frame:CGRectMake(w - 76, 16, 64, 52) action:@selector(startUp)];
    self.startLabel = [self valueLabel:CGRectMake(80, 16, w - 160, 52)];
    [self panelButton:@"−5" frame:CGRectMake(12, 80, 64, 52) action:@selector(floorDown)];
    [self panelButton:@"+5" frame:CGRectMake(w - 76, 80, 64, 52) action:@selector(floorUp)];
    self.floorLabel = [self valueLabel:CGRectMake(80, 80, w - 160, 52)];
    [self panelButton:@"恢復預設" frame:CGRectMake(12, 148, w - 24, 40) action:@selector(defaults)];
    [self panelButton:@"完成" frame:CGRectMake(12, 198, w - 24, 40) action:@selector(closeSettings)];
    [self.button.superview addSubview:self.settings];
    [self refreshSettings];
}
- (void)refreshSettings {
    self.startLabel.text = [NSString stringWithFormat:@"門檻 %.0f", gStart];
    self.floorLabel.text = [NSString stringWithFormat:@"地板 %.0f", gFloor];
}
- (void)changeStart:(double)s floor:(double)f {
    UPAdjust(&gStart, &gFloor, s, f);
    [self refreshSettings]; [self tick]; [self save];
}
- (void)startDown { [self changeStart:-5 floor:0]; }
- (void)startUp { [self changeStart:5 floor:0]; }
- (void)floorDown { [self changeStart:0 floor:-5]; }
- (void)floorUp { [self changeStart:0 floor:5]; }
- (void)defaults { gStart = UPDefaultStart; gFloor = UPDefaultFloor; [self changeStart:0 floor:0]; }
- (void)closeSettings { [self.settings removeFromSuperview]; self.settings = nil; }
- (UIButton *)mark:(NSString *)title x:(CGFloat)x width:(CGFloat)w {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.frame = CGRectMake(x, 448, w, 50);
    b.layer.cornerRadius = 12;
    b.backgroundColor = [UIColor colorWithWhite:0.25 alpha:0.95];
    b.titleLabel.font = [UIFont boldSystemFontOfSize:22];
    [b setTitle:title forState:UIControlStateNormal];
    [b addTarget:self action:@selector(record:) forControlEvents:UIControlEventTouchUpInside];
    b.hidden = YES;
    return b;
}
- (void)record:(UIButton *)b { // 不碰 Uber，只寫一行紀錄
    if (!self.cardTime) return;
    [self commitAdjust];
    BOOL saved = logAppend(UPActualLine(stamp(), self.cardTime, b == self.took));
    self.cardTime = nil;
    if (saved) [self dismiss]; else [self say:@"紀錄寫入失敗"];
}
- (void)drag:(UIPanGestureRecognizer *)g {
    CGPoint d = [g translationInView:self.button.superview];
    CGRect b = UIScreen.mainScreen.bounds;
    self.button.center = CGPointMake(MIN(MAX(self.button.center.x + d.x, 30), b.size.width - 30),
                                     MIN(MAX(self.button.center.y + d.y, 60), b.size.height - 50));
    [g setTranslation:CGPointZero inView:self.button.superview];
}
- (int)waited { return (int)(MAX(-self.since.timeIntervalSinceNow, 0) / 60); }
- (void)tick {
    int w = [self waited];
    [self.button setTitle:self.mini ? [NSString stringWithFormat:@"%d", w] : [NSString stringWithFormat:@"等%d分\n≥%.0f", w, UPThreshold(rulesNow(), w)] forState:UIControlStateNormal];
    self.button.backgroundColor = w >= 10 ? [UIColor colorWithRed:0.85 green:0.1 blue:0.1 alpha:0.95] // 紅
        : w >= 5 ? [UIColor colorWithRed:0.85 green:0.4 blue:0 alpha:0.95]                             // 橘
                 : [UIColor colorWithRed:0 green:0.45 blue:0.9 alpha:0.95];
}
- (void)reset { // 送完一單或剛上線：長按選單裡點
    [self closeMenu];
    BOOL saved = logAppend(UPResetLine(stamp(), -self.since.timeIntervalSinceNow));
    self.since = NSDate.date;
    [self tick];
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self say:saved ? [NSString stringWithFormat:@"等單歸零\n門檻 %.0f", rulesNow().start] : @"等單歸零\n紀錄寫入失敗"];
}
- (void)copyLog:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [self commitAdjust];
    NSString *all = [NSString stringWithContentsOfFile:logPath() encoding:NSUTF8StringEncoding error:NULL];
    if (all) UIPasteboard.generalPasteboard.string = all;
    [self say:all ? @"紀錄已複製\n到備忘錄貼上" : @"還沒有紀錄"];
}
- (NSString *)render:(UPCard)c judge:(UPJudge)j manual:(BOOL)manual saved:(BOOL)saved {
    NSString *head = j.shortPass ? @"✅ 接（短單直通）" : j.verdict == UPTake ? @"✅ 接"
        : j.verdict == UPGrey ? [NSString stringWithFormat:@"灰區 差 %.0f\n需再等 %d 分", j.gap, j.more]
        : j.verdict == UPSkip ? [NSString stringWithFormat:@"✖ 不接 差 %.0f", j.gap] : @"讀不全";
    if (manual) head = [head stringByAppendingString:@"（手調）"];
    NSString *rate = j.rate < 0 ? @"?" : [NSString stringWithFormat:@"%.0f", j.rate];
    UPExtra e = UPExtraOf(c.amount, c.minutes, c.bonus, rulesNow().floor);
    NSMutableString *msg = [NSMutableString stringWithFormat:@"%@\n時薪 %@／門檻 %.0f（等%d分）\n%@",
                            head, rate, j.threshold, j.wait, UPText(c)];
    if (!isnan(e.budget)) {
        [msg appendFormat:@"\n空車 0.3:%.0f 0.8:%.0f 1.0:%.0f", e.k03, e.k08, e.k10];
        [msg appendFormat:@"\n打平 %.0f 分／剩 %.0f 分", e.breakeven, e.budget];
        if (UPMoveHint(e)) [msg appendString:@"\n剩不到9分，送達區冷就換區"];
    }
    if (c.flags) [msg appendFormat:@"\n⚠%@%@%@", c.flags & UPFlagStairs ? @" 樓層" : @"",
                  c.flags & UPFlagCash ? @" 收現金" : @"", c.flags & UPFlagNote ? @" 備註" : @""];
    if (j.wait >= 5) [msg appendString:j.wait >= 10 ? @"\n已等10分以上，換區" : @"\n已等5分以上，考慮換區"];
    if (!saved) [msg appendString:@"\n紀錄寫入失敗"];
    return msg;
}
- (void)paint:(UPCard)c manual:(BOOL)manual judge:(UPJudge)j saved:(BOOL)saved {
    [self.box setTitle:[self render:c judge:j manual:manual saved:saved] forState:UIControlStateNormal];
    self.box.backgroundColor = j.verdict == UPTake ? [UIColor colorWithRed:0 green:0.5 blue:0.2 alpha:0.95]
        : j.verdict == UPGrey ? [UIColor colorWithRed:0.6 green:0.45 blue:0 alpha:0.95]
                              : [UIColor colorWithWhite:0 alpha:0.9];
    self.box.hidden = NO;
}
- (UPJudge)judge:(UPCard)c {
    return UPDecide(rulesNow(), c.amount, c.minutes, c.km, c.addon, self.cardWait);
}
- (void)show:(UPCard)c {
    if (!c.isCard) { [self say:UPText(c)]; return; }
    [self endCard];
    self.card = self.edited = c;
    self.cardWait = -self.since.timeIntervalSinceNow;
    UPJudge j = [self judge:c];
    NSString *at = stamp();
    BOOL saved = logAppend(UPLogLine(at, c.amount, c.minutes, c.km, c.bonus, c.addon, c.flags, rulesNow(), j));
    self.cardTime = at;
    [self paint:c manual:NO judge:j saved:saved];
    self.check.backgroundColor = [UIColor colorWithWhite:0.35 alpha:1];
    self.check.hidden = self.took.hidden = self.passed.hidden = NO;
    if (j.verdict == UPTake) AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self tick];
}
- (void)toggleAdjust {
    if (self.adjust) { [self closeAdjust]; [self commitAdjust]; return; }
    CGFloat w = self.box.frame.size.width;
    self.adjust = [[UIView alloc] initWithFrame:CGRectMake(20, 506, w, 120)];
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
    [self paint:self.edited manual:YES judge:[self judge:self.edited] saved:YES];
    [self refreshAdjust];
}
- (void)commitAdjust { // 收起或換單時記一行，不是每按一下都記
    if (!self.dirty || !self.cardTime) return;
    UPCard c = self.edited;
    if (logAppend(UPAdjustLine(stamp(), self.cardTime, c.amount, c.minutes, c.km, c.bonus, c.addon, c.flags,
                               rulesNow(), [self judge:c]))) self.dirty = NO;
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
}
- (void)dismiss { [self endCard]; self.box.hidden = YES; }
- (void)say:(NSString *)t {
    [self endCard];
    self.box.backgroundColor = [UIColor colorWithWhite:0 alpha:0.9];
    [self.box setTitle:t forState:UIControlStateNormal];
    self.box.hidden = NO;
}
- (void)read {
    [self closeMenu];
    [self closeSettings];
    if (self.busy) return;
    self.busy = YES;
    self.win.hidden = YES; // 先藏自己，免得讀到自己的字
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 3), dispatch_get_main_queue(), ^{
        UPShot f = (UPShot)dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
        __attribute__((objc_precise_lifetime)) UIImage *shot = f ? f() : nil;
        self.win.hidden = NO;
        if (!shot.CGImage) { self.busy = NO; [self say:f ? @"抓圖失敗" : @"抓圖失敗\n系統沒有這個函式"]; return; }
        [self say:@"讀取中"];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UPCard card = { NO, NO, -1, -1, -1, -1, 0 };
            BOOL ok;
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
                if (ok) card = UPParse(text);
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                self.busy = NO;
                if (ok) [self show:card]; else [self say:@"辨識失敗"];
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
