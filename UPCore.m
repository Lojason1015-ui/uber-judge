#import "UPCore.h"
#include <math.h>

UPRules UPRulesAt(NSTimeInterval epoch){
    UPRules now = { 0, 0, 0, 45, 8, 2.5 }, y2027 = { 0, 0, 0, 48, 8, 2.6 };
    return UPRulesWith(epoch >= 1798732800 ? y2027 : now, UPDefaultStart, UPDefaultFloor);
}
UPRules UPRulesWith(UPRules r, double start, double floor){
    r.start = start; r.floor = floor; r.slope = (start - floor) / 20.0;
    return r;
}
static double clamp(double v){ return MIN(MAX(v, UPMinSetting), UPMaxSetting); }
void UPAdjust(double *start, double *floor, double dStart, double dFloor){
    *start = clamp(*start + dStart);
    *floor = clamp(*floor + dFloor);
    if (*floor > *start) { if (dFloor != 0) *start = *floor; else *floor = *start; }
}
double UPRate(double amount, double minutes){
    return (amount < 0 || minutes <= 0) ? -1 : amount * 60.0 / (minutes * 1.25);
}
double UPThreshold(UPRules r, int w){ return MAX(r.floor, r.start - r.slope * MAX(w, 0)); }
static UPVerdict judge(double rate, double threshold, double floor){
    if (rate < 0) return UPUnknown;
    if (rate >= threshold - 1e-9) return UPTake;
    return rate >= floor - 1e-9 ? UPGrey : UPSkip;
}
BOOL UPShortPass(UPRules r, double amount, double minutes, double km, BOOL addon){
    return !addon && amount >= r.shortMin && minutes > 0 && minutes <= r.shortMinutes && km >= 0 && km <= r.shortKm
        && UPRate(amount, minutes) >= r.floor - 1e-9;
}
UPJudge UPDecide(UPRules r, double amount, double minutes, double km, BOOL addon, double waitSeconds){
    UPJudge j;
    j.wait = waitSeconds > 0 ? (int)(waitSeconds / 60) : 0; // 整分鐘，和畫面顯示一致
    j.rawWait = MAX(waitSeconds, 0) / 60.0;
    j.threshold = UPThreshold(r, j.wait);
    j.rate = UPRate(amount, minutes);
    j.shortPass = UPShortPass(r, amount, minutes, km, addon);
    j.verdict = j.shortPass ? UPTake : judge(j.rate, j.threshold, r.floor);
    UPRules six = r; six.slope = 6.0;
    j.old = judge(j.rate, UPThreshold(six, j.wait), r.floor);
    j.gap = (j.verdict == UPGrey || j.verdict == UPSkip) ? j.threshold - j.rate : 0;
    j.more = j.verdict == UPGrey ? (int)ceil((r.start - j.rate) / r.slope - 1e-9) - j.wait : 0;
    return j;
}
NSString *UPVerdictName(UPVerdict v){
    return v == UPTake ? @"接" : v == UPGrey ? @"灰區" : v == UPSkip ? @"不接" : @"讀不全";
}

int UPShadowFlip(double amount, double km, BOOL addon, UPJudge j){
    if (!addon || amount < 0 || km <= 0 || j.verdict == UPUnknown) return -1;
    return (j.verdict == UPTake && amount / km < 8.0) ? 1 : 0;
}
UPExtra UPExtraOf(double amount, double minutes, double bonus, double floor){
    UPExtra e = { NAN, NAN, NAN, NAN, NAN, NAN };
    if (amount >= 0 && bonus >= 0 && amount >= bonus) e.orig = amount - bonus;
    if (amount < 0 || minutes <= 0) return e;
    e.k03 = amount * 60.0 / (minutes * (1.25 + 0.3));
    e.k08 = amount * 60.0 / (minutes * (1.25 + 0.8));
    e.k10 = amount * 60.0 / (minutes * (1.25 + 1.0));
    e.breakeven = amount * 60.0 / floor;
    e.budget = e.breakeven - minutes * 1.25;
    return e;
}
BOOL UPMoveHint(UPExtra e){ return !isnan(e.budget) && e.budget < 9.0; }
int UPHotZone(void){ return -1; }
static NSString *num1(double v){ return isnan(v) ? @"" : [NSString stringWithFormat:@"%.1f", v]; }
NSString *const UPLogHeader = @"時間,事件,金額,分鐘,公里,加成,含加成,加單,預估時薪,門檻,差,需再等,等單分,原始等單分,判定,短單直通,影子_斜率6,shadow_flip,對應時間,實際接拒,原價,時薪_k0.3,時薪_k0.8,時薪_k1.0,打平分,剩餘預算,樓層旗,現金旗,備註旗,起點,地板\n";
static NSString *cell(double v, NSString *fmt){ return v < 0 ? @"" : [NSString stringWithFormat:fmt, v]; }
NSString *UPLogLine(NSString *time, double amount, double minutes, double km, double bonus, BOOL addon, int flags, UPRules r, UPJudge j){
    UPExtra e = UPExtraOf(amount, minutes, bonus, r.floor);
    return [NSString stringWithFormat:@"%@,判單,%@,%@,%@,%@,%d,%d,%@,%.2f,%@,%@,%d,%.2f,%@,%d,%@,%@,,,%@,%@,%@,%@,%@,%@,%d,%d,%d,%.0f,%.0f\n", time,
            cell(amount, @"%.0f"), cell(minutes, @"%.0f"), cell(km, @"%.1f"), cell(bonus, @"%.0f"),
            bonus >= 0 ? 1 : 0, addon ? 1 : 0, cell(j.rate, @"%.1f"), j.threshold,
            j.gap > 0 ? [NSString stringWithFormat:@"%.1f", j.gap] : @"",
            j.verdict == UPGrey ? [NSString stringWithFormat:@"%d", j.more] : @"",
            j.wait, j.rawWait, UPVerdictName(j.verdict), j.shortPass ? 1 : 0, UPVerdictName(j.old),
            cell(UPShadowFlip(amount, km, addon, j), @"%.0f"),
            num1(e.orig), num1(e.k03), num1(e.k08), num1(e.k10), num1(e.breakeven), num1(e.budget),
            (flags & 1) ? 1 : 0, (flags & 2) ? 1 : 0, (flags & 4) ? 1 : 0, r.start, r.floor];
}
NSString *UPAdjustLine(NSString *time, NSString *cardTime, double amount, double minutes, double km, double bonus,
                       BOOL addon, int flags, UPRules r, UPJudge j){
    NSMutableArray *a = [NSMutableArray arrayWithArray:
        [UPLogLine(time, amount, minutes, km, bonus, addon, flags, r, j) componentsSeparatedByString:@","]];
    [a replaceObjectAtIndex:1 withObject:@"手調"];
    [a replaceObjectAtIndex:18 withObject:cardTime];
    return [a componentsJoinedByString:@","];
}
NSString *UPResetLine(NSString *time, double waitSeconds){
    double m = MAX(waitSeconds, 0) / 60.0;
    return [NSString stringWithFormat:@"%@,歸零,,,,,,,,,,,%d,%.2f,,,,,,,,,,,,,,,,,\n", time, (int)m, m];
}
NSString *UPActualLine(NSString *time, NSString *cardTime, BOOL accepted){
    return [NSString stringWithFormat:@"%@,實際,,,,,,,,,,,,,,,,,%@,%@,,,,,,,,,,,\n", time, cardTime, accepted ? @"接" : @"拒"];
}
