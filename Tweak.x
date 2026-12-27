// Uber 判單測試版：按一下讀一次畫面。不點任何東西；紀錄只寫數字，不寫姓名地址。
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <AudioToolbox/AudioToolbox.h>
#import <dlfcn.h>
#import "UPParse.h"
#import "UPCore.h"

static NSString *const kDir = @"/var/mobile/Documents/UberJudge";
static NSString *stamp(void){
    NSDateFormatter *f = [NSDateFormatter new];
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [f stringFromDate:NSDate.date];
}
static NSString *logPath(void){ return [kDir stringByAppendingPathComponent:@"log.csv"]; }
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
@property(nonatomic) BOOL busy;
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
    [self.button addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(reset:)]];
    [self.button addTarget:self action:@selector(read) forControlEvents:UIControlEventTouchUpInside];
    [self.button addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    [root addSubview:self.button];

    self.box = [UIButton buttonWithType:UIButtonTypeCustom]; // 點一下收起
    self.box.frame = CGRectMake(20, 60, UIScreen.mainScreen.bounds.size.width - 40, 300);
    self.box.layer.cornerRadius = 16;
    self.box.backgroundColor = [UIColor colorWithWhite:0 alpha:0.9];
    self.box.titleLabel.font = [UIFont boldSystemFontOfSize:26];
    self.box.titleLabel.adjustsFontSizeToFitWidth = YES;
    self.box.titleLabel.numberOfLines = 0;
    self.box.titleLabel.textAlignment = NSTextAlignmentCenter;
    self.box.hidden = YES;
    [self.box addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [self.box addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyLog:)]];
    [root addSubview:self.box];
    self.since = NSDate.date;
    [self tick];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:5 target:self selector:@selector(tick) userInfo:nil repeats:YES];
    self.win.hidden = NO;
    return YES;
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
    [self.button setTitle:[NSString stringWithFormat:@"等%d分\n≥%.0f", w, UPThreshold(w)] forState:UIControlStateNormal];
}
- (void)reset:(UILongPressGestureRecognizer *)g { // 送完一單或剛上線時長按
    if (g.state != UIGestureRecognizerStateBegan) return;
    BOOL saved = logAppend(UPResetLine(stamp(), [self waited]));
    self.since = NSDate.date;
    [self tick];
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self say:saved ? @"等單歸零\n門檻 350" : @"等單歸零\n紀錄寫入失敗"];
}
- (void)copyLog:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSString *all = [NSString stringWithContentsOfFile:logPath() encoding:NSUTF8StringEncoding error:NULL];
    if (all) UIPasteboard.generalPasteboard.string = all;
    [self say:all ? @"紀錄已複製\n到備忘錄貼上" : @"還沒有紀錄"];
}
- (void)show:(UPCard)c {
    if (!c.isCard) { [self say:UPText(c)]; return; }
    UPJudge j = UPDecide(c.amount, c.minutes, -self.since.timeIntervalSinceNow);
    NSString *head = j.verdict == UPTake ? @"✅ 接"
        : j.verdict == UPGrey ? [NSString stringWithFormat:@"灰區\n再等 %d 分可接", j.more]
        : j.verdict == UPSkip ? @"✖ 不接" : @"讀不全";
    NSString *rate = j.rate < 0 ? @"?" : [NSString stringWithFormat:@"%.0f", j.rate];
    BOOL saved = logAppend(UPLogLine(stamp(), c.amount, c.minutes, c.km, c.bonus, c.addon, j));
    [self say:[NSString stringWithFormat:@"%@\n時薪 %@／門檻 %.0f（等%d分）\n%@%@", head, rate, j.threshold, j.wait,
               UPText(c), saved ? @"" : @"\n紀錄寫入失敗"]];
    UIColor *bg = j.verdict == UPTake ? [UIColor colorWithRed:0 green:0.5 blue:0.2 alpha:0.95]
        : j.verdict == UPGrey ? [UIColor colorWithRed:0.6 green:0.45 blue:0 alpha:0.95] : nil;
    if (bg) self.box.backgroundColor = bg;
    if (j.verdict == UPTake) AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);
    [self tick];
}
- (void)dismiss { self.box.hidden = YES; }
- (void)say:(NSString *)t {
    self.box.backgroundColor = [UIColor colorWithWhite:0 alpha:0.9];
    [self.box setTitle:t forState:UIControlStateNormal];
    self.box.hidden = NO;
}
- (void)read {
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
            UPCard card = { NO, NO, -1, -1, -1, -1 };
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
