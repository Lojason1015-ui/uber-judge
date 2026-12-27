// Uber 接單卡解析：只取數字，不保留任何文字。-1 = 讀不到
#import <Foundation/Foundation.h>
typedef struct { BOOL isCard, addon; double amount, minutes, km, bonus; } UPCard;
UPCard UPParse(NSString *text);      // text：OCR 各行以換行分隔
NSString *UPText(UPCard c);          // 浮框顯示的字
