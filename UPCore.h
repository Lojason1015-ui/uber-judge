// 判單公式與紀錄格式（純計算，可在電腦上測）
#import <Foundation/Foundation.h>
typedef enum { UPTake, UPGrey, UPSkip, UPUnknown } UPVerdict;
typedef enum { UPModePanda = 0, UPModeUber = 1 } UPMode; // 熊貓可跑／只跑 Uber
// 單型：加單 = 送單中的增加量；雙單合計 = 一開始兩單一起派，算法同一般單
typedef enum { UPTypeNormal = 0, UPTypeAddon = 1, UPTypeDouble = 2 } UPUnitType;
int UPType(BOOL addon, BOOL dbl);      // 有加號一律算加單
NSString *UPTypeName(int type);         // 紀錄用
NSString *UPTypeLabel(int type);        // 浮框用

#define UPDefaultPanda 260.0 // 固定，不隨等單下降
#define UPDefaultUber 200.0  // 起點；每等 1 分降 1
#define UPDefaultGap 8.0     // 空窗估分鐘（推測值，未實測）
#define UPUberDrop 20        // 只跑 Uber：最多降 20（200→180）
#define UPGreyRatio 0.8      // J ≥ 門檻×0.8 是灰區
#define UPMinSetting 50.0
#define UPMaxSetting 600.0
#define UPMaxGap 60.0

typedef struct { int mode; double panda, uber, gap; } UPSettings;
UPSettings UPDefaults(void);
UPSettings UPClamp(UPSettings s);   // 超出範圍拉回來
const char *UPModeName(int mode);
UPSettings UPBump(UPSettings s, double dThreshold, double dGap); // 只改目前模式的門檻

typedef struct {
    UPVerdict verdict;
    BOOL shortPass;            // 短單直通條件成立，且 J 已達灰區以上
    double rate, threshold;    // rate = J；<0 = 算不出
    double rawWait;            // 沒取整的等單分鐘
    double gap;                // 實際用的空窗分鐘（加單一律 0）
    int wait, type;
} UPJudge;
double UPRate(double amount, double minutes, double gap); // 金額×60÷(分鐘×1.25＋空窗)
double UPThreshold(UPSettings s, int waitMin);
// 非加單、金額/分鐘/公里在直通範圍（台灣時間 2027 起 48元/8分/2.6公里）
BOOL UPShortPass(NSTimeInterval epoch, double amount, double minutes, double km, BOOL addon);
// 加單：空窗 0、門檻用起點（不因等單下降）、不直通
UPJudge UPDecide(NSTimeInterval epoch, UPSettings s, double amount, double minutes, double km, int type, double waitSeconds);
// 演算一行，例：加單 +45元÷(8分×1.25+空窗0)=270 門檻260 接
NSString *UPFormula(double amount, double minutes, UPJudge j);
BOOL UPSwitchHint(UPSettings s, UPJudge j); // 熊貓可跑模式等滿 10 分；加單不提示
NSString *UPVerdictName(UPVerdict v);
// Uber 底線：2027 起每趟 48、每小時 256.25；之前 45／245（台灣時間）。法定每趟 2027 起是 47.1，48 是 Uber 公告值
void UPFloor(NSTimeInterval epoch, double *perTrip, double *perHour);
// 基本報酬＝金額−加成。加單、雙單合計分不出各單，不判。沒問題回 nil
NSString *UPFloorWarning(NSTimeInterval epoch, double amount, double bonus, double minutes, int type);
int UPHotZone(void);        // 拖餐熱區接口：尚未實作，一律 -1（不知道）

extern NSString *const UPLogHeader;
// 前置過濾影子：只能算加單的「接但每公里<8」。1=會翻成拒，0=不翻，-1=卡片資料不夠
int UPShadowFlip(double amount, double km, BOOL addon, UPJudge j);
// 只放數字和固定字詞；-1 的欄位留空。flags：1 樓層、2 現金、4 備註
NSString *UPLogLine(NSString *time, double amount, double minutes, double km, double bonus, BOOL addon, int flags, UPSettings s, UPJudge j);
// 手調另記一行，原判單那行不改；origAmount/origBonus 是卡片讀到的原始值
NSString *UPAdjustLine(NSString *time, NSString *cardTime, double amount, double minutes, double km, double bonus,
                       BOOL addon, int flags, UPSettings s, UPJudge j, double origAmount, double origBonus);
