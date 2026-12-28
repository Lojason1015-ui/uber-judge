#import "../UPParse.h"
#import "../UPCore.h"
#include <math.h>
static int total, fails;
#define CHECK(...) do{ total++; if(!(__VA_ARGS__)){ fails++; printf("FAIL line %d\n", __LINE__); } }while(0)
static NSString *card(const char *badge, const char *amt, const char *bonus, const char *time){
    return [NSString stringWithFormat:@"%@\n獨享\n%@\n%@\n%@\n店名\n地址\n接受\n",
        [NSString stringWithUTF8String:badge], [NSString stringWithUTF8String:amt],
        [NSString stringWithUTF8String:bonus], [NSString stringWithUTF8String:time]];
}
static void expect(UPCard c, double a, double m, double k, double b, BOOL addon){
    CHECK(c.isCard); CHECK(fabs(c.amount-a)<0.001); CHECK(c.minutes==m);
    CHECK(fabs(c.km-k)<0.001); CHECK(fabs(c.bonus-b)<0.001); CHECK(c.addon==addon);
}
int main(void){
    NSAutoreleasePool *pool = [NSAutoreleasePool new];
    expect(UPParse(card("外送","$153","包含基本報酬加成 $41.00 現金付款","總計 31 分鐘 (10.5 公里)")),153,31,10.5,41,NO);
    expect(UPParse(card("外送","$112","包含基本報酬加成 $30.00","總計 23 分鐘 (5.8 公里)")),112,23,5.8,30,NO);
    expect(UPParse(card("外送","$85","包含基本報酬加成 $23.00","總計 17 分鐘 (4.0 公里)")),85,17,4.0,23,NO);
    expect(UPParse(card("外送","$79","包含基本報酬加成 $21.00","總計 16 分鐘（3.9 公里）")),79,16,3.9,21,NO);
    expect(UPParse(card("新增外送訂單","+ $127","包含基本報酬加成 $20.00","總計 + 15 分鐘 (+ 2.0 公里)")),127,15,2.0,20,YES);
    expect(UPParse(card("外送","$1,020","包含基本報酬加成 $5","總計 1 小時 5 分鐘 (30 公里)")),1020,65,30,5,NO);
    // 只有加成、沒有總金額：不可拿加成頂替
    UPCard c = UPParse(card("外送","","包含基本報酬加成 $41.00","總計 31 分鐘 (10.5 公里)"));
    CHECK(c.amount<0 && c.bonus==41);
    CHECK([UPText(c) hasPrefix:@"$?"]);
    // 沒有接受鈕（取餐畫面）不判
    CHECK(!UPParse(@"5分鐘\n1.6公里\n領取 1 份訂單\n完成取單\n").isCard);
    CHECK(!UPParse(@"請接受服務條款 $50\n").isCard);
    CHECK(!UPParse(nil).isCard);
    c = UPParse(@"$90\n接受\n"); CHECK(c.isCard && c.amount==90 && c.minutes<0 && c.km<0 && c.bonus<0 && !c.addon);
    CHECK([UPText(c) rangeOfString:@"?分"].location!=NSNotFound);
    // 公式（2026）
    UPRules R = UPRulesAt(1798732799), N = UPRulesAt(1798732800); // 台灣時間跨年那一秒
    CHECK(R.start==350 && R.floor==260 && R.slope==4.5 && R.shortMin==45);
    CHECK(N.start==364 && N.floor==269 && N.slope==4.75 && N.shortMin==48);
    CHECK(UPThreshold(R,0)==350); CHECK(UPThreshold(R,5)==327.5); CHECK(UPThreshold(R,19)==264.5); CHECK(UPThreshold(R,20)==260); CHECK(UPThreshold(R,40)==260); CHECK(UPThreshold(R,-3)==350);
    CHECK(UPThreshold(N,0)==364); CHECK(UPThreshold(N,4)==345); CHECK(fabs(UPThreshold(N,19)-273.75)<1e-9); CHECK(UPThreshold(N,20)==269); CHECK(UPThreshold(N,40)==269);
    CHECK(fabs(UPRate(85,17)-240)<1e-9); CHECK(UPRate(-1,17)<0); CHECK(UPRate(85,-1)<0); CHECK(UPRate(85,0)<0);
    UPJudge j = UPDecide(R,143,17,5,YES,0); CHECK(j.verdict==UPTake && !j.shortPass && j.gap==0);
    j = UPDecide(R,85,17,4,NO,3600); CHECK(j.verdict==UPSkip && fabs(j.gap-20)<1e-9);
    j = UPDecide(R,130,20,5,NO,0); CHECK(j.verdict==UPGrey && j.more==9 && fabs(j.gap-38)<1e-9);
    j = UPDecide(R,130,20,5,NO,7*60); CHECK(j.verdict==UPGrey && j.old==UPTake);
    j = UPDecide(R,130,20,5,NO,9*60); CHECK(j.verdict==UPTake && j.more==0);
    j = UPDecide(R,325,60,9,NO,20*60); CHECK(j.verdict==UPTake);
    j = UPDecide(N,325,60,9,NO,20*60); CHECK(j.verdict==UPSkip);                 // 260 < 269
    j = UPDecide(N,130,20,5,NO,0); CHECK(j.verdict==UPGrey && j.more==11);        // ceil(52/4.75)
    j = UPDecide(R,-1,17,4,NO,0); CHECK(j.verdict==UPUnknown && j.old==UPUnknown);
    // 15 分的對照值（無寬限）
    CHECK(UPThreshold(R,15)==282.5); CHECK(UPThreshold(N,15)==292.75); CHECK(UPThreshold(R,1)==345.5);
    // 短單直通 45/8/2.5；1/1 起 48/8/2.6
    CHECK(R.shortMinutes==8 && R.shortKm==2.5 && N.shortMinutes==8 && N.shortKm==2.6);
    j = UPDecide(R,45,8,2.5,NO,0); CHECK(j.shortPass && j.verdict==UPTake && fabs(j.rate-270)<1e-9);
    CHECK(!UPShortPass(R,44,8,2,NO)); CHECK(!UPShortPass(R,45,9,2,NO)); CHECK(!UPShortPass(R,45,8,2.6,NO));
    CHECK(UPShortPass(N,48,8,2.6,NO)); CHECK(!UPShortPass(N,47,8,2,NO)); CHECK(!UPShortPass(N,48,8,2.7,NO));
    CHECK(!UPShortPass(R,45,8,-1,NO)); CHECK(!UPShortPass(R,45,-1,2,NO)); CHECK(!UPShortPass(R,45,8,2,YES));
    UPRules high = R; high.floor = 280; CHECK(!UPShortPass(high,45,8,2,NO));      // 不破地板
    // shadow_flip
    j = UPDecide(R,143,17,5,YES,0); CHECK(UPShadowFlip(143,5,YES,j)==0);
    j = UPDecide(R,60,8,10,YES,0); CHECK(j.verdict==UPTake && UPShadowFlip(60,10,YES,j)==1);
    CHECK(UPShadowFlip(60,-1,YES,j)==-1 && UPShadowFlip(60,10,NO,j)==-1);
    // 紀錄
    NSUInteger cols = [[UPLogHeader componentsSeparatedByString:@","] count];
    CHECK(cols==29);
    CHECK([UPLogLine(@"T",85,17,4.0,23,NO,UPFlagCash,R,UPDecide(R,85,17,4.0,NO,90)) isEqualToString:@"T,判單,85,17,4.0,23,1,0,240.0,345.50,105.5,,1,1.50,不接,0,不接,,,,62.0,193.5,146.3,133.3,19.6,-1.6,0,1,0\n"]);
    CHECK([UPLogLine(@"T",60,8,10,-1,YES,5,R,UPDecide(R,60,8,10,YES,0)) isEqualToString:@"T,判單,60,8,10.0,,0,1,360.0,350.00,,,0,0.00,接,0,接,1,,,,290.3,219.5,200.0,13.8,3.8,1,0,1\n"]);
    CHECK([[UPLogLine(@"T",-1,-1,-1,-1,YES,0,R,UPDecide(R,-1,-1,-1,YES,0)) componentsSeparatedByString:@","] count]==cols);
    NSArray *line = [UPResetLine(@"T",570) componentsSeparatedByString:@","];
    CHECK([line count]==cols && [[line objectAtIndex:12] isEqualToString:@"9"] && [[line objectAtIndex:13] isEqualToString:@"9.50"]);
    line = [UPActualLine(@"T",@"S",YES) componentsSeparatedByString:@","];
    CHECK([line count]==cols && [[line objectAtIndex:18] isEqualToString:@"S"] && [[line objectAtIndex:19] isEqualToString:@"接"]);
    CHECK([UPActualLine(@"T",@"S",NO) rangeOfString:@",S,拒,"].location!=NSNotFound);
    // 原價、空車三情境、打平、旗標、熱區接口
    UPExtra e = UPExtraOf(143,17,23,260);
    CHECK(e.orig==120); CHECK(fabs(e.k03-8580/26.35)<1e-9); CHECK(fabs(e.k08-8580/34.85)<1e-9); CHECK(fabs(e.k10-8580/38.25)<1e-9);
    CHECK(fabs(e.breakeven-33)<1e-9); CHECK(fabs(e.budget-11.75)<1e-9); CHECK(!UPMoveHint(e));
    CHECK(UPMoveHint(UPExtraOf(85,17,23,260))); CHECK(isnan(UPExtraOf(85,-1,23,260).budget) && !UPMoveHint(UPExtraOf(-1,17,-1,260)));
    CHECK(isnan(UPExtraOf(85,17,-1,260).orig) && isnan(UPExtraOf(20,17,23,260).orig));
    CHECK(UPParse(card("外送","$153","包含基本報酬加成 $41.00 現金付款","總計 31 分鐘 (10.5 公里)")).flags==UPFlagCash);
    CHECK(UPParse(card("外送","$85","需上樓\n備註","總計 17 分鐘 (4.0 公里)")).flags==(UPFlagStairs|UPFlagNote));
    CHECK(UPParse(card("外送","$85","5樓之1","總計 17 分鐘 (4.0 公里)")).flags==UPFlagStairs);
    CHECK(UPParse(card("外送","$85","文心路","總計 17 分鐘 (4.0 公里)")).flags==0);
    c = UPParse(card("新增外送訂單","+ $127","包含基本報酬加成 $20.00","總計 + 15 分鐘 (+ 2.0 公里)"));
    CHECK([UPText(c) isEqualToString:@"【疊單】+$127｜+15分｜+2.0公里\n原價 $107（加成 $20）"]);
    CHECK(UPHotZone()==-1);
    printf("%d checks, %d failed\n", total, fails);
    [pool drain];
    return fails!=0;
}
