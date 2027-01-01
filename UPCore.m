#import "UPCore.h"
#include <math.h>

static double clamp(double v, double lo, double hi){ return MIN(MAX(v, lo), hi); }
UPSettings UPDefaults(void){
    UPSettings s = { UPModePanda, UPDefaultPanda, UPDefaultUber, UPDefaultGap };
    return s;
}
UPSettings UPClamp(UPSettings s){
    s.mode = s.mode == UPModeUber ? UPModeUber : UPModePanda;
    s.panda = clamp(s.panda, UPMinSetting, UPMaxSetting);
    s.uber = clamp(s.uber, UPMinSetting, UPMaxSetting);
    s.gap = clamp(s.gap, 0, UPMaxGap);
    return s;
}
UPSettings UPBump(UPSettings s, double dThreshold, double dGap){
    if (s.mode == UPModeUber) s.uber += dThreshold; else s.panda += dThreshold;
    s.gap += dGap;
    return UPClamp(s);
}
const char *UPModeName(int mode){ return mode == UPModeUber ? "只跑Uber" : "熊貓可跑"; }
double UPRate(double amount, double minutes, double gap){
    return (amount < 0 || minutes <= 0) ? -1 : amount * 60.0 / (minutes * 1.25 + gap);
}
double UPThreshold(UPSettings s, int w){
    if (s.mode != UPModeUber) return s.panda;
    return s.uber - MIN(MAX(w, 0), UPUberDrop);
}
BOOL UPShortPass(NSTimeInterval epoch, double amount, double minutes, double km, BOOL addon){
    BOOL y2027 = epoch >= 1798732800;
    return !addon && amount >= (y2027 ? 48 : 45) && minutes > 0 && minutes <= 8 && km >= 0 && km <= (y2027 ? 2.6 : 2.5);
}
int UPType(BOOL addon, BOOL dbl){ return addon ? UPTypeAddon : dbl ? UPTypeDouble : UPTypeNormal; }
NSString *UPTypeName(int type){ return type == UPTypeAddon ? @"加單" : type == UPTypeDouble ? @"雙單合計" : @"一般"; }
NSString *UPTypeLabel(int type){ return type == UPTypeAddon ? @"加單・空窗0" : type == UPTypeDouble ? @"雙單合計・空窗一次" : @"一般單"; }
UPJudge UPDecide(NSTimeInterval epoch, UPSettings s, double amount, double minutes, double km, int type, double waitSeconds){
    UPJudge j;
    BOOL addon = type == UPTypeAddon;
    j.type = type;
    j.wait = waitSeconds > 0 ? (int)(waitSeconds / 60) : 0; // 整分鐘，和畫面顯示一致
    j.rawWait = MAX(waitSeconds, 0) / 60.0;
    j.threshold = UPThreshold(s, addon ? 0 : j.wait);
    j.gap = addon ? 0 : s.gap; // 加單是在服務中接的，沒有另一段空窗
    j.rate = UPRate(amount, minutes, j.gap);
    j.verdict = j.rate < 0 ? UPUnknown
        : j.rate >= j.threshold - 1e-9 ? UPTake
        : j.rate >= j.threshold * UPGreyRatio - 1e-9 ? UPGrey : UPSkip;
    // 直通只把「灰區以上」判接，紅區不救
    j.shortPass = (j.verdict == UPTake || j.verdict == UPGrey) && UPShortPass(epoch, amount, minutes, km, addon);
    if (j.shortPass) j.verdict = UPTake;
    return j;
}
BOOL UPSwitchHint(UPSettings s, UPJudge j){ return s.mode == UPModePanda && j.type != UPTypeAddon && j.wait >= 10; }
NSString *UPVerdictName(UPVerdict v){
    return v == UPTake ? @"接" : v == UPGrey ? @"灰區" : v == UPSkip ? @"不接" : @"讀不全";
}
int UPHotZone(void){ return -1; }
void UPFloor(NSTimeInterval epoch, double *perTrip, double *perHour){
    BOOL y2027 = epoch >= 1798732800;
    *perTrip = y2027 ? 48 : 45;
    *perHour = y2027 ? 256.25 : 245;
}
NSString *UPFloorWarning(NSTimeInterval epoch, double amount, double bonus, double minutes, int type){
    if (type != UPTypeNormal || amount < 0) return nil;
    double trip, hour, base = amount - MAX(bonus, 0);
    UPFloor(epoch, &trip, &hour);
    if (base < trip - .05) return [NSString stringWithFormat:@"基本報酬 %.12g 低於每趟底線 %.0f", base, trip];
    double due = minutes > 0 ? minutes * hour / 60 : 0;
    if (base < due - .05) return [NSString stringWithFormat:@"基本報酬 %.12g 低於估計 %.0f 分鐘底線 %.1f", base, minutes, due];
    return nil;
}

