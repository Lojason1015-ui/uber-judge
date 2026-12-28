// Uber 接單卡解析：只取數字，不保留任何文字。-1 = 讀不到
#import <Foundation/Foundation.h>
// flags：畫面出現過的警告字（只記有沒有，不留原文）
enum { UPFlagStairs = 1, UPFlagCash = 2, UPFlagNote = 4 };
typedef struct { BOOL isCard, addon; double amount, minutes, km, bonus; int flags; BOOL dbl; } UPCard; // dbl：卡片明寫兩單合計
UPCard UPParse(NSString *text);      // text：OCR 各行以換行分隔
NSString *UPText(UPCard c);           // 不是接單卡時的提示
// 手動調整：總額 = 原價 + 加成
void UPSplit(UPCard c, double *orig, double *bonus);     // 調整起始值；讀不到的當 0
UPCard UPManual(UPCard c, double orig, double bonus);    // 負數當 0
