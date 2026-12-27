// 判單公式與紀錄格式（純計算，可在電腦上測）
#import <Foundation/Foundation.h>
typedef enum { UPTake, UPGrey, UPSkip, UPUnknown } UPVerdict;
typedef struct { UPVerdict verdict; double rate, threshold; int wait, more; } UPJudge; // rate<0 = 算不出；more = 灰區還要等幾分
double UPRate(double amount, double minutes);   // 金額*60/(分鐘*1.25)
double UPThreshold(int waitMin);                // max(260, 350-6*w)
UPJudge UPDecide(double amount, double minutes, double waitSeconds);
NSString *UPVerdictName(UPVerdict v);
extern NSString *const UPLogHeader;
// 只放數字和固定字詞；-1 的欄位留空
NSString *UPLogLine(NSString *time, double amount, double minutes, double km, double bonus, BOOL addon, UPJudge j);
NSString *UPResetLine(NSString *time, int waitMin);
