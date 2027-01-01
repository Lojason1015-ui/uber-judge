#import "UPRoute.h"

static NSString *sub(NSString *s, NSString *p, NSString *with){
    return [[NSRegularExpression regularExpressionWithPattern:p options:0 error:NULL]
        stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0,[s length]) withTemplate:with];
}
static BOOL has(NSString *s, NSString *p){
    return [[NSRegularExpression regularExpressionWithPattern:p options:0 error:NULL]
        firstMatchInString:s options:0 range:NSMakeRange(0,[s length])]!=nil;
}
NSString *UPCleanAddress(NSString *s){
    s=[(s ?: @"") stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSRange a=[s rangeOfString:@"台中市"], b=[s rangeOfString:@"臺中市"];
    NSUInteger i=MIN(a.location,b.location);
    if(i!=NSNotFound) s=[s substringFromIndex:i];
    return sub(s,@"^([臺台]中市)(\\s*[臺台]中市)+",@"$1");
}
// 同一種括號的前後計數（全形半形算同一種）
static NSInteger opens(NSString *s, NSString *o, NSString *c){
    NSInteger n=0;
    for(NSUInteger i=0;i<[s length];i++){
        NSString *ch=[s substringWithRange:NSMakeRange(i,1)];
        if([o rangeOfString:ch].location!=NSNotFound) n++;
        else if([c rangeOfString:ch].location!=NSNotFound) n--;
    }
    return n;
}
NSString *UPCleanShop(NSString *s){
    NSArray *po=@[@"(（",@"[【"], *pc=@[@")）",@"]】"];
    NSString *junk=@" •●■◾▪·|｜-_~=+*.,，。、:：;；<>‹›「」'\"^`#";
    NSMutableString *m=[NSMutableString stringWithString:s ?: @""];
    BOOL again=YES;
    while(again && [m length]){
        again=NO;
        NSString *a=[m substringToIndex:1], *z=[m substringFromIndex:[m length]-1];
        BOOL cutA=[junk rangeOfString:a].location!=NSNotFound, cutZ=[junk rangeOfString:z].location!=NSNotFound;
        for(NSUInteger k=0;k<2;k++){
            NSString *o=[po objectAtIndex:k], *c=[pc objectAtIndex:k];
            NSInteger d=opens(m,o,c);
            if([c rangeOfString:a].location!=NSNotFound || ([o rangeOfString:a].location!=NSNotFound && d>0)) cutA=YES;
            if([o rangeOfString:z].location!=NSNotFound || ([c rangeOfString:z].location!=NSNotFound && d<0)) cutZ=YES;
            if([m length]>=2 && [c rangeOfString:z].location!=NSNotFound &&
               [o rangeOfString:[m substringWithRange:NSMakeRange([m length]-2,1)]].location!=NSNotFound){
                [m deleteCharactersInRange:NSMakeRange([m length]-2,2)]; again=YES; cutA=cutZ=NO; break;
            }
        }
        if(again) continue;
        if(cutZ){ [m deleteCharactersInRange:NSMakeRange([m length]-1,1)]; again=YES; }
        else if(cutA){ [m deleteCharactersInRange:NSMakeRange(0,1)]; again=YES; }
    }
    return m;
}
NSDictionary *UPRouteInfo(NSString *text){
    NSMutableArray *lines=[NSMutableArray array];
    for(NSString *l in [(text ?: @"") componentsSeparatedByString:@"\n"]){
        NSString *t=[l stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if([t length]) [lines addObject:t];
    }
    NSInteger end=-1, start=-1;
    for(NSInteger i=(NSInteger)[lines count]-1;i>=0;i--)
        if(has([lines objectAtIndex:i],@"^(接\\s*受\\s*(訂單)?|配\\s*對)$")){ end=i; break; }
    for(NSInteger i=end-1;i>=0;i--)
        if(has([lines objectAtIndex:i],@"分鐘\\s*[(（].*公里")){ start=i; break; }
    if(start<0) return nil;
    NSMutableString *shop=[NSMutableString string], *to=nil;
    for(NSInteger i=start+1;i<end;i++){
        NSString *l=[lines objectAtIndex:i];
        if([l isEqualToString:@"總計"]) continue;
        if(!to && has(l,@"[臺台]中市")) to=[NSMutableString stringWithString:l];
        else if(to){
            if([to rangeOfString:@"號"].location!=NSNotFound && has(l,@"[臺台]中市")) return nil; // 兩個送餐地址，不亂接
            [to appendString:l];
        }
        else [shop appendString:sub(l,@"^[•●■◾▪·|｜\\-\\s]+",@"")];
    }
    if(!to) return nil;
    NSString *addr=UPCleanAddress(to);
    NSRange no=[addr rangeOfString:@"號" options:NSBackwardsSearch];
    if(no.location==NSNotFound) return nil;   // 地址沒讀完整就不帶，免得查錯
    return [NSDictionary dictionaryWithObjectsAndKeys:addr,@"to",UPCleanShop(shop),@"shop",nil];
}
static NSString *enc(NSString *s){
    static NSCharacterSet *ok;
    if(!ok) ok=[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    return [s stringByAddingPercentEncodingWithAllowedCharacters:ok];
}
NSString *UPAppURL(UPCard c, NSDictionary *r){
    NSString *to=[r objectForKey:@"to"];
    if(![to length]) return nil;
    NSMutableString *u=[NSMutableString stringWithString:@"rider://q?src=uber"];
    if(c.amount>=0) [u appendFormat:@"&amt=%.12g",c.amount];
    if(c.bonus>=0) [u appendFormat:@"&bonus=%.12g",c.bonus];
    if(c.km>=0) [u appendFormat:@"&km=%.12g",c.km];
    if(c.minutes>=0) [u appendFormat:@"&min=%.12g",c.minutes];
    if([[r objectForKey:@"shop"] length]) [u appendFormat:@"&shop=%@",enc([r objectForKey:@"shop"])];
    [u appendFormat:@"&to=%@",enc(to)];
    if(c.addon) [u appendString:@"&stk=1"];
    if(c.dbl) [u appendString:@"&dbl=1"];
    return u;
}
NSString *UPWebURL(NSDictionary *r){
    NSString *to=[r objectForKey:@"to"];
    return [to length] ? [@"https://lojason1015-ui.github.io/rider/#t=" stringByAppendingString:enc(to)] : nil;
}
NSString *UPNavURL(NSDictionary *r){ // 導航去店家取餐（派單卡上店家只有店名），不去客人家
    NSString *shop=[r objectForKey:@"shop"];
    return [shop length] ? [NSString stringWithFormat:@"https://www.google.com/maps/dir/?api=1&destination=%@&travelmode=two-wheeler&dir_action=navigate",enc(shop)] : nil;
}
NSString *UPAppleURL(NSDictionary *r){
    NSString *shop=[r objectForKey:@"shop"];
    return [shop length] ? [NSString stringWithFormat:@"maps://?daddr=%@&dirflg=d",enc(shop)] : nil;
}
static NSString *squash(NSString *s){ return sub(s ?: @"",@"[\\s\\-()（）\\[\\]・·.,，。|｜]+",@""); }
BOOL UPTripScreen(NSString *screen){ // 取餐／外送中的畫面字樣（未用實機畫面核對）
    NSString *t=screen ?: @"";
    return has(t,@"前往取餐|確認取餐|取餐完成|完成取餐|確認取貨|開始外送|開始配送|完成外送|完成配送") && !has(t,@"接\\s*受|配\\s*對");
}
BOOL UPPickupSeen(NSString *screen, NSString *shop){
    NSString *n=squash(shop);
    if([n length]<3 || has(screen ?: @"",@"接\\s*受|配\\s*對")) return NO;
    if([n length]>6) n=[n substringToIndex:6];
    return [squash(screen) rangeOfString:n].location!=NSNotFound;
}