NSString *UPResetLine(NSString *time, int mode, double waitSeconds);
NSString *UPActualLine(NSString *time, int mode, NSString *cardTime, BOOL accepted); // 使用者自己按的接/拒
// 計時紀錄（開始／送達／取消）：只寫時間和分鐘，不寫店名
NSString *UPTripLine(NSString *time, NSString *event, int mode, double minutes);
// 0.3.0 起判單跟熊貓同一套：自估分鐘 6+2.2×公里，只分 肥單／普通／功德單
enum { UPGrind = 0, UPNormalTier = 1, UPFat = 2 };
int UPTier(double amount, double km, double fat, double normal, double idleSec); // 讀不到回 -1
NSString *UPTierName(int tier);
BOOL UPClosed(NSString *to, double now); // 送餐地址在跨年管制區
int UPNightTier(double amount, double cardMin, double bonus, double now, double idleSec); // 跨年夜；不適用回 -1
NSString *UPNightText(double amount, double cardMin, double bonus, double km, double idleSec);
double UPStackMinutes(double km, double card, BOOL errand, double delay); // 雙單／加單用時
int UPStackTier(double amount, double km, double card, BOOL errand, double delay, double need); // 只分接(普通)/不接(功德)
NSString *UPStackText(double amount, double card, double km, BOOL errand, double delay, double need, int type);
double UPJudgeMinutes(double km, double sysMin); // 自估＋(5−系統多給)：打電話上樓找錢
double UPDrop(double idleSec); // 固定 0：等單不降門檻
NSString *UPShotName(NSString *stamp, double amount, double km, double minutes); // stamp：MMdd-HHmmss
NSString *UPShotLabel(NSString *name);            // 清單上顯示的字；不是派單圖回 nil
BOOL UPWorthSaving(NSString *text, BOOL isCard);  // 寧可多存：像派單的畫面就留
double UPScale(int level);                       // 字體倍率：0 標準、1 大（預設）、2 特大
int UPLeft(double start, double cardMin, double now); // 離卡片預估完成時間幾分；負的＝超時
// 接單起一小時倒數，暫停時間不算。trips=[{start,amt}]，rests=[[起,訖]]（訖 0＝還在休）。沒有進行中的時段回 NO
BOOL UPHour(NSArray *trips, NSArray *rests, double now, double *got, int *leftMin);
// 判單框第二行起：金額公里分鐘、離肥單差、每分鐘賺、幾點送完、底線提醒。時薪不顯示
NSString *UPSimpleText(double amount, double minutes, double km, double fat, int tier, int type, double now, BOOL errand); // errand：上樓／電話／找錢，時間加 5 分，只判接不接
BOOL UPShow(BOOL front, double since, double now, BOOL busyUI); // 浮框出現 30 秒後藏；選單開著不藏
int UPTwoReads(NSString *first, NSString *now); // 1＝連兩次一樣；0＝第一次；-1＝不一致
double UPBase(double amount, double bonus); // 基本報酬＝金額−加成
NSString *UPCardLine(NSString *time, double amount, double minutes, double km, double bonus, int type, double fat, int tier);
double UPShiftStart(double shift, double last, double now); // 超過 3 小時沒動靜＝新的一班
NSString *UPPaceLine(NSArray *orders, NSArray *offers, NSArray *rests, double shift, double now, double fat, double normal); // orders=@{ts,amt,min}；不足 20 分回 nil
BOOL UPNear(NSArray *trips, double ts, double amt); // 3 分鐘內同金額＝記過了
BOOL UPShotTaken(NSArray *trips, double ts); // 看到派單後 10 分內有開始計時＝有接
double UPDotSize(BOOL big);   // 淡黑點直徑：小 30、中 38
double UPDotAlpha(double v);  // 0.2～0.9，沒設過 0.5
double UPRowHeight(unsigned long count, double screenH); // 選單列高，太多項就縮

// ---------- 薪水紀錄 ----------
// 一單：start,end（秒）、min（接單到送完實際分鐘）、amt（基本金額）、bonus（沒這欄＝沒記到）、type（單型）、est（補記：分鐘是卡片預估）
extern NSString *const UPPayHeader;
NSString *UPPayDay(double start);                       // 台灣日期，凌晨 5 點前算前一天
double UPPayDue(NSDictionary *o);                       // 平台該補；算不出回 -1。分鐘滿 30 秒進 1 分
NSString *UPPayRow(NSDictionary *o);                    // 一行，沒有店名地址
NSString *UPPayDayLine(NSArray *orders, NSString *day); // 一天合計
NSString *UPPayText(NSArray *orders, NSString *version); // 複製給 AI 的全文
