#import "UPParse.h"

static NSTextCheckingResult *find(NSString *pattern, NSString *t){
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:0 error:NULL];
    return [re firstMatchInString:t options:0 range:NSMakeRange(0, [t length])];
}
static NSString *group(NSTextCheckingResult *m, NSUInteger i, NSString *t){
    if (!m || [m rangeAtIndex:i].location == NSNotFound) return nil;
    return [t substringWithRange:[m rangeAtIndex:i]];
}
static double num(NSString *s){
    return s ? [[s stringByReplacingOccurrencesOfString:@"," withString:@""] doubleValue] : -1;
}

UPCard UPParse(NSString *text){
    UPCard c = { NO, NO, -1, -1, -1, -1, 0, NO };
    if (![text length]) return c;
    // 「接受」只當錨點：整行就是接受鈕才算接單卡
    NSTextCheckingResult *anchor = find(@"(?m)^[ \\t]*(接[ \\t]*受[ \\t]*(訂單)?|配[ \\t]*對)[ \\t]*$", text);
    if (!anchor) return c;
    c.isCard = YES;
    NSMutableString *t = [NSMutableString stringWithString:[text substringToIndex:[anchor range].location]];
    if (find(@"上樓|爬樓|打電話|來電|電聯|[0-9０-９]+[ \\t]*樓", t)) c.flags |= UPFlagStairs;
    if (find(@"現金|收現|貨到付款|找零|找錢", t)) c.flags |= UPFlagCash;
    if (find(@"備註", t)) c.flags |= UPFlagNote;
    // 雙單只認明寫的整行字樣（未用實機卡片驗證）；讀不出就當一般單
    if (find(@"(?m)^[ \\t]*(外送[ \\t]*[(（][ \\t]*2[ \\t]*[)）]|雙單|2[ \\t]*筆訂單)[ \\t]*$", t)) c.dbl = YES;
    // 加成先取出並挖掉，免得被當成總金額
    NSTextCheckingResult *b = find(@"(包含)?[ \\t]*基本報酬加成[ \\t]*[$＄][ \\t]*([0-9][0-9,]*(\\.[0-9]+)?)", t);
    if (b) { c.bonus = num(group(b, 2, t)); [t deleteCharactersInRange:[b range]]; }
    if ([t rangeOfString:@"新增"].location != NSNotFound) c.addon = YES;

    NSTextCheckingResult *a = find(@"(?m)^[ \\t]*([+＋][ \\t]*)?[$＄][ \\t]*([0-9][0-9,]*(\\.[0-9]+)?)[ \\t]*$", t);
    if (a) { c.amount = num(group(a, 2, t)); if (group(a, 1, t)) c.addon = YES; }

    // 「總計 N 分鐘 (M 公里)」；加單卡也有寫成「+ N 分鐘 (+ M 公里) 總計」
    NSTextCheckingResult *d = find(@"(?m)(?:總計[ \\t]*|^[^\\n0-9+＋]{0,4})([+＋][ \\t]*)?(([0-9])[ \\t]*小時[ \\t]*)?([0-9]{1,3})[ \\t]*分鐘[ \\t]*[(（][ \\t]*([+＋][ \\t]*)?([0-9]{1,3}(\\.[0-9]+)?)[ \\t]*公里", t);
    if (d) {
        NSString *h = group(d, 3, t);
        c.minutes = num(group(d, 4, t)) + (h ? [h doubleValue] * 60 : 0);
        c.km = num(group(d, 6, t));
        if (group(d, 1, t) || group(d, 5, t)) c.addon = YES;
    }
    return c;
}

void UPSplit(UPCard c, double *orig, double *bonus){
    *bonus = MAX(c.bonus, 0);
    *orig = c.amount < 0 ? 0 : MAX(c.amount - *bonus, 0);
}
UPCard UPManual(UPCard c, double orig, double bonus){
    c.bonus = MAX(bonus, 0);
    c.amount = MAX(orig, 0) + c.bonus;
    return c;
}
NSString *UPText(UPCard c){
    return c.isCard ? @"" : @"沒看到接受鈕\n不判讀";
}
