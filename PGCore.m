#import "PGCore.h"
NSString *const PGBuiltIn=@"PG1 2027-01-02 08:00 23:59 1:20,2:40,3:65,4:90,5:115,6:140,8:165,10:190,12:215,14:240,16:265,18:290,20:315,22:340,"
 "23:365,24:390,25:415,26:440,27:465,28:490,29:515,30:540,31:565,32:590,33:615,34:640,35:665,36:690,37:715,38:740,39:765,40:790,"
 "41:815,42:840,43:865,44:890,45:915,46:940,47:965,48:990,49:1015,50:1040,51:1065,52:1090,53:1115,54:1140,55:1165,56:1190,57:1215,58:1240,59:1265,60:1290,"
 "61:1310,62:1330,63:1350,64:1370,65:1390,66:1410,67:1430,68:1450,69:1470,70:1500";
static NSDateFormatter *fmt(NSString *f){
    NSDateFormatter *d=[[NSDateFormatter alloc] init];
    [d setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
    [d setTimeZone:[NSTimeZone timeZoneForSecondsFromGMT:8*3600]];
    [d setDateFormat:f];
    return d;
}
static double val(NSDictionary *d, NSString *k){ return [[d objectForKey:k] doubleValue]; }
@implementation PGPlan
@synthesize text=_text, from=_from, to=_to, top=_top, tiers=_tiers;
- (id)initText:(NSString *)t from:(double)f to:(double)e tiers:(NSArray *)a {
    if((self=[super init])){ _text=[t copy]; _from=f; _to=e; _tiers=[a copy]; _top=[[[a lastObject] objectAtIndex:1] intValue]; }
    return self;
}
+ (PGPlan *)parse:(NSString *)s {
    NSMutableArray *w=[NSMutableArray array];
    for(NSString *x in [s ?: @"" componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) if([x length]) [w addObject:x];
    if([w count]!=5 || ![[w objectAtIndex:0] isEqualToString:@"PG1"]) return nil;
    NSDateFormatter *d=fmt(@"yyyy-MM-dd HH:mm");
    NSDate *a=[d dateFromString:[NSString stringWithFormat:@"%@ %@",[w objectAtIndex:1],[w objectAtIndex:2]]];
    NSDate *b=[d dateFromString:[NSString stringWithFormat:@"%@ %@",[w objectAtIndex:1],[w objectAtIndex:3]]];
    if(!a || !b || [b timeIntervalSince1970]<=[a timeIntervalSince1970]) return nil;
    NSMutableArray *t=[NSMutableArray array];
    int pn=0, pm=0;
    for(NSString *x in [[w objectAtIndex:4] componentsSeparatedByString:@","]){
        NSArray *q=[x componentsSeparatedByString:@":"];
        if([q count]!=2) return nil;
        int n=[[q objectAtIndex:0] intValue], m=[[q objectAtIndex:1] intValue];
        if(n<=pn || m<=pm) return nil; // 單數和金額都要越來越大
        [t addObject:[NSArray arrayWithObjects:[NSNumber numberWithInt:n],[NSNumber numberWithInt:m],nil]];
        pn=n; pm=m;
    }
    // 23:59 結束＝含 23:59 那一分鐘
    return [[PGPlan alloc] initText:[w componentsJoinedByString:@" "] from:[a timeIntervalSince1970] to:[b timeIntervalSince1970]+60 tiers:t];
}
@end
int PGReward(PGPlan *p, int n){
    int m=0;
    for(NSArray *t in [p tiers]) if([[t objectAtIndex:0] intValue]<=n) m=[[t objectAtIndex:1] intValue];
    return m;
}
BOOL PGNext(PGPlan *p, int n, int *more, int *money){
    for(NSArray *t in [p tiers]) if([[t objectAtIndex:0] intValue]>n){
        *more=[[t objectAtIndex:0] intValue]-n; *money=[[t objectAtIndex:1] intValue]; return YES;
    }
    return NO;
}
int PGOrders(NSDictionary *r){
    int set=[[r objectForKey:@"orders"] intValue];
    if(set>0) return set;
    int a=(int)[[r objectForKey:@"splits"] count]+1, b=[[r objectForKey:@"addonTaken"] boolValue] ? 2 : 1;
    return a>b ? a : b;
}
double PGAmount(NSDictionary *r){ return val(r,@"amount")+([[r objectForKey:@"addonTaken"] boolValue] ? val(r,@"addonAmount") : 0); }
BOOL PGFinished(NSDictionary *r){
    if(![r isKindOfClass:[NSDictionary class]] || [[r objectForKey:@"void"] boolValue] || val(r,@"endTs")<=0) return NO;
    if([[r objectForKey:@"endBy"] isEqual:@"timeout"]) return NO;
    return val(r,@"endTs")-val(r,@"ts")>=60; // 不到一分鐘＝誤按
}
int PGCount(NSArray *recs, double from, double to){
    int n=0;
    for(NSDictionary *r in recs) if(PGFinished(r) && val(r,@"endTs")>=from && val(r,@"endTs")<to) n+=PGOrders(r);
    return n;
}
NSString *PGDay(double t){ return [fmt(@"yyyy-MM-dd") stringFromDate:[NSDate dateWithTimeIntervalSince1970:t-5*3600]]; }
double PGMoney(NSArray *recs, double now){
    double s=0, start=floor((now+3*3600)/86400)*86400-3*3600; // 台灣早上 5 點
    for(NSDictionary *r in recs) if(PGFinished(r) && val(r,@"endTs")>=start && val(r,@"endTs")<start+86400) s+=PGAmount(r);
    return s;
}
int PGNow(NSDictionary *a, int own){
    if(!a) return own;
    int n=[[a objectForKey:@"n"] intValue]+own-[[a objectForKey:@"own"] intValue];
    return n>0 ? n : 0;
}
static NSString *first(NSString *re, NSString *t){
    NSRegularExpression *r=[NSRegularExpression regularExpressionWithPattern:re options:NSRegularExpressionAnchorsMatchLines error:NULL];
    NSTextCheckingResult *m=[r firstMatchInString:t options:0 range:NSMakeRange(0,[t length])];
    return m ? [t substringWithRange:[m rangeAtIndex:1]] : nil;
}
BOOL PGOfficial(NSString *text, PGPlan *p, int *n, int *reward){
    NSString *t=[[text ?: @"" stringByReplacingOccurrencesOfString:@"," withString:@""] stringByReplacingOccurrencesOfString:@"＄" withString:@"$"];
    if(!p || [t rangeOfString:@"獎勵金額"].location==NSNotFound) return NO;
    // 同一天可能有好幾個活動：標題要有「$1500」和「0102」
    NSString *mmdd=[fmt(@"MMdd") stringFromDate:[NSDate dateWithTimeIntervalSince1970:[p from]]];
    if(!first([NSString stringWithFormat:@"(\\$\\s*%d\\s*_?\\s*%@)(?![0-9])",[p top],mmdd],t)) return NO;
    NSString *label=first(@"達成\\s*([0-9]{1,3})\\s*件數",t), *big=first(@"^\\s*([0-9]{1,3})\\s*$",t);
    NSString *money=first(@"\\$\\s*([0-9]{1,5})\\.00\\s*(?:\\n[^$]*)?達成\\s*[0-9]",t) ?: first(@"^\\s*[0-9]{0,3}\\s*\\$\\s*([0-9]{1,5})\\.00\\s*$",t);
    if(!label || !money) return NO;
    int l=[label intValue], g=[money intValue];
    // 大數字和「達成N件數」不同（或大數字沒讀到）：信跟獎金對得上的那個
    if(big && [big intValue]!=l){
        if(PGReward(p,[big intValue])==g) l=[big intValue];
        else if(PGReward(p,l)!=g) return NO;
    }
    *n=l; *reward=g;
    return YES;
}
NSString *PGBar(double money, PGPlan *p, int n, int reward, NSString *src, double now){
    // 一定要有「本時段」：PandaJudge 讀畫面時會跳過有這三個字的行，不會把這條當成派單。也不寫 $、公里、分鐘
    BOOL on=p && now>=[p from] && now<[p to];
    if(!on) return [NSString stringWithFormat:@"本時段 今天%.0f元",money];
    int a,b;
    NSString *tail=PGNext(p,n,&a,&b) ? [NSString stringWithFormat:@"再%d單→%d",a,b] : @"到頂了";
    if(reward!=PGReward(p,n)) tail=@"階梯不符";
    return [NSString stringWithFormat:@"本時段 今天%.0f元｜達標%d單 %d元(%@)｜%@",money+reward,n,reward,src,tail];
}
NSString *PGTell(PGPlan *p, int n, int reward){
    int a,b;
    if(!PGNext(p,n,&a,&b)) return [NSString stringWithFormat:@"本時段 %d單 達標%d元\n全拿到了",n,reward];
    int step=b-PGReward(p,n);
    NSString *s=[NSString stringWithFormat:@"本時段 %d單 達標%d元\n再%d單→%d元",n,reward,a,b];
    int a1,b1, prev=PGNext(p,n-1,&a1,&b1) ? a1 : 0;
    if(a==1 && prev==2) return [s stringByAppendingFormat:@"\n只差1單就多%d元，先別收工",step];
    int c,d; BOOL one=YES; // 從這裡起每單都有獎金
    for(int i=n;i<n+5;i++) if(PGNext(p,i,&c,&d) && c!=1) one=NO;
    int before=0,e=0;
    if(one && n>1 && PGNext(p,n-2,&before,&e) && before==2) return [s stringByAppendingFormat:@"\n之後每單都多%d元",step];
    return s;
}
