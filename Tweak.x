// UberJudge 測試版 — 注入 SpringBoard，一顆浮動按鈕，按一下抓一次畫面判單。
// 不自動點任何按鈕、不改 Uber App、不存不記錄客人姓名地址：
// OCR 文字只在記憶體解析、解析完即丟棄，不寫檔、不 log 原文。
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <dlfcn.h>
#import "UJParser.h"

static UIWindow *gWindow;
static UIButton *gButton;
static UILabel *gPanel;
static BOOL gBusy;

static void UJShow(NSString *text) {
    gPanel.text = text;
    gPanel.hidden = NO;
    [gPanel sizeToFit];
    CGRect f = gPanel.frame;
    f.origin = CGPointMake(0, -f.size.height - 8);
    gPanel.frame = f;
}

static NSString *UJFormat(UJResult *r) {
    if (!r->hasAccept) return @"不是派單卡\n（沒看到「接受」）";
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"%@\n", r->hasAmount ? [NSString stringWithFormat:@"$%.2f", r->amount] : @"$?"];
    [s appendFormat:@"%@ 分鐘 • %@ 公里\n",
        r->hasMinutes ? [NSString stringWithFormat:@"%.0f", r->minutes] : @"?",
        r->hasKm ? [NSString stringWithFormat:@"%.1f", r->km] : @"?"];
    [s appendFormat:@"基本報酬加成 %@\n",
        r->hasBaseBonus ? [NSString stringWithFormat:@"$%.2f", r->baseBonus] : @"?"];
    if (r->isAddon) {
        [s appendFormat:@"加單 %@ / %@",
            r->hasAddonAmount ? [NSString stringWithFormat:@"+$%.2f", r->addonAmount] : @"+$?",
            r->hasAddonMinutes ? [NSString stringWithFormat:@"+%.0f 分鐘", r->addonMinutes] : @"+? 分鐘"];
    } else {
        [s appendString:@"非加單"];
    }
    return s;
}

static void UJCaptureAndJudge(void) {
    if (gBusy) return;
    gBusy = YES;
    // 抓圖前先藏起自己的按鈕與浮框，避免入鏡被 OCR 讀到
    gWindow.hidden = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIImage *shot = nil;
        // _UICreateScreenUIImage 是私有函數，動態解析，抓不到就顯示失敗、不崩
        UIImage *(*createScreenImage)(void) =
            (UIImage *(*)(void))dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
        if (createScreenImage) shot = createScreenImage();
        gWindow.hidden = NO;
        if (!shot || !shot.CGImage) {
            UJShow(@"抓畫面失敗\n再按一次試試");
            gBusy = NO;
            return;
        }
        UJShow(@"讀取中…");
        CGImageRef cg = shot.CGImage;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            VNRecognizeTextRequest *req = [[VNRecognizeTextRequest alloc] init];
            req.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
            req.recognitionLanguages = @[@"zh-Hant", @"en-US"];
            req.usesLanguageCorrection = NO;
            VNImageRequestHandler *handler =
                [[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}];
            NSError *err = nil;
            [handler performRequests:@[req] error:&err];
            // 依畫面由上到下排序（Vision 座標原點在左下，y 大者在上）
            NSArray<VNRecognizedTextObservation *> *obs =
                [req.results sortedArrayUsingComparator:^NSComparisonResult(
                    VNRecognizedTextObservation *a, VNRecognizedTextObservation *b) {
                    if (a.boundingBox.origin.y > b.boundingBox.origin.y) return NSOrderedAscending;
                    if (a.boundingBox.origin.y < b.boundingBox.origin.y) return NSOrderedDescending;
                    return NSOrderedSame;
                }];
            NSMutableString *text = [NSMutableString string];
            for (VNRecognizedTextObservation *o in obs) {
                VNRecognizedText *top = [o topCandidates:1].firstObject;
                if (top) [text appendFormat:@"%@\n", top.string];
            }
            UJResult r;
            UJParse(text.UTF8String, &r);
            // text 離開作用域即釋放，不寫檔、不 log
            NSString *shown = err ? @"讀字失敗\n再按一次試試" : UJFormat(&r);
            dispatch_async(dispatch_get_main_queue(), ^{
                UJShow(shown);
                gBusy = NO;
            });
        });
    });
}

@interface UJDragTarget : NSObject
@end
@implementation UJDragTarget
+ (void)pan:(UIPanGestureRecognizer *)gr {
    CGPoint d = [gr translationInView:gWindow];
    CGRect f = gWindow.frame;
    f.origin.x += d.x;
    f.origin.y += d.y;
    gWindow.frame = f;
    [gr setTranslation:CGPointZero inView:gWindow];
}
+ (void)tap {
    UJCaptureAndJudge();
}
@end

static void UJSetup(void) {
    if (gWindow) return;
    CGRect screen = UIScreen.mainScreen.bounds;
    gWindow = [[UIWindow alloc] initWithFrame:CGRectMake(screen.size.width - 76, 200, 64, 64)];
    gWindow.windowLevel = UIWindowLevelAlert + 100;
    gWindow.backgroundColor = UIColor.clearColor;
    // 不搶 key window、不擋其他觸控：只有按鈕那塊吃觸控
    gButton = [UIButton buttonWithType:UIButtonTypeCustom];
    gButton.frame = CGRectMake(4, 4, 56, 56);
    gButton.backgroundColor = [UIColor colorWithRed:0.1 green:0.55 blue:0.25 alpha:0.92];
    gButton.layer.cornerRadius = 28;
    [gButton setTitle:@"判" forState:UIControlStateNormal];
    gButton.titleLabel.font = [UIFont boldSystemFontOfSize:24];
    [gButton addTarget:UJDragTarget.class action:@selector(tap)
      forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan =
        [[UIPanGestureRecognizer alloc] initWithTarget:UJDragTarget.class action:@selector(pan:)];
    [gButton addGestureRecognizer:pan];
    [gWindow addSubview:gButton];

    gPanel = [[UILabel alloc] initWithFrame:CGRectZero];
    gPanel.numberOfLines = 0;
    gPanel.font = [UIFont boldSystemFontOfSize:22];
    gPanel.textColor = UIColor.whiteColor;
    gPanel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.82];
    gPanel.layer.cornerRadius = 10;
    gPanel.layer.masksToBounds = YES;
    gPanel.hidden = YES;
    [gWindow addSubview:gPanel];
    gWindow.hidden = NO;
}

%hook SpringBoard
- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ UJSetup(); });
}
%end
