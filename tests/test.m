#import "../UPParse.h"
#import "../UPCore.h"
#import "../UPRoute.h"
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
    CHECK([UPFormula(c.amount,c.minutes,UPDecide(1798732799,UPDefaults(),c.amount,c.minutes,c.km,NO,0)) hasPrefix:@"一般 $?÷(31分×1.25+空窗8)=? "]);
    // 行程雷達卡：按鈕是「配對」
    NSString *radar = @"外送\n$73\n總計 20 分鐘 (4.4 公里)\n測試麵店 測試店\n臺中市南屯區測試路一段\n167號5f\n配對\n";
    c = UPParse(radar); CHECK(c.isCard && c.amount==73 && c.minutes==20 && fabs(c.km-4.4)<0.001 && !c.addon);
    CHECK([[UPRouteInfo(radar) objectForKey:@"shop"] length] && [[UPRouteInfo(radar) objectForKey:@"to"] rangeOfString:@"167號"].location!=NSNotFound);
    CHECK(!UPPickupSeen(@"測試麵店\n配對\n", @"測試麵店"));   // 卡片還在，不算接單
    CHECK(!UPParse(@"正在配對中 $50\n").isCard);
    // 沒有接受鈕（取餐畫面）不判
    CHECK(!UPParse(@"5分鐘\n1.6公里\n領取 1 份訂單\n完成取單\n").isCard);
    CHECK(!UPParse(@"請接受服務條款 $50\n").isCard);
    CHECK(!UPParse(nil).isCard);
    c = UPParse(@"$90\n接受\n"); CHECK(c.isCard && c.amount==90 && c.minutes<0 && c.km<0 && c.bonus<0 && !c.addon);
    CHECK([UPFormula(c.amount,c.minutes,UPDecide(1798732799,UPDefaults(),c.amount,c.minutes,c.km,NO,0)) rangeOfString:@"?分"].location!=NSNotFound);
    // 預設
    UPSettings P = UPDefaults(), U = P; U.mode = UPModeUber;
    CHECK(P.mode==UPModePanda && P.panda==260 && P.uber==200 && P.gap==8);
    NSTimeInterval y26 = 1798732799, y27 = 1798732800;
    // J = 金額×60÷(分鐘×1.25＋空窗)
    CHECK(fabs(UPRate(85,17,8)-85*60/29.25)<1e-9); CHECK(fabs(UPRate(85,17,0)-240)<1e-9);
    CHECK(UPRate(-1,17,8)<0); CHECK(UPRate(85,-1,8)<0); CHECK(UPRate(85,0,8)<0);
    // 熊貓可跑：固定 260
    CHECK(UPThreshold(P,0)==260 && UPThreshold(P,10)==260 && UPThreshold(P,60)==260);
    // 只跑 Uber：200，每分降 1，20 分觸底 180
    CHECK(UPThreshold(U,0)==200 && UPThreshold(U,1)==199 && UPThreshold(U,19)==181 && UPThreshold(U,20)==180 && UPThreshold(U,60)==180 && UPThreshold(U,-3)==200);
    // 判定邊界：20 分 → 分母 33；J=260 接，208 灰，低於 208 不接
    CHECK(UPDecide(y26,P,143,20,5,NO,0).verdict==UPTake);                 // 260
    CHECK(UPDecide(y26,P,142,20,5,NO,0).verdict==UPGrey);
    CHECK(UPDecide(y26,P,208*33/60.0,20,5,NO,0).verdict==UPGrey);
    CHECK(UPDecide(y26,P,114,20,5,NO,0).verdict==UPSkip);                 // 207.3
    CHECK(UPDecide(y26,U,110,20,5,NO,0).verdict==UPTake);                 // 200
    CHECK(UPDecide(y26,U,88,20,5,NO,0).verdict==UPGrey);                  // 160
    CHECK(UPDecide(y26,U,87,20,5,NO,0).verdict==UPSkip);
    CHECK(UPDecide(y26,U,99,20,5,NO,0).verdict==UPGrey && UPDecide(y26,U,99,20,5,NO,20*60).verdict==UPTake); // 180
    // 短單直通：8 分 → 分母 18
    UPJudge j = UPDecide(y26,P,63,8,2.5,NO,0); CHECK(j.shortPass && j.verdict==UPTake && fabs(j.rate-210)<1e-9);
    j = UPDecide(y26,P,62,8,2.5,NO,0); CHECK(!j.shortPass && j.verdict==UPSkip);   // 206.7：紅區不救
    j = UPDecide(y26,P,63,8,2.6,NO,0); CHECK(!j.shortPass && j.verdict==UPGrey);
    j = UPDecide(y26,P,63,8,2.5,YES,0); CHECK(!j.shortPass && j.verdict==UPTake && fabs(j.rate-378)<1e-9); // 加單空窗0
    j = UPDecide(y26,P,40,8,2.5,YES,0); CHECK(!j.shortPass && j.verdict==UPGrey);                          // 240，直通不適用加單
    CHECK(UPShortPass(y26,45,8,2.5,NO) && !UPShortPass(y26,44,8,2,NO) && !UPShortPass(y26,45,9,2,NO) && !UPShortPass(y26,45,8,-1,NO));
    CHECK(UPShortPass(y27,48,8,2.6,NO) && !UPShortPass(y27,47,8,2,NO) && !UPShortPass(y27,48,8,2.7,NO));
    // 切熊貓提示
    CHECK(!UPSwitchHint(P,UPDecide(y26,P,85,17,4,NO,599)));
    CHECK(UPSwitchHint(P,UPDecide(y26,P,85,17,4,NO,600)));
    CHECK(!UPSwitchHint(U,UPDecide(y26,U,85,17,4,NO,3600)));
    // 設定超出範圍拉回
    UPSettings bad = { 7, 10, 9999, -3 }; bad = UPClamp(bad);
    CHECK(bad.mode==UPModePanda && bad.panda==50 && bad.uber==600 && bad.gap==0);
    // 兩檔各記各的；浮框 −5／+5 只動目前模式
    UPSettings q = UPBump(P,-5,0); CHECK(q.panda==255 && q.uber==200);
    q.mode = UPModeUber; q = UPBump(q,10,0); CHECK(q.panda==255 && q.uber==210);
    CHECK(UPThreshold(q,0)==210 && UPThreshold(q,20)==190 && UPThreshold(q,60)==190);
    q.mode = UPModePanda; CHECK(UPThreshold(q,60)==255);
    q = UPBump(q,0,-1); CHECK(q.gap==7 && q.panda==255);
    CHECK(UPBump(q,9999,-99).panda==600 && UPBump(q,9999,-99).gap==0);
    // 加單：空窗一律 0，不受設定影響；一般單才加
    UPJudge a = UPDecide(y26,P,40,5,2,YES,0); CHECK(a.gap==0 && fabs(a.rate-384)<1e-9 && a.verdict==UPTake);
    UPJudge n = UPDecide(y26,P,40,5,2,NO,0); CHECK(n.gap==8 && fabs(n.rate-2400/14.25)<1e-9);
    UPSettings big = P; big.gap = 30; CHECK(UPDecide(y26,big,40,5,2,YES,0).rate==a.rate);
    CHECK([[[UPLogLine(@"T",40,5,2,-1,YES,0,P,a) componentsSeparatedByString:@","] objectAtIndex:9] isEqualToString:@"0"]);
    CHECK([[[UPLogLine(@"T",40,5,2,-1,NO,0,P,n) componentsSeparatedByString:@","] objectAtIndex:9] isEqualToString:@"8"]);
    // shadow_flip
    j = UPDecide(y26,U,143,17,5,YES,0); CHECK(UPShadowFlip(143,5,YES,j)==0);
    j = UPDecide(y26,U,60,8,10,YES,0); CHECK(j.verdict==UPTake && UPShadowFlip(60,10,YES,j)==1);
    CHECK(UPShadowFlip(60,-1,YES,j)==-1 && UPShadowFlip(60,10,NO,j)==-1);
    // 紀錄
    NSUInteger cols = [[UPLogHeader componentsSeparatedByString:@","] count];
    CHECK(cols==26);
    CHECK([UPLogLine(@"T",85,17,4.0,23,NO,UPFlagCash,P,UPDecide(y26,P,85,17,4.0,NO,90))
        isEqualToString:@"T,判單,熊貓可跑,85,17,4.0,23,1,0,8,174.4,260,1,不接,0,62,0,1,0,,,,,1.50,,一般\n"]);
    CHECK([[UPLogLine(@"T",-1,-1,-1,-1,YES,0,U,UPDecide(y26,U,-1,-1,-1,YES,0)) componentsSeparatedByString:@","] count]==cols);
    NSArray *line = [UPResetLine(@"T",UPModeUber,570) componentsSeparatedByString:@","];
    CHECK([line count]==cols && [[line objectAtIndex:1] isEqualToString:@"歸零"] && [[line objectAtIndex:2] isEqualToString:@"只跑Uber"]
          && [[line objectAtIndex:12] isEqualToString:@"9"] && [[line objectAtIndex:23] isEqualToString:@"9.50"]);
    line = [UPActualLine(@"T",UPModePanda,@"S",YES) componentsSeparatedByString:@","];
    CHECK([line count]==cols && [[line objectAtIndex:19] isEqualToString:@"S"] && [[line objectAtIndex:20] isEqualToString:@"接"]);
    CHECK([[[UPActualLine(@"T",UPModePanda,@"S",NO) componentsSeparatedByString:@","] objectAtIndex:20] isEqualToString:@"拒"]);
    // 旗標、顯示、熱區接口
    CHECK(UPParse(card("外送","$153","包含基本報酬加成 $41.00 現金付款","總計 31 分鐘 (10.5 公里)")).flags==UPFlagCash);
    CHECK(UPParse(card("外送","$85","需上樓\n備註","總計 17 分鐘 (4.0 公里)")).flags==(UPFlagStairs|UPFlagNote));
    CHECK(UPParse(card("外送","$85","5樓之1","總計 17 分鐘 (4.0 公里)")).flags==UPFlagStairs);
    CHECK(UPParse(card("外送","$85","文心路","總計 17 分鐘 (4.0 公里)")).flags==0);
    c = UPParse(card("新增外送訂單","+ $127","包含基本報酬加成 $20.00","總計 + 15 分鐘 (+ 2.0 公里)"));
    CHECK(UPType(c.addon,c.dbl)==UPTypeAddon && [UPTypeLabel(UPTypeAddon) isEqualToString:@"加單・空窗0"]);
    CHECK(UPHotZone()==-1);
    // 手動調整：總額 = 原價 + 加成
    double o, b;
    c = UPParse(card("外送","$85","包含基本報酬加成 $23.00","總計 17 分鐘 (4.0 公里)"));
    UPSplit(c,&o,&b); CHECK(o==62 && b==23);
    UPCard m = UPManual(c,o,b+10); CHECK(m.amount==95 && m.bonus==33 && m.minutes==17 && c.amount==85);
    m = UPManual(c,-5,-1); CHECK(m.amount==0 && m.bonus==0);
    UPCard u = { YES, NO, -1, 17, 4, -1, 0, NO }; UPSplit(u,&o,&b); CHECK(o==0 && b==0);
    u.amount=85; UPSplit(u,&o,&b); CHECK(o==85 && b==0);
    u.bonus=99; UPSplit(u,&o,&b); CHECK(o==0 && b==99);
    NSArray *adj = [UPAdjustLine(@"T2",@"T1",95,17,4,33,NO,0,P,UPDecide(y26,P,95,17,4,NO,0),85,23) componentsSeparatedByString:@","];
    CHECK([adj count]==cols && [[adj objectAtIndex:1] isEqualToString:@"手調"] && [[adj objectAtIndex:3] isEqualToString:@"95"]
          && [[adj objectAtIndex:6] isEqualToString:@"33"] && [[adj objectAtIndex:19] isEqualToString:@"T1"]
          && [[adj objectAtIndex:21] isEqualToString:@"85"] && [[adj objectAtIndex:22] isEqualToString:@"23"]);
    // 單型
    CHECK(UPType(NO,NO)==UPTypeNormal && UPType(YES,NO)==UPTypeAddon && UPType(NO,YES)==UPTypeDouble && UPType(YES,YES)==UPTypeAddon);
    CHECK([UPTypeLabel(UPTypeDouble) isEqualToString:@"雙單合計・空窗一次"] && [UPTypeLabel(UPTypeNormal) isEqualToString:@"一般單"]);
    for (NSString *mark in [NSArray arrayWithObjects:@"外送 (2)", @"外送（2）", @"雙單", @"2 筆訂單", nil]) {
        c = UPParse([NSString stringWithFormat:@"%@\n$90\n總計 19 分鐘 (4.4 公里)\n接受\n", mark]);
        CHECK(c.isCard && c.dbl && !c.addon && c.amount==90 && c.minutes==19);
    }
    // 讀不出是雙單就當一般單：品項 X2、地址、單一訂單都不算
    for (NSString *other in [NSArray arrayWithObjects:@"外送", @"獨享", @"X2", @"外送 (1)", @"文心路2段2號", @"領取 2 份餐點", nil])
        CHECK(!UPParse([NSString stringWithFormat:@"%@\n$90\n接受\n", other]).dbl);
    c = UPParse(@"雙單\n+ $45\n總計 + 8 分鐘 (+ 2 公里)\n接受\n"); CHECK(UPType(c.addon,c.dbl)==UPTypeAddon);
    // 演算行
    j = UPDecide(y26,P,45,8,2,UPTypeAddon,0);
    CHECK([UPFormula(45,8,j) isEqualToString:@"加單 +45元÷(8分×1.25+空窗0)=270 門檻260 接"]);
    j = UPDecide(y26,P,85,17,4,UPTypeNormal,0);
    CHECK([UPFormula(85,17,j) isEqualToString:@"一般 $85÷(17分×1.25+空窗8)=174 門檻260 不接"]);
    j = UPDecide(y26,P,90,19,4.4,UPTypeDouble,0);
    CHECK(j.gap==8 && [UPFormula(90,19,j) isEqualToString:@"雙單合計 $90÷(19分×1.25+空窗8)=170 門檻260 不接"]);
    CHECK([UPFormula(45,8,UPDecide(y26,P,45,8,2,UPTypeNormal,0)) hasSuffix:@"=150 門檻260 不接"]);
    CHECK([UPFormula(45,6,UPDecide(y26,U,45,6,2,UPTypeNormal,0)) hasSuffix:@"=174 門檻200 接（短單直通）"]);
    // 加單不吃等單下降、不跳切熊貓；一般與雙單照舊
    j = UPDecide(y26,U,45,8,2,UPTypeAddon,3600); CHECK(j.threshold==200 && j.wait==60);
    CHECK(UPDecide(y26,U,45,8,2,UPTypeNormal,3600).threshold==180);
    CHECK(UPDecide(y26,U,90,19,4,UPTypeDouble,3600).threshold==180);
    CHECK(!UPSwitchHint(P,UPDecide(y26,P,45,8,2,UPTypeAddon,3600)));
    CHECK(UPSwitchHint(P,UPDecide(y26,P,90,19,4,UPTypeDouble,600)));
    // 30×60÷(8×1.25)=180：起點 200 是灰區，不因等很久變接
    CHECK(UPDecide(y26,U,30,8,2,UPTypeAddon,3600).verdict==UPGrey);
    // log 單型欄（最後一欄）
    CHECK(cols==26 && [[UPLogHeader componentsSeparatedByString:@","] count]==26 && [UPLogHeader hasSuffix:@"shadow_flip,單型\n"]);
    for (int t = 0; t < 3; t++) {
        NSArray *row = [UPLogLine(@"T",90,19,4,-1,t==1,0,P,UPDecide(y26,P,90,19,4,t,0)) componentsSeparatedByString:@","];
        NSString *want = t==1 ? @"加單\n" : t==2 ? @"雙單合計\n" : @"一般\n";
        CHECK([row count]==26 && [[row lastObject] isEqualToString:want] && [[row objectAtIndex:9] isEqualToString:t==1 ? @"0" : @"8"]);
    }
    // 0.2.9（地址全是假的）
    {
        UPCard c=UPParse(@"新增外送訂單\n獨享\n+ $143\n+ 17 分鐘 (+ 5.0 公里) 總計\n測試店\n台中市北區測試路1號\n接受\n");
        CHECK(c.isCard && c.addon && c.amount==143 && c.minutes==17 && c.km==5.0);
        c=UPParse(@"新增外送訂單 (2)\n+ $60\n④ + 17 分鐘 (+ 3.5 公里) 總計\n接受\n");
        CHECK(c.addon && c.minutes==17 && c.km==3.5);
        CHECK(UPParse(@"$85\n5分鐘 (1.6公里)\n接受\n").minutes<0 || UPParse(@"$85\n5分鐘 (1.6公里)\n接受\n").minutes==5);
        NSDictionary *r=UPRouteInfo(@"文心路\n$85\n包含基本報酬加成 $23.00\n總計 17 分鐘 (4.0 公里)\n• 測試超市 範例店\n■ 406台灣臺中市北屯區範例里測試八\n路一段168號\n接受\n");
        CHECK([[r objectForKey:@"shop"] isEqualToString:@"測試超市 範例店"]);
        CHECK([[r objectForKey:@"to"] isEqualToString:@"臺中市北屯區範例里測試八路一段168號"]);
        r=UPRouteInfo(@"+ 17 分鐘 (+ 5.0 公里) 總計\n測試巧福\nTaiwan台中市台中市烏日區測試路\n二段150號\n接受");
        CHECK([[r objectForKey:@"to"] isEqualToString:@"台中市烏日區測試路二段150號"]);
        CHECK(UPRouteInfo(@"總計 17 分鐘 (4.0 公里)\n測試店\n臺中市北區測試路\n接受")==nil);  // 沒讀到「號」
        CHECK(UPRouteInfo(@"臺中市北區測試路1號\n接受")==nil);
        CHECK(UPRouteInfo(@"總計 17 分鐘 (4.0 公里)\n測試店\n臺中市北區測試路1號\n另一店\n臺中市西區範例街5號\n接受")==nil);
        NSString *app=UPAppURL(UPParse(@"$85\n包含基本報酬加成 $23.00\n總計 17 分鐘 (4.0 公里)\n接受"),r);
        CHECK([app hasPrefix:@"rider://q?src=uber&amt=85&bonus=23&km=4&min=17&shop=%E6%B8%AC"]);
        CHECK([app rangeOfString:@" "].location==NSNotFound && [app rangeOfString:@"&to=%E5%8F%B0"].location!=NSNotFound);
        CHECK([UPWebURL(r) hasPrefix:@"https://lojason1015-ui.github.io/rider/#t=%E5"]);
        CHECK([UPNavURL(r) hasSuffix:@"&travelmode=two-wheeler&dir_action=navigate"]);
        CHECK(UPAppURL(c,nil)==nil && UPWebURL(nil)==nil && UPNavURL(nil)==nil);
        // 底線
        CHECK(UPFloorWarning(1798732799,45,0,11,0)==nil); CHECK(UPFloorWarning(1798732799,44,0,5,0)!=nil);
        CHECK(UPFloorWarning(1798732800,47,0,5,0)!=nil); CHECK(UPFloorWarning(1798732800,48,0,11,0)==nil);
        CHECK(UPFloorWarning(1798732800,85,23,14,0)==nil); CHECK(UPFloorWarning(1798732800,85,23,17,0)!=nil); // 基本 62 < 17 分鐘底線 72.6 CHECK(UPFloorWarning(1798732800,61,0,18,0)!=nil);
        CHECK(UPFloorWarning(1798732800,10,0,5,1)==nil);
    }
    // 跟熊貓同一套
    CHECK(UPTier(107,4.7,280,250,0)==UPFat);
    CHECK(UPTier(50,4.7,280,250,0)==UPGrind);
    CHECK(UPTier(74,4.7,280,250,0)==UPNormalTier && UPTier(74,4.7,280,250,900)==UPNormalTier);
    CHECK(UPDrop(30)==0 && UPDrop(600)==0 && UPDrop(9999)==0); // 0.7.0：等單不降門檻
    // 0.8.0 派單原圖：檔名帶時間金額公里分鐘，事後對得上
    { NSString *n=UPShotName(@"0101-130512",85,4.2,17);
      CHECK([n isEqualToString:@"0101-130512_85_4.2_17.jpg"]);
      CHECK([UPShotLabel(n) isEqualToString:@"13:05 $85 4.2公里 17分"]);
      CHECK([UPShotLabel(UPShotName(@"0101-130512",-1,-1,-1)) isEqualToString:@"13:05（數字沒讀全）"]);
      CHECK(UPShotLabel(@"x.jpg")==nil);
      CHECK(UPWorthSaving(@"隨便",YES) && UPWorthSaving(@"4.2 公里\n接受",NO) && UPWorthSaving(@"配對\n3公里",NO));
      CHECK(!UPWorthSaving(@"您處於離線狀態",NO) && !UPWorthSaving(nil,NO)); }
    CHECK(UPScale(0)==1.0 && UPScale(1)==1.25 && UPScale(2)==1.5 && UPScale(9)==1.25 && UPScale(-1)==1.25);
    CHECK(UPLeft(1000,17,1000)==17 && UPLeft(1000,17,1061)==16 && UPLeft(1000,17,2020)==0 && UPLeft(1000,17,2200)==-3);
    {
        NSArray *tr=@[@{@"start":@1000000,@"amt":@60},@{@"start":@1001000,@"amt":@80}];
        double got=0; int left=0;
        CHECK(UPHour(tr,nil,1001200,&got,&left) && got==140 && left==40);
        CHECK(!UPHour(tr,nil,1004000,&got,&left));
        CHECK(UPHour(tr,@[@[@1000600,@1001600]],1004000,&got,&left) && left==10);
        CHECK(!UPHour(@[],nil,1,&got,&left));
    }
    CHECK(UPTier(-1,4.7,280,250,0)==-1);
    // 跨年管制區（只看送餐地址，西屯區那幾條路）
    CHECK(UPClosed(@"臺中市西屯區凱旋路1號",1798707600) && UPClosed(@"台中市西屯區經貿路二段1號",1798707600));
    CHECK(!UPClosed(@"臺中市北屯區敦化路一段1號",1798707600));                 // 同名路、不同區
    CHECK(!UPClosed(@"臺中市西屯區河南路1號",1798707600) && !UPClosed(nil,1798707600));
    CHECK(!UPClosed(@"臺中市西屯區凱旋路1號",1798675199) && !UPClosed(@"臺中市西屯區凱旋路1號",1798747200));
    // 跨年夜加成版：12/31 17:00～24:00，卡片有寫加成才用卡片分鐘判
    CHECK(UPNightTier(96,17,34,1798707600,0)==UPNormalTier);   // 5.6/分
    CHECK(UPNightTier(90,17,34,1798707600,0)==UPGrind);        // 5.3/分
    CHECK(UPNightTier(90,17,34,1798707600,1200)==UPGrind);      // 等單不降
    CHECK(UPNightTier(96,17,34,1798707599,0)==-1 && UPNightTier(96,17,34,1798732800,0)==-1);
    CHECK(UPNightTier(96,17,-1,1798707600,0)==-1 && UPNightTier(96,0,34,1798707600,0)==-1 && UPNightTier(-1,17,34,1798707600,0)==-1);
    CHECK([UPNightText(90,17,34,4.2,0) isEqualToString:@"$90　17分　4.2公里\n含加成$34\n每分鐘$5.2（今晚要5.5）\n差$4才接"]);
    // 雙單／加單：卡片分鐘與自估取長的，再加拖延
    CHECK(fabs(UPStackMinutes(3,9,NO,8)-20.6)<1e-9);    // 自估 12.6 較長
    CHECK(fabs(UPStackMinutes(3,20,NO,8)-28)<1e-9);     // 卡片 20 較長
    CHECK(fabs(UPStackMinutes(3,9,YES,8)-25.6)<1e-9);   // 跑腿再加 5
    CHECK(UPStackTier(45,3,9,NO,8,250)==UPGrind && UPStackTier(90,3,9,NO,8,250)==UPNormalTier);
    CHECK(UPStackTier(45,1,0,NO,0,250)==UPNormalTier && UPStackTier(-1,1,0,NO,0,250)==-1 && UPStackTier(45,-1,0,NO,0,250)==-1);
    CHECK([UPStackText(45,9,3,NO,8,250,UPTypeAddon) rangeOfString:@"多花約21分（含拖延8分）\n時薪131，不到250\n差$41才接"].location!=NSNotFound);
    CHECK([UPStackText(120,20,3,NO,8,250,UPTypeDouble) rangeOfString:@"約28分（含拖延8分）\n時薪257"].location!=NSNotFound);
    CHECK(fabs(UPJudgeMinutes(4.7,0)-21.34)<1e-9 && fabs(UPJudgeMinutes(4.7,19)-18.68)<1e-9 && fabs(UPJudgeMinutes(4.7,40)-16.34)<1e-9);
    CHECK([UPSimpleText(50,19,4.7,250,UPGrind,UPTypeNormal,1798732800,YES) rangeOfString:@"差$28才接"].location!=NSNotFound);
    CHECK([UPSimpleText(50,40,4.7,280,UPGrind,UPTypeNormal,1798732800,NO) rangeOfString:@"$50　40分　4.7公里\n離肥單差$27\n每分鐘賺$3.1"].location==0);
    CHECK([UPSimpleText(47,8,1,280,UPFat,UPTypeNormal,1798732800,NO) rangeOfString:@"低於底線$48"].location!=NSNotFound);
    CHECK([UPSimpleText(46,8,1,280,UPFat,UPTypeNormal,1798732799,NO) rangeOfString:@"低於底線"].location==NSNotFound);
    CHECK([[UPCardLine(@"t",50,21,4.7,-1,UPTypeNormal,282,UPGrind) componentsSeparatedByString:@","] count]==26);
    { // 0.5.9：出現 30 秒自己藏
        CHECK(UPShow(YES,100,129,NO) && !UPShow(YES,100,130,NO) && !UPShow(NO,100,101,NO) && UPShow(YES,100,500,YES) && !UPShow(NO,100,101,YES));
    }
    { // 0.5.7
        CHECK(UPTwoReads(nil,@"86/18/4.0")==0 && UPTwoReads(@"86/18/4.0",@"86/18/4.0")==1 && UPTwoReads(@"86/18/4.0",@"85/18/4.0")==-1);
        CHECK(UPBase(59,11)==48 && UPBase(59,-1)==59 && UPBase(-1,11)==-1);
        NSArray *f=[UPCardLine(@"t",86,18,4.0,18,UPTypeNormal,282,UPNormalTier) componentsSeparatedByString:@","];
        CHECK([[f objectAtIndex:3] isEqualToString:@"86"] && [[f objectAtIndex:6] isEqualToString:@"18"] && [[f objectAtIndex:15] isEqualToString:@"68"]);
        CHECK(UPTier(UPBase(86,18),4.0,282,250.2,0)==UPNormalTier && UPTier(86,4.0,282,250.2,0)==UPFat);
        CHECK(UPTripScreen(@"範例店\n前往取餐") && UPTripScreen(@"完成外送"));
        CHECK(!UPTripScreen(@"前往取餐\n接受") && !UPTripScreen(@"地圖 上線中") && !UPTripScreen(nil));
    }
    CHECK([UPCleanShop(@"• 測試便當 範例店(") isEqualToString:@"測試便當 範例店"]);
    CHECK([UPCleanShop(@">測試飯館 (範例店)") isEqualToString:@"測試飯館 (範例店)"]);
    CHECK([UPCleanShop(@"測試飯館（範例店）)") isEqualToString:@"測試飯館（範例店）"]);
    CHECK([UPCleanShop(@")·測試飯館（）") isEqualToString:@"測試飯館"]);
    CHECK([UPCleanShop(@"【範例】測試麵店") isEqualToString:@"【範例】測試麵店"]);
    // 接單偵測（假店名）
    CHECK(UPPickupSeen(@"測試便當 範例店\n前往取餐",@"測試便當 範例店"));
    CHECK(!UPPickupSeen(@"測試便當 範例店\n接受",@"測試便當 範例店"));
    CHECK(!UPPickupSeen(@"地圖 上線中",@"測試便當 範例店"));
    CHECK(!UPPickupSeen(@"AB",@"AB"));
    CHECK([UPTripLine(@"t",@"送達",UPModeUber,12.5) hasPrefix:@"t,送達,只跑Uber,"]);
    CHECK([[UPTripLine(@"t",@"送達",UPModeUber,12.5) componentsSeparatedByString:@","] count]==26);
    CHECK([UPAppleURL([NSDictionary dictionaryWithObject:@"shop" forKey:@"shop"]) hasPrefix:@"maps://?daddr=shop&"]);
    // 0.5.1：導航去店家，不去客人家；沒店名就不給
    NSDictionary *nr=[NSDictionary dictionaryWithObjectsAndKeys:@"shop",@"shop",@"home",@"to",nil];
    CHECK([UPNavURL(nr) rangeOfString:@"destination=shop&"].location!=NSNotFound && [UPNavURL(nr) rangeOfString:@"home"].location==NSNotFound);
    CHECK(UPNavURL([NSDictionary dictionaryWithObject:@"home" forKey:@"to"])==nil && UPAppleURL([NSDictionary dictionaryWithObject:@"home" forKey:@"to"])==nil);
    { // 時薪一行：滿 20 分鐘、282／250.2、瞎跑講原因
        double s=1000000, n=s+1800;
        #define ORD(t,a,m) [NSDictionary dictionaryWithObjectsAndKeys:@((double)(t)),@"ts",@((double)(a)),@"amt",@((double)(m)),@"min",nil]
        #define PACE(o,of,r,now) UPPaceLine(o,of,r,s,now,282,250.2)
        CHECK([PACE(@[ORD(s+100,150,20)],@[],@[],n) isEqualToString:@"時薪300｜高效"]);
        CHECK([PACE(@[ORD(s+100,130,20)],@[],@[],n) isEqualToString:@"時薪260｜正常"]);
        CHECK([PACE(@[ORD(s+100,90,20)],@[],@[],n) isEqualToString:@"時薪180｜瞎跑：單少"]);
        NSArray *of=[NSArray arrayWithObjects:@(n-100),@(n-300),@(n-600),nil];
        CHECK([PACE(@[ORD(s+100,90,20)],of,@[],n) isEqualToString:@"時薪180｜瞎跑：空檔多"]);
        CHECK([PACE(@[ORD(s+100,40,20)],of,@[],n) isEqualToString:@"時薪80｜瞎跑：單價低"]);
        NSArray *two=[NSArray arrayWithObjects:ORD(s+100,45,20),ORD(s+100,45,20),nil]; // 疊單時間重疊只算一次
        CHECK([PACE(two,@[],@[],n) isEqualToString:@"時薪180｜瞎跑：單少"]);
        CHECK([PACE(@[ORD(s+100,0,20)],@[],@[],n) isEqualToString:@"資料不全（缺1單）"]);
        CHECK(PACE(@[],@[],@[],s+1199)==nil && UPPaceLine(@[],@[],@[],0,n,282,250.2)==nil);
        NSArray *rest=[NSArray arrayWithObject:[NSArray arrayWithObjects:@(s+600),@(s+1800),nil]];
        CHECK([PACE(@[ORD(s+100,150,20)],@[],rest,s+3000) isEqualToString:@"時薪300｜高效"]);
        NSArray *old=[NSArray arrayWithObjects:ORD(s+100,500,20),ORD(s+7100,100,10),nil]; // 只看最近一小時
        CHECK([PACE(old,@[],@[],s+7200) isEqualToString:@"時薪100｜瞎跑：單少"]);
        CHECK(UPShiftStart(0,0,50)==50 && UPShiftStart(100,200,300)==100 && UPShiftStart(100,200,11001)==11001);
        #undef ORD
        #undef PACE
    }
    { NSArray *l=[NSArray arrayWithObject:[NSDictionary dictionaryWithObjectsAndKeys:@1000,@"start",@85,@"amt",nil]]; // 同一單不重記
      CHECK(UPNear(l,1100,85) && !UPNear(l,1300,85) && !UPNear(l,1100,60) && !UPNear(nil,1,1)); }
    { NSArray *l=[NSArray arrayWithObject:[NSDictionary dictionaryWithObject:@1000 forKey:@"start"]];
      CHECK(UPShotTaken(l,1000) && UPShotTaken(l,500) && !UPShotTaken(l,300) && !UPShotTaken(l,1100) && !UPShotTaken(nil,1)); }
    // 浮標設定跟熊貓同一套：小30／中38，透明度 0.2～0.9，預設 0.5
    CHECK(UPDotSize(NO)==30 && UPDotSize(YES)==38);
    CHECK(UPDotAlpha(0)==0.5 && UPDotAlpha(0.05)==0.2 && UPDotAlpha(2)==0.9 && UPDotAlpha(0.7)==0.7);
    // 選單太長要縮列高，「取消」不能掉到螢幕外
    CHECK(UPRowHeight(8,736)==38 && UPRowHeight(0,736)==38);
    CHECK(UPRowHeight(20,667)*20<=667-100 && UPRowHeight(20,667)>=24);
    { // 薪水紀錄
        double d=1798736400; // 台灣 2027-01-01 01:00
        #define PAY(st,a,m,...) [NSDictionary dictionaryWithObjectsAndKeys:@(st),@"start",@(a),@"amt",@(m),@"min",@((st)+(m)*60.0),@"end",__VA_ARGS__,nil]
        NSDictionary *o=PAY(d+36000,100.0,30.2,@20.0,@"bonus",@0,@"type");
        CHECK(fabs(UPPayDue(o)-28.13)<0.001);                                            // 30 分×256.25/60=128.13
        CHECK(fabs(UPPayDue(PAY(d+36000,100.0,30.5,@0,@"type"))-32.40)<0.001);           // 滿 30 秒進位成 31 分
        CHECK(fabs(UPPayDue(PAY(d+36000,45.0,5.1,@0,@"type"))-3)<0.001);                 // 每趟 48
        CHECK(fabs(UPPayDue(PAY(1798732799.0,45.0,5.1,@0,@"type")))<0.001);              // 2026 是 45
        CHECK(UPPayDue(PAY(d+36000,200.0,20.3,@0,@"type"))==0);                          // 給夠了＝0
        CHECK(UPPayDue(PAY(d+36000,100.0,30.2,@1,@"est"))<0);                          // 補記：分鐘是預估
        CHECK(UPPayDue(PAY(d+36000,100.0,30.2,@1,@"type"))<0 && UPPayDue(PAY(d+36000,100.0,30.2,@2,@"type"))<0); // 加單、雙單
        CHECK(UPPayDue(PAY(d+36000,0.0,30.2,@0,@"type"))<0);                             // 沒金額
        CHECK(UPPayDue(PAY(d+36000,100.0,30.0,@"x",@"old"))<0);                          // 舊版補記：沒記號、分鐘剛好整數
        CHECK([UPPayDay(d) isEqualToString:@"2026-12-31"]);                              // 凌晨 5 點前算前一天
        CHECK([UPPayDay(d+4*3600) isEqualToString:@"2027-01-01"]);
        CHECK([UPPayRow(o) isEqualToString:@"2027-01-01,11:00,11:30,30,100,20,28.13,"]);
        CHECK([UPPayRow(PAY(d+36000,100.0,30.2,@"x",@"old")) isEqualToString:@"2027-01-01,11:00,11:30,30,100,?,28.13,沒記到加成和單型"]);
        CHECK([UPPayRow(PAY(d+36000,100.0,30.0,@1,@"est",@0,@"bonus")) isEqualToString:@"2027-01-01,11:00,11:30,30,100,0,無法算,補記（預估分鐘）"]);
        CHECK([UPPayRow(PAY(d+36000,0.0,30.2,@0,@"bonus",@0,@"type")) isEqualToString:@"2027-01-01,11:00,11:30,30,?,0,無法算,缺金額"]);
        CHECK([UPPayRow(PAY(d+36000,60.0,30.2,@0,@"bonus",@1,@"type")) isEqualToString:@"2027-01-01,11:00,11:30,30,60,0,無法算,加單"]);
        CHECK([[UPPayHeader componentsSeparatedByString:@","] count]==[[UPPayRow(o) componentsSeparatedByString:@","] count]);
        NSArray *all=[NSArray arrayWithObjects:PAY(d+40000,60.0,20.2,@0,@"bonus",@1,@"type"),o,PAY(d,50.0,5.2,@5.0,@"bonus",@0,@"type"),nil];
        NSString *t=UPPayText(all,@"0.9.4");
        CHECK([t hasPrefix:@"Uber薪水 0.9.4\n日期,"]);
        CHECK([t rangeOfString:@"2026-12-31：1單，基本$50，加成$5，平台該補$0.00\n"].location!=NSNotFound);
        CHECK([t rangeOfString:@"2027-01-01：2單，基本$160，加成$20，平台該補$28.13，1單無法算\n"].location!=NSNotFound);
        CHECK([t rangeOfString:@"2026-12-31,01:00"].location < [t rangeOfString:@"2027-01-01,11:00"].location); // 依時間排
        CHECK([UPPayDayLine(all,@"2027-01-02") isEqualToString:@"2027-01-02：0單"]);
    }
    printf("%d checks, %d failed\n", total, fails);
    [pool drain];
    return fails!=0;
}
