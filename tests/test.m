#import "../PGCore.h"
#include <math.h>
#include <string.h>
static int total,fails;
#define CHECK(...) do{ total++; if(!(__VA_ARGS__)){ fails++; printf("FAIL line %d\n",__LINE__); } }while(0)
#define D(...) [NSDictionary dictionaryWithObjectsAndKeys:__VA_ARGS__,nil]
#define HAS(s,x) ([(s) rangeOfString:(x)].location!=NSNotFound)
static NSDictionary *rec(double a,double b,double amt){ return D(@(a),@"ts",@(b),@"endTs",@(amt),@"amount",@"manual",@"endBy"); }
static NSDictionary *with(NSDictionary *d,NSString *k,id v){ NSMutableDictionary *m=[NSMutableDictionary dictionaryWithDictionary:d]; [m setObject:v forKey:k]; return m; }
static NSString *page(const char *big,const char *money,const char *label){
    return [NSString stringWithFormat:@"達標/推薦活動\nQ01TTT_達標最高活動\n$1500_0102\n1月2日 週六, 08:00 - 1月2日 週六, 23:59\n剩餘時間 14 小時\n%@\n%@\n達成%@件數\n獎勵金額\n$1,500.00\n下個目標\n$20.00\n於任務區間再達成 1 單。",
        [NSString stringWithUTF8String:big],[NSString stringWithUTF8String:money],[NSString stringWithUTF8String:label]];
}
int main(void){
    NSAutoreleasePool *pool=[NSAutoreleasePool new];
    PGPlan *p=[PGPlan parse:PGBuiltIn];
    CHECK(p && [[p tiers] count]==62 && [p top]==1500);          // 62 個目標
    CHECK([p from]==1798848000 && [p to]==1798848000+16*3600);    // 1/2 08:00～23:59（含）
    int want[][2]={{0,0},{1,20},{6,140},{7,140},{8,165},{21,315},{22,340},{23,365},{30,540},{47,965},{58,1240},{60,1290},{61,1310},{69,1470},{70,1500},{71,1500}};
    for(unsigned i=0;i<sizeof want/sizeof*want;i++) CHECK(PGReward(p,want[i][0])==want[i][1]);
    int a=0,b=0;
    CHECK(PGNext(p,12,&a,&b) && a==2 && b==240); CHECK(PGNext(p,0,&a,&b) && a==1 && b==20); CHECK(!PGNext(p,70,&a,&b));
    CHECK(![PGPlan parse:nil] && ![PGPlan parse:@"PG1 x"] && ![PGPlan parse:@"PG1 2027-01-02 08:00 07:00 1:20"] && ![PGPlan parse:@"PG1 2027-01-02 08:00 23:59 2:20,1:40"]);
    CHECK([[[PGPlan parse:[p text]] tiers] isEqual:[p tiers]]);
    double s=[p from];
    NSDictionary *r=rec(s+100,s+1300,72.61);
    CHECK(PGFinished(r) && PGOrders(r)==1 && fabs(PGAmount(r)-72.61)<1e-9);
    CHECK(!PGFinished(with(r,@"void",@1)) && !PGFinished(with(r,@"endBy",@"timeout")) && !PGFinished(with(r,@"endTs",@0)) && !PGFinished(rec(s,s+20,50)));
    NSDictionary *two=with(r,@"splits",[NSArray arrayWithObject:@(s+700)]);
    CHECK(PGOrders(two)==2 && PGOrders(with(two,@"orders",@1))==1 && PGOrders(with(two,@"orders",@3))==3);
    NSDictionary *ad=with(with(r,@"addonTaken",@1),@"addonAmount",@50);
    CHECK(PGOrders(ad)==2 && fabs(PGAmount(ad)-122.61)<1e-9 && fabs(PGAmount(with(r,@"addonAmount",@50))-72.61)<1e-9); // 沒接的加單不算
    // 時段看完成時間
    CHECK(PGCount([NSArray arrayWithObjects:rec(s-900,s-1,50),rec(s-900,s,50),rec([p to]-900,[p to]-1,50),rec([p to]-900,[p to],50),two,with(r,@"void",@1),nil],s,[p to])==4);
    CHECK(PGCount([NSArray array],s,[p to])==0);
    // 今天的錢：早上 5 點換日
    double five=s-3*3600;
    NSArray *m=[NSArray arrayWithObjects:rec(five-1000,five-1,10),rec(five-1000,five,20),rec(five+80000,five+86399,40),rec(five+80000,five+86400,80),nil];
    CHECK(PGMoney(m,five)==60 && PGMoney(m,five+86399)==60 && PGMoney(m,five-1)==10 && PGMoney(m,five+86400)==80);
    CHECK([PGDay(five) isEqualToString:@"2027-01-02"] && [PGDay(five-1) isEqualToString:@"2027-01-01"]);
    // 校正
    CHECK(PGNow(nil,5)==5 && PGNow(D(@12,@"n",@10,@"own"),10)==12 && PGNow(D(@12,@"n",@10,@"own"),11)==13 && PGNow(D(@0,@"n",@3,@"own"),2)==0);
    // 官方頁
    int n=-1,g=-1;
    CHECK(PGOfficial(page("0","$0.00","0"),p,&n,&g) && n==0 && g==0);
    CHECK(PGOfficial(page("12","$215.00","12"),p,&n,&g) && n==12 && g==215);
    CHECK(PGOfficial(page("47","$965.00","47"),p,&n,&g) && n==47 && g==965);
    CHECK(PGOfficial(page("58","$1,240.00","58"),p,&n,&g) && n==58 && g==1240);
    CHECK(PGOfficial(page("12","$215.00","0"),p,&n,&g) && n==12 && g==215);   // 標籤永遠寫 0 的情況
    CHECK(PGOfficial(page("","$215.00","12"),p,&n,&g) && n==12 && g==215);    // 大數字沒讀到
    CHECK(!PGOfficial(page("72","$215.00","17"),p,&n,&g));                    // 兩個都對不上
    CHECK(PGOfficial(page("12","$200.00","12"),p,&n,&g) && n==12 && g==200);  // 官方金額跟階梯不同：照官方
    CHECK(PGOfficial(@"$1500_0102\n0 $0.00\n達成0件數 獎勵金額",p,&n,&g) && n==0 && g==0); // 左右併成一行
    CHECK(!PGOfficial([page("5","$115.00","5") stringByReplacingOccurrencesOfString:@"$1500_0102" withString:@"$300_0102"],p,&n,&g));  // 別的活動
    CHECK(!PGOfficial([page("5","$115.00","5") stringByReplacingOccurrencesOfString:@"$1500_0102" withString:@"$1500_0103"],p,&n,&g)); // 別天
    CHECK(!PGOfficial(@"$1500_0102\n所有目標\n目標 #12\n$290.00\n於任務區間再達成 18 單。",p,&n,&g) && !PGOfficial(nil,p,&n,&g));
    CHECK(!PGOfficial(page("12","","12"),p,&n,&g)); // 獎勵金額沒讀到：不可拿下面的 $1,500 頂替
    CHECK(PGOfficial([page("","","12") stringByReplacingOccurrencesOfString:@"達成12" withString:@"$215.00\n12\n達成12"],p,&n,&g) && n==12 && g==215); // 左右順序顛倒
    // 橫條
    CHECK([PGBar(1019,p,12,215,@"官方",s+10) isEqualToString:@"本時段 今天1234元｜達標12單 215元(官方)｜再2單→240"]);
    CHECK(HAS(PGBar(0,p,70,1500,@"估",s+10),@"到頂了") && HAS(PGBar(0,p,12,200,@"官方",s+10),@"階梯不符"));
    CHECK([PGBar(1019,p,12,215,@"官方",[p to]) isEqualToString:@"本時段 今天1019元"] && [PGBar(5,nil,0,0,@"估",s) isEqualToString:@"本時段 今天5元"]);
    // 提醒
    CHECK([PGTell(p,12,215) isEqualToString:@"本時段 12單 達標215元\n再2單→240元"]);
    CHECK(HAS(PGTell(p,13,215),@"只差1單就多25元") && HAS(PGTell(p,21,315),@"只差1單") && HAS(PGTell(p,7,140),@"只差1單"));
    CHECK(HAS(PGTell(p,22,340),@"之後每單都多25元") && !HAS(PGTell(p,23,365),@"之後") && !HAS(PGTell(p,24,390),@"之後") && !HAS(PGTell(p,5,115),@"差1單"));
    CHECK(HAS(PGTell(p,70,1500),@"全拿到了"));
    for(int i=1;i<=71;i++){ NSString *t=[PGTell(p,i,PGReward(p,i)) stringByAppendingString:PGBar(1,p,i,PGReward(p,i),@"估",s)];
        CHECK(HAS(t,@"本時段") && !HAS(t,@"$") && !HAS(t,@"公里") && !HAS(t,@"分鐘")); }
    printf("%d checks, %d failed\n",total,fails);
    [pool drain];
    return fails!=0;
}
