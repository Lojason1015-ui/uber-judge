// 達標欄的純計算（可在電腦上測）。讀 PandaJudge 的紀錄，不寫它的任何檔案
#import <Foundation/Foundation.h>
@interface PGPlan : NSObject { NSString *_text; double _from,_to; int _top; NSArray *_tiers; }
@property(nonatomic,readonly) NSString *text;   // 原文，存檔用
@property(nonatomic,readonly) double from,to;   // [from,to)
@property(nonatomic,readonly) int top;          // 活動最高獎金，也用來認畫面
@property(nonatomic,readonly) NSArray *tiers;   // [[單數,累計總額],…]
+ (PGPlan *)parse:(NSString *)s;                // 「PG1 2027-01-02 08:00 23:59 1:20,2:40」，看不懂回 nil
@end
extern NSString *const PGBuiltIn;               // 2027-01-02 的階梯
int PGReward(PGPlan *p, int n);                 // 跑 n 單累計拿多少（只拿最高一階）
BOOL PGNext(PGPlan *p, int n, int *more, int *money); // 再幾單到下一階；到頂回 NO
int PGOrders(NSDictionary *r);                  // 一筆紀錄幾單，同 PandaJudge 的 PJOrders
double PGAmount(NSDictionary *r);               // 基本＋加碼＋有接的加單
BOOL PGFinished(NSDictionary *r);               // 作廢、沒結束、逾時收尾、誤按不算
int PGCount(NSArray *recs, double from, double to); // 看完成時間
NSString *PGDay(double t);                      // 台灣日期，凌晨 5 點前算前一天
double PGMoney(NSArray *recs, double now);      // 今天已完成的單
// 校正點：{n 單數, own 當時自己數的, reward 官方獎勵(選), src 官方/手動}
int PGNow(NSDictionary *anchor, int own);
// 讀「達標」頁。認得才回 YES；reward 是畫面上的官方金額
BOOL PGOfficial(NSString *text, PGPlan *p, int *n, int *reward);
NSString *PGBar(double money, PGPlan *p, int n, int reward, NSString *src, double now);
NSString *PGTell(PGPlan *p, int n, int reward);  // 單數變多時跳的那句
