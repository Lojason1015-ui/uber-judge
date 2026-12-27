#import "UPCore.h"
#include <math.h>

double UPRate(double amount, double minutes){
    return (amount < 0 || minutes <= 0) ? -1 : amount * 60.0 / (minutes * 1.25);
}
double UPThreshold(int w){ return MAX(260.0, 350.0 - 6.0 * MAX(w, 0)); }

UPJudge UPDecide(double amount, double minutes, double waitSeconds){
    UPJudge j;
    j.wait = waitSeconds > 0 ? (int)(waitSeconds / 60) : 0; // 整分鐘，和畫面顯示一致
    j.threshold = UPThreshold(j.wait);
    j.rate = UPRate(amount, minutes);
    j.more = 0;
    if (j.rate < 0) j.verdict = UPUnknown;
    else if (j.rate >= j.threshold - 1e-9) j.verdict = UPTake;
    else if (j.rate >= 260.0 - 1e-9) {
        j.verdict = UPGrey;
        j.more = (int)ceil((350.0 - j.rate) / 6.0 - 1e-9) - j.wait;
    } else j.verdict = UPSkip;
    return j;
}
NSString *UPVerdictName(UPVerdict v){
    return v == UPTake ? @"接" : v == UPGrey ? @"灰區" : v == UPSkip ? @"不接" : @"讀不全";
}

NSString *const UPLogHeader = @"時間,事件,金額,分鐘,公里,加成,加單,時薪,門檻,等單分,判定\n";
static NSString *cell(double v, NSString *fmt){ return v < 0 ? @"" : [NSString stringWithFormat:fmt, v]; }
NSString *UPLogLine(NSString *time, double amount, double minutes, double km, double bonus, BOOL addon, UPJudge j){
    return [NSString stringWithFormat:@"%@,判單,%@,%@,%@,%@,%d,%@,%.0f,%d,%@\n", time,
            cell(amount, @"%.0f"), cell(minutes, @"%.0f"), cell(km, @"%.1f"), cell(bonus, @"%.0f"),
            addon ? 1 : 0, cell(j.rate, @"%.1f"), j.threshold, j.wait, UPVerdictName(j.verdict)];
}
NSString *UPResetLine(NSString *time, int w){
    return [NSString stringWithFormat:@"%@,歸零,,,,,,,,%d,\n", time, w];
}
