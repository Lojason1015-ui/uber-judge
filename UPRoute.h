// 店名和送餐地址：只留在記憶體，用來按「查門牌／導航」。不寫紀錄。
// Uber 接單卡沒有店家地址，只有店名和送餐地址。
#import <Foundation/Foundation.h>
#import "UPParse.h"

NSString *UPCleanShop(NSString *s); // 去掉店名前後的辨識雜字
NSString *UPCleanAddress(NSString *s);      // 從「台中市」起算，去掉郵遞區號／台灣／重複市名
NSDictionary *UPRouteInfo(NSString *text);  // @{shop?, to}；找不到台中市地址回 nil
NSString *UPAppURL(UPCard c, NSDictionary *r); // 開「查門牌」App（rider://）；沒地址回 nil
NSString *UPWebURL(NSDictionary *r);        // 沒裝 App：網頁只查送餐門牌
NSString *UPNavURL(NSDictionary *r);        // Google Maps 機車導航到送餐地址
NSString *UPAppleURL(NSDictionary *r);                    // Google 開不了時退回 Apple 地圖
BOOL UPTripScreen(NSString *screen); // 接單後的畫面
BOOL UPPickupSeen(NSString *screen, NSString *shop);      // 接單後畫面出現剛才那張卡的店名（沒有接受鈕）
