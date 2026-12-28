// 判單公式與紀錄格式（純計算，可在電腦上測）
#import <Foundation/Foundation.h>
typedef enum { UPTake, UPGrey, UPSkip, UPUnknown } UPVerdict;
typedef struct { double start, floor, slope, shortMin, shortMinutes, shortKm; } UPRules;
// 台灣時間 2027/1/1 00:00 前：350/260/4.5，直通 45元/8分/2.5公里
// 之後：364/269/4.75，直通 48元/8分/2.6公里。都沒有寬限、20 分觸底
UPRules UPRulesAt(NSTimeInterval epoch); // 起點／地板用下面的預設值
#define UPDefaultStart 175.0
#define UPDefaultFloor 160.0
#define UPMinSetting 50.0
#define UPMaxSetting 600.0
// 套用自訂起點／地板；每分降幅 =（起點−地板）÷20，維持 20 分觸底
UPRules UPRulesWith(UPRules base, double start, double floor);
// 調整設定：限制在 50..600，且地板不高於起點（另一個跟著移）
void UPAdjust(double *start, double *floor, double dStart, double dFloor);
typedef struct {
    UPVerdict verdict, old;   // old = 斜率6 的判定（只記錄）
    BOOL shortPass;           // 短單直通：直接判接
    double rate, threshold, gap, rawWait; // rawWait = 沒取整的等單分鐘 // rate<0 = 算不出；gap = 門檻-時薪（未達標才 >0）
    int wait, more;           // more = 灰區還要等幾分
} UPJudge;
double UPRate(double amount, double minutes);   // 金額*60/(分鐘*1.25)
double UPThreshold(UPRules r, int waitMin);     // max(floor, start-slope*w)
// 非加單、金額/分鐘/公里都在直通範圍、時薪不低於地板；任何一欄讀不到就不算
BOOL UPShortPass(UPRules r, double amount, double minutes, double km, BOOL addon);
UPJudge UPDecide(UPRules r, double amount, double minutes, double km, BOOL addon, double waitSeconds);
NSString *UPVerdictName(UPVerdict v);
extern NSString *const UPLogHeader;
// 前置過濾影子：只能算加單的「接但每公里<8」。1=會翻成拒，0=不翻，-1=卡片資料不夠
int UPShadowFlip(double amount, double km, BOOL addon, UPJudge j);
// 以下只供顯示和紀錄，不影響判定。讀不到 = NAN
typedef struct {
    double orig;          // 總額 − 基本報酬加成
    double k03, k08, k10; // 空車 = k×卡片分鐘：金額×60÷(分鐘×(1.25+k))
    double breakeven;     // 打平分鐘：時薪剛好等於地板的總時間
    double budget;        // 剩餘預算 = 打平分鐘 − 分鐘×1.25
} UPExtra;
UPExtra UPExtraOf(double amount, double minutes, double bonus, double floor);
BOOL UPMoveHint(UPExtra e); // 剩餘預算不到 9 分
int UPHotZone(void);        // 拖餐熱區接口：尚未實作，一律 -1（不知道）
// 只放數字和固定字詞；-1 的欄位留空。flags：1 樓層、2 現金、4 備註
NSString *UPLogLine(NSString *time, double amount, double minutes, double km, double bonus, BOOL addon, int flags, UPRules r, UPJudge j);
// 手動調整後的結果另記一行「手調」，對應時間指向原判單
NSString *UPAdjustLine(NSString *time, NSString *cardTime, double amount, double minutes, double km, double bonus,
                       BOOL addon, int flags, UPRules r, UPJudge j);
NSString *UPResetLine(NSString *time, double waitSeconds);
NSString *UPActualLine(NSString *time, NSString *cardTime, BOOL accepted); // 使用者自己按的接/拒