NSString *UPFormula(double amount, double minutes, UPJudge j){
    BOOL addon = j.type == UPTypeAddon;
    NSString *money = amount < 0 ? @"?" : [NSString stringWithFormat:@"%.0f", amount];
    NSString *mins = minutes < 0 ? @"?" : [NSString stringWithFormat:@"%.0f", minutes];
    return [NSString stringWithFormat:@"%@ %@%@%@÷(%@分×1.25+空窗%.0f)=%@ 門檻%.0f %@%@",
            UPTypeName(j.type), addon ? @"+" : @"$", money, addon ? @"元" : @"", mins, j.gap,
            j.rate < 0 ? @"?" : [NSString stringWithFormat:@"%.0f", floor(j.rate + 1e-9)],
            j.threshold, UPVerdictName(j.verdict), j.shortPass && j.rate < j.threshold - 1e-9 ? @"（短單直通）" : @""];
}

int UPShadowFlip(double amount, double km, BOOL addon, UPJudge j){
    if (!addon || amount < 0 || km <= 0 || j.verdict == UPUnknown) return -1;
    return (j.verdict == UPTake && amount / km < 8.0) ? 1 : 0;
}

// 欄位順序（26 欄）：0時間 1事件 2模式 … 12等單分 … 19對應時間 20實際接拒 21原始金額 22原始加成 23原始等單分 24shadow_flip 25單型
NSString *const UPLogHeader = @"時間,事件,模式,金額,分鐘,公里,加成,含加成,加單,空窗估分鐘,J,門檻,等單分,判定,短單直通,原價,樓層旗,現金旗,備註旗,對應時間,實際接拒,原始金額,原始加成,原始等單分,shadow_flip,單型\n";
#define UPColumns 26
static NSString *cell(double v, NSString *fmt){ return v < 0 ? @"" : [NSString stringWithFormat:fmt, v]; }
static NSMutableArray *blank(NSString *time, NSString *event, int mode){
    NSMutableArray *a = [NSMutableArray arrayWithCapacity:UPColumns];
    for (int i = 0; i < UPColumns; i++) [a addObject:@""];
    [a replaceObjectAtIndex:0 withObject:time];
    [a replaceObjectAtIndex:1 withObject:event];
    [a replaceObjectAtIndex:2 withObject:[NSString stringWithUTF8String:UPModeName(mode)]];
    return a;
}
static NSString *join(NSArray *a){ return [[a componentsJoinedByString:@","] stringByAppendingString:@"\n"]; }
static void put(NSMutableArray *a, int i, NSString *v){ [a replaceObjectAtIndex:i withObject:v]; }
static NSMutableArray *cardRow(NSString *time, NSString *event, double amount, double minutes, double km, double bonus,
                               BOOL addon, int flags, UPSettings s, UPJudge j){
    NSMutableArray *a = blank(time, event, s.mode);
    put(a, 3, cell(amount, @"%.0f"));
    put(a, 4, cell(minutes, @"%.0f"));
    put(a, 5, cell(km, @"%.1f"));
    put(a, 6, cell(bonus, @"%.0f"));
    put(a, 7, bonus >= 0 ? @"1" : @"0");
    put(a, 8, addon ? @"1" : @"0");
    put(a, 9, [NSString stringWithFormat:@"%.0f", j.gap]);
    put(a, 10, cell(j.rate, @"%.1f"));
    put(a, 11, [NSString stringWithFormat:@"%.0f", j.threshold]);
    put(a, 12, [NSString stringWithFormat:@"%d", j.wait]);
    put(a, 13, UPVerdictName(j.verdict));
    put(a, 14, j.shortPass ? @"1" : @"0");
    put(a, 15, (amount >= 0 && bonus >= 0 && amount >= bonus) ? [NSString stringWithFormat:@"%.0f", amount - bonus] : @"");
    put(a, 16, (flags & 1) ? @"1" : @"0");
    put(a, 17, (flags & 2) ? @"1" : @"0");
    put(a, 18, (flags & 4) ? @"1" : @"0");
    put(a, 23, [NSString stringWithFormat:@"%.2f", j.rawWait]);
    put(a, 24, cell(UPShadowFlip(amount, km, addon, j), @"%.0f"));
    put(a, 25, UPTypeName(j.type));
    return a;
}
NSString *UPLogLine(NSString *time, double amount, double minutes, double km, double bonus, BOOL addon, int flags, UPSettings s, UPJudge j){
    return join(cardRow(time, @"判單", amount, minutes, km, bonus, addon, flags, s, j));
}
NSString *UPAdjustLine(NSString *time, NSString *cardTime, double amount, double minutes, double km, double bonus,
                       BOOL addon, int flags, UPSettings s, UPJudge j, double origAmount, double origBonus){
    NSMutableArray *a = cardRow(time, @"手調", amount, minutes, km, bonus, addon, flags, s, j);
    put(a, 19, cardTime);
    put(a, 21, cell(origAmount, @"%.0f"));
    put(a, 22, cell(origBonus, @"%.0f"));
    return join(a);
}
NSString *UPResetLine(NSString *time, int mode, double waitSeconds){
    double m = MAX(waitSeconds, 0) / 60.0;
    NSMutableArray *a = blank(time, @"歸零", mode);
    put(a, 12, [NSString stringWithFormat:@"%d", (int)m]);
    put(a, 23, [NSString stringWithFormat:@"%.2f", m]);
    return join(a);
}
NSString *UPActualLine(NSString *time, int mode, NSString *cardTime, BOOL accepted){
    NSMutableArray *a = blank(time, @"實際", mode);
    put(a, 19, cardTime);
    put(a, 20, accepted ? @"接" : @"拒");
    return join(a);
}
NSString *UPTripLine(NSString *time, NSString *event, int mode, double minutes){
    NSMutableArray *a = blank(time, event, mode);
    put(a, 23, [NSString stringWithFormat:@"%.2f", MAX(minutes, 0)]);
    return join(a);
}
double UPJudgeMinutes(double km, double sysMin){
    double base=6.0+2.2*km, given=sysMin>0 ? MAX(sysMin-base,0) : 0;
    return base+MAX(5.0-given,0);
}
BOOL UPClosed(NSString *to, double now){ // 台灣 12/31 08:00～1/1 04:00，水湳中央公園周邊
    if(![to length] || now<1798675200 || now>=1798747200 || [to rangeOfString:@"西屯區"].location==NSNotFound) return NO;
    for(NSString *r in @[@"中科路",@"凱旋",@"敦化路",@"大鵬路",@"經貿",@"啟航路",@"僑大八街"])
        if([to rangeOfString:r].location!=NSNotFound) return YES;
    return NO;
}
static const double kNightFrom=1798707600, kNightTo=1798732800; // 台灣 12/31 17:00～24:00
static const double kNightNeed=330; // 早上行情約215＋加成120
int UPNightTier(double amount, double cardMin, double bonus, double now, double idleSec){
    if(now<kNightFrom || now>=kNightTo || amount<0 || cardMin<=0 || bonus<=0) return -1;
    return amount*60.0/cardMin >= kNightNeed-UPDrop(idleSec)-1e-9 ? UPNormalTier : UPGrind;
}
NSString *UPNightText(double amount, double cardMin, double bonus, double km, double idleSec){
    double need=kNightNeed-UPDrop(idleSec);
    NSMutableString *s=[NSMutableString stringWithFormat:@"$%.0f　%.0f分　%.1f公里\n含加成$%.0f\n每分鐘$%.1f（今晚要%.1f）",
        amount, cardMin, km, bonus, floor(amount/cardMin*10)/10, need/60];
    if(amount*60.0/cardMin < need-1e-9) [s appendFormat:@"\n差$%.0f才接", ceil(need*cardMin/60-amount-1e-9)];
    return s;
}
double UPStackMinutes(double km, double card, BOOL errand, double delay){
    return MAX(card, 6.0+2.2*km+(errand?5.0:0))+delay;
}
int UPStackTier(double amount, double km, double card, BOOL errand, double delay, double need){
    if(amount<0 || km<0) return -1;
    return amount*60.0/UPStackMinutes(km,card,errand,delay) >= need-1e-9 ? UPNormalTier : UPGrind;
}
double UPDrop(double idleSec){ (void)idleSec; return 0; } // 0.7.0 拿掉等單降級
NSString *UPShotName(NSString *stamp, double amount, double km, double minutes){
    return [NSString stringWithFormat:@"%@_%.0f_%.1f_%.0f.jpg", stamp, amount, km, minutes];
}
NSString *UPShotLabel(NSString *name){
    NSArray *p = [[name stringByDeletingPathExtension] componentsSeparatedByString:@"_"];
    if (p.count != 4 || [[p objectAtIndex:0] length] != 11) return nil;
    NSString *t = [NSString stringWithFormat:@"%@:%@", [[p objectAtIndex:0] substringWithRange:NSMakeRange(5,2)], [[p objectAtIndex:0] substringWithRange:NSMakeRange(7,2)]];
    if ([[p objectAtIndex:1] doubleValue] < 0 || [[p objectAtIndex:2] doubleValue] < 0 || [[p objectAtIndex:3] doubleValue] < 0) return [t stringByAppendingString:@"（數字沒讀全）"];
    return [NSString stringWithFormat:@"%@ $%@ %@公里 %@分", t, [p objectAtIndex:1], [p objectAtIndex:2], [p objectAtIndex:3]];
}
BOOL UPWorthSaving(NSString *text, BOOL isCard){
    if (isCard) return YES;
    if (!text.length || [text rangeOfString:@"公里"].location == NSNotFound) return NO;
    return [text rangeOfString:@"接受"].location != NSNotFound || [text rangeOfString:@"配對"].location != NSNotFound;
}
double UPScale(int level){ return level == 0 ? 1.0 : level == 2 ? 1.5 : 1.25; }
int UPLeft(double start, double cardMin, double now){ return (int)ceil(cardMin-(now-start)/60.0-1e-9); }
static double pausedIn(NSArray *rests, double a, double b){
    double s=0;
    for(NSArray *r in rests){
        double f=[[r objectAtIndex:0] doubleValue], t=[[r objectAtIndex:1] doubleValue];
        if(t<=0) t=b;
        s+=MAX(0, MIN(t,b)-MAX(f,a));
    }
    return s;
}
static NSInteger byStart(id a, id b, void *c){ (void)c; return [[a objectForKey:@"start"] compare:[b objectForKey:@"start"]]; }
BOOL UPHour(NSArray *trips, NSArray *rests, double now, double *got, int *leftMin){
    double start=0, sum=0;
    for(NSDictionary *t in [trips sortedArrayUsingFunction:byStart context:NULL]){
        double ts=[[t objectForKey:@"start"] doubleValue];
        if(ts>now || ts<now-86400) continue;
        if(start<=0 || ts-start-pausedIn(rests,start,ts)>=3600){ start=ts; sum=0; }
        sum+=[[t objectForKey:@"amt"] doubleValue];
    }
    double used=start>0 ? now-start-pausedIn(rests,start,now) : 0;
    if(start<=0 || used>=3600) return NO;
    *got=sum; *leftMin=(int)ceil((3600-used)/60.0);
    return YES;
}
int UPTier(double amount, double km, double fat, double normal, double idleSec){
    if(amount<0 || km<0) return -1;
    double rate=amount*60.0/(6.0+2.2*km);
    double d=UPDrop(idleSec);
    return rate>=fat-d-1e-9 ? UPFat : (rate>=normal-d-1e-9 ? UPNormalTier : UPGrind);
}
NSString *UPTierName(int tier){ return tier==UPFat ? @"肥單" : tier==UPNormalTier ? @"普通" : tier==UPGrind ? @"功德單" : @"讀不全"; }
NSString *UPSimpleText(double amount, double minutes, double km, double fat, int tier, int type, double now, BOOL errand){
    NSMutableString *s=[NSMutableString stringWithFormat:@"$%@　%@分　%@公里%@",
        amount<0 ? @"?" : [NSString stringWithFormat:@"%.0f",amount], minutes<0 ? @"?" : [NSString stringWithFormat:@"%.0f",minutes],
        km<0 ? @"?" : [NSString stringWithFormat:@"%.1f",km], type==UPTypeNormal ? @"" : [@"　" stringByAppendingString:UPTypeName(type)]];
    if(tier<0) return s;
    double est=errand ? UPJudgeMinutes(km,minutes) : 6.0+2.2*km, need=fat*est/60.0-amount;
    if(errand){ if(tier==UPGrind) [s appendFormat:@"\n差$%.0f才接",ceil(need-1e-9)]; } // fat 傳入普通門檻
    else if(tier!=UPFat) [s appendFormat:@"\n離肥單差$%.0f",ceil(need-1e-9)];
    else [s appendFormat:@"\n超過肥單$%.0f",floor(-need+1e-9)];
    NSDateFormatter *f=[[NSDateFormatter alloc] init];
    [f setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
    [f setDateFormat:@"HH:mm"];
    if(est>6.0+2.2*km+1e-9) [s appendFormat:@"\n含跑腿%.0f分",ceil(est-6.0-2.2*km-1e-9)];
    [s appendFormat:@"\n每分鐘賺$%.1f　預估%@送完",amount/est,[f stringFromDate:[NSDate dateWithTimeIntervalSince1970:now+est*60]]];
    double trip, hour; UPFloor(now,&trip,&hour);
    if(type==UPTypeNormal && amount<trip-.05) [s appendFormat:@"\n⚠低於底線$%.0f",trip];
    return s;
}
NSString *UPStackText(double amount, double card, double km, BOOL errand, double delay, double need, int type){
    double t=UPStackMinutes(km,card,errand,delay), rate=amount*60.0/t;
    int ok=UPStackTier(amount,km,card,errand,delay,need)==UPNormalTier;
    NSMutableString *s=[NSMutableString stringWithFormat:@"%@ $%.0f　%.1f公里\n%@約%.0f分（含拖延%.0f分）\n時薪%.0f%@",
        UPTypeName(type), amount, km, type==UPTypeAddon ? @"多花" : @"", t, delay, floor(rate), ok ? @"" : [NSString stringWithFormat:@"，不到%.0f",need]];
    if(!ok) [s appendFormat:@"\n差$%.0f才接", ceil(need*t/60.0-amount-1e-9)];
    return s;
}
BOOL UPShow(BOOL front, double since, double now, BOOL busyUI){ return front && (busyUI || now-since<30); }
int UPTwoReads(NSString *first, NSString *now){ return !first ? 0 : [first isEqualToString:now] ? 1 : -1; }
double UPBase(double amount, double bonus){ return amount<0 ? amount : MAX(amount-MAX(bonus,0),0); }
NSString *UPCardLine(NSString *time, double amount, double minutes, double km, double bonus, int type, double fat, int tier){
    NSMutableArray *a=blank(time, @"判單", UPModeUber);
    put(a,3,cell(amount,@"%.0f")); put(a,4,cell(minutes,@"%.0f")); put(a,5,cell(km,@"%.1f"));
    put(a,6,cell(bonus,@"%.0f")); put(a,15,cell(UPBase(amount,bonus),@"%.0f"));
    put(a,11,[NSString stringWithFormat:@"%.0f",fat]); put(a,13,UPTierName(tier)); put(a,25,UPTypeName(type));
    return join(a);
}

// ---------- 時薪一行：最近一小時（不含休息）的基本金額換算 ----------
double UPShiftStart(double shift, double last, double now){ return (shift<=0 || now-last>3*3600) ? now : shift; }
static double UPActive(NSArray *rests, double a, double b){
    double s=b-a;
    for(NSArray *r in rests){
        double f=[[r objectAtIndex:0] doubleValue], t=[[r objectAtIndex:1] doubleValue];
        if(t<=0) t=b;
        s-=MAX(0, MIN(t,b)-MAX(f,a));
    }
    return s;
}
static NSInteger UPByTs(id a, id b, void *c){ (void)c; return [[a objectForKey:@"ts"] compare:[b objectForKey:@"ts"]]; }
NSString *UPPaceLine(NSArray *orders, NSArray *offers, NSArray *rests, double shift, double now, double fat, double normal){
    if(shift<=0) return nil;
    double total=UPActive(rests,shift,now);
    if(total<1200) return nil;
    double from=shift;
    if(total>3600){ double lo=shift, hi=now; for(int i=0;i<50;i++){ double m=(lo+hi)/2; if(UPActive(rests,m,now)>3600) lo=m; else hi=m; } from=hi; }
    double got=0, paid=0, busy=0, end=0; int missing=0;
    for(NSDictionary *o in [orders sortedArrayUsingFunction:UPByTs context:NULL]){
        double ts=[[o objectForKey:@"ts"] doubleValue], amt=[[o objectForKey:@"amt"] doubleValue], min=[[o objectForKey:@"min"] doubleValue];
        if(ts<from-1 || ts>now) continue;
        if(amt<=0){ missing++; continue; }
        got+=amt;
        if(min>0){ double e=ts+min*60; paid+=amt; if(e>end){ busy+=e-MAX(ts,end); end=e; } }
    }
    if(missing) return [NSString stringWithFormat:@"資料不全（缺%d單）", missing];
    double rate=got*3600.0/MIN(total,3600);
    if(rate>=fat-1e-9) return [NSString stringWithFormat:@"時薪%.0f｜高效", rate];
    if(rate>=normal-1e-9) return [NSString stringWithFormat:@"時薪%.0f｜正常", rate];
    int seen=0;
    for(NSNumber *t in offers) if(t.doubleValue>now-1200 && t.doubleValue<=now) seen++;
    NSString *why=(busy>0 && paid*60.0/busy<normal/60.0-1e-9) ? @"單價低" : seen<=1 ? @"單少" : @"空檔多";
    return [NSString stringWithFormat:@"時薪%.0f｜瞎跑：%@", rate, why];
}

BOOL UPNear(NSArray *trips, double ts, double amt){
    for(NSDictionary *t in trips)
        if(fabs([[t objectForKey:@"start"] doubleValue]-ts)<180 && fabs([[t objectForKey:@"amt"] doubleValue]-amt)<1) return YES;
    return NO;
}

BOOL UPShotTaken(NSArray *trips, double ts){
    for(NSDictionary *t in trips){ double s=[[t objectForKey:@"start"] doubleValue]; if(s>=ts-60 && s<=ts+600) return YES; }
    return NO;
}

double UPDotSize(BOOL big){ return big ? 38 : 30; }
double UPDotAlpha(double v){ return v<=0 ? 0.5 : MIN(MAX(v,0.2),0.9); }

double UPRowHeight(unsigned long count, double screenH){ return count ? MIN(38, floor((screenH-100)/count)) : 38; }

// ---------- 薪水紀錄 ----------
NSString *const UPPayHeader = @"日期,開始,送完,分鐘,基本,加成,平台該補,註";
static NSString *UPTaipei(double t, NSString *fmt){ // 固定台灣時間，不看手機時區
    NSDateFormatter *f=[[NSDateFormatter alloc] init];
    [f setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
    [f setTimeZone:[NSTimeZone timeZoneForSecondsFromGMT:8*3600]];
    [f setDateFormat:fmt];
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
}
static double UPNum(NSDictionary *o, NSString *k){ return [[o objectForKey:k] doubleValue]; }
static double UPCents(double v){ return floor(v*100+0.5+1e-7)/100; }
// 0.9.3 以前的補記沒有記號，但分鐘是卡片上的整數；真的計時不會剛好整數
static BOOL UPEstimated(NSDictionary *o){
    if([o objectForKey:@"est"]) return [[o objectForKey:@"est"] boolValue];
    double m=UPNum(o,@"min");
    return ![o objectForKey:@"type"] && fabs(m-floor(m+0.5))<1e-6;
}
NSString *UPPayDay(double start){ return UPTaipei(start-5*3600,@"yyyy-MM-dd"); }
double UPPayDue(NSDictionary *o){
    double amt=UPNum(o,@"amt"), trip, hour;
    if(amt<=0 || UPEstimated(o) || [[o objectForKey:@"type"] intValue]!=UPTypeNormal) return -1;
    UPFloor(UPNum(o,@"start"),&trip,&hour);
    return UPCents(MAX(MAX(trip, UPCents(floor(UPNum(o,@"min")+0.5)*hour/60))-amt, 0));
}
NSString *UPPayRow(NSDictionary *o){
    double amt=UPNum(o,@"amt"), due=UPPayDue(o);
    int type=[[o objectForKey:@"type"] intValue];
    NSMutableArray *note=[NSMutableArray array];
    if(amt<=0) [note addObject:@"缺金額"];
    if(UPEstimated(o)) [note addObject:@"補記（預估分鐘）"];
    if(type!=UPTypeNormal) [note addObject:UPTypeName(type)];
    if(![o objectForKey:@"bonus"]) [note addObject:@"沒記到加成和單型"];
    return [[NSArray arrayWithObjects:UPPayDay(UPNum(o,@"start")), UPTaipei(UPNum(o,@"start"),@"HH:mm"), UPTaipei(UPNum(o,@"end"),@"HH:mm"),
        [NSString stringWithFormat:@"%.0f",floor(UPNum(o,@"min")+0.5)],
        amt>0 ? [NSString stringWithFormat:@"%.12g",amt] : @"?",
        [o objectForKey:@"bonus"] ? [NSString stringWithFormat:@"%.12g",UPNum(o,@"bonus")] : @"?",
        due<0 ? @"無法算" : [NSString stringWithFormat:@"%.2f",due],
        [note componentsJoinedByString:@"、"], nil] componentsJoinedByString:@","];
}
NSString *UPPayDayLine(NSArray *orders, NSString *day){
    int n=0, bad=0, nob=0; double base=0, bonus=0, due=0;
    for(NSDictionary *o in orders){
        if(![UPPayDay(UPNum(o,@"start")) isEqualToString:day]) continue;
        double d=UPPayDue(o);
        n++; base+=MAX(UPNum(o,@"amt"),0); bonus+=UPNum(o,@"bonus");
        if(d<0) bad++; else due+=d;
        if(![o objectForKey:@"bonus"]) nob++;
    }
    if(!n) return [day stringByAppendingString:@"：0單"];
    NSMutableString *s=[NSMutableString stringWithFormat:@"%@：%d單，基本$%.12g，加成$%.12g，平台該補$%.2f",day,n,base,bonus,due];
    if(bad) [s appendFormat:@"，%d單無法算",bad];
    if(nob) [s appendFormat:@"，%d單沒記到加成",nob];
    return s;
}
NSString *UPPayText(NSArray *orders, NSString *version){
    NSMutableString *s=[NSMutableString stringWithFormat:@"Uber薪水 %@\n%@\n",version,UPPayHeader];
    NSMutableArray *days=[NSMutableArray array];
    for(NSDictionary *o in [orders sortedArrayUsingFunction:byStart context:NULL]){
        NSString *d=UPPayDay(UPNum(o,@"start"));
        if(![days containsObject:d]) [days addObject:d];
        [s appendFormat:@"%@\n",UPPayRow(o)];
    }
    for(NSString *d in days) [s appendFormat:@"%@\n",UPPayDayLine(orders,d)];
    return s;
}
