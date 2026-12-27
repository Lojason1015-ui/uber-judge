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
    // 公式
    CHECK(UPThreshold(0)==350); CHECK(UPThreshold(5)==320); CHECK(UPThreshold(15)==260); CHECK(UPThreshold(40)==260); CHECK(UPThreshold(-3)==350);
    CHECK(fabs(UPRate(85,17)-240)<1e-9); CHECK(UPRate(-1,17)<0); CHECK(UPRate(85,-1)<0); CHECK(UPRate(85,0)<0);
    UPJudge j = UPDecide(143,17,0); CHECK(j.verdict==UPTake && j.wait==0 && j.threshold==350);
    j = UPDecide(85,17,3600); CHECK(j.verdict==UPSkip);                    // 240 < 260
    j = UPDecide(130,20,0); CHECK(j.verdict==UPGrey && j.more==7);         // 312: 第 7 分門檻 308
    j = UPDecide(130,20,6*60+59); CHECK(j.verdict==UPGrey && j.more==1 && j.wait==6);
    j = UPDecide(130,20,7*60); CHECK(j.verdict==UPTake && j.more==0);
    j = UPDecide(325,60,15*60); CHECK(j.verdict==UPTake);                  // 剛好 260
    j = UPDecide(325,60,0); CHECK(j.verdict==UPGrey && j.more==15);
    j = UPDecide(350,48,0); CHECK(j.verdict==UPTake);                      // 剛好 350
    j = UPDecide(-1,17,0); CHECK(j.verdict==UPUnknown);
    CHECK([UPLogLine(@"T",85,17,4.0,23,NO,UPDecide(85,17,0)) isEqualToString:@"T,判單,85,17,4.0,23,0,240.0,350,0,不接\n"]);
    CHECK([UPLogLine(@"T",-1,-1,-1,-1,YES,UPDecide(-1,-1,0)) isEqualToString:@"T,判單,,,,,1,,350,0,讀不全\n"]);
    NSUInteger cols = [[UPLogHeader componentsSeparatedByString:@","] count];
    CHECK(cols==11 && [[UPResetLine(@"T",9) componentsSeparatedByString:@","] count]==cols);
    printf("%d checks, %d failed\n", total, fails);
    [pool drain];
    return fails!=0;
}
