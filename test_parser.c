// 解析器單元測試（本機 clang 直接跑：make -C tests test 或見 README）
#include "../UJParser.h"
#include <stdio.h>
#include <math.h>
#include <string.h>

static int fails = 0, total = 0;
static void check(const char *name, int cond) {
    total++;
    printf("%s %s\n", cond ? "PASS" : "FAIL", name);
    if (!cond) fails++;
}
static int eq(double a, double b) { return fabs(a - b) < 0.001; }

int main(void) {
    UJResult r;

    // 1) 一般單
    UJParse("$85.20\n18 分鐘 • 3.5 公里\n接受", &r);
    check("一般單 金額85.20", r.hasAmount && eq(r.amount, 85.20));
    check("一般單 18分鐘", r.hasMinutes && eq(r.minutes, 18));
    check("一般單 3.5公里", r.hasKm && eq(r.km, 3.5));
    check("一般單 非加單", !r.isAddon && !r.hasBaseBonus);

    // 2) 含基本報酬加成
    UJParse("$112.45\n包含基本報酬加成 $25.00\n22 分鐘 • 4.2 公里\n接受", &r);
    check("加成單 總金額112.45", r.hasAmount && eq(r.amount, 112.45));
    check("加成單 加成25", r.hasBaseBonus && eq(r.baseBonus, 25.00));
    check("加成單 22分鐘/4.2公里", eq(r.minutes, 22) && eq(r.km, 4.2));

    // 3) 加單 + $X / + N 分鐘
    UJParse("加單\n+ $43.10\n+ 9 分鐘\n總共 31 分鐘 • 5.8 公里\n接受", &r);
    check("加單 isAddon", r.isAddon);
    check("加單 增加金額43.10", r.hasAddonAmount && eq(r.addonAmount, 43.10));
    check("加單 增加9分鐘", r.hasAddonMinutes && eq(r.addonMinutes, 9));
    check("加單 總分鐘31(非9)", r.hasMinutes && eq(r.minutes, 31));
    check("加單 5.8公里", eq(r.km, 5.8));

    // 4) 金額與加成混淆防呆：加成比總金額大、且排在前面，也不能抓錯
    UJParse("包含基本報酬加成 $60.00\n$55.30\n15 分鐘 • 2.1 公里\n接受", &r);
    check("混淆防呆 金額55.30非60", r.hasAmount && eq(r.amount, 55.30));
    check("混淆防呆 加成60", r.hasBaseBonus && eq(r.baseBonus, 60.00));

    // 4b) 加單金額不能被當總金額（無總金額時金額應為 ?）
    UJParse("+ $43.10\n+ 9 分鐘\n接受", &r);
    check("加單防呆 無總金額", !r.hasAmount);
    check("加單防呆 無總分鐘", !r.hasMinutes);

    // 5) 無「接受」字樣不判
    int judged = UJParse("$85.20\n18 分鐘 • 3.5 公里\n拒絕", &r);
    check("無接受 不判", !judged && !r.hasAccept);

    // 6) 全形符號與千分位
    UJParse("＄1,234.50\n包含基本報酬加成 ＄100\n＋ 5 分鐘\n40 分鐘 • 12.0 公里\n接受", &r);
    check("全形 金額1234.50", r.hasAmount && eq(r.amount, 1234.50));
    check("全形 加成100", r.hasBaseBonus && eq(r.baseBonus, 100));
    check("全形 加單+5分鐘", r.isAddon && eq(r.addonMinutes, 5));
    check("全形 總分鐘40", eq(r.minutes, 40));

    printf("\n%d/%d passed\n", total - fails, total);
    return fails ? 1 : 0;
}
