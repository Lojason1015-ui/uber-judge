// UJParser.c — 見 UJParser.h。UTF-8 位元組比對中文關鍵字，不依賴 Foundation，
// 所以同一份程式能在 Linux 本機跑單元測試、也能編進 tweak。
#include "UJParser.h"
#include <string.h>
#include <stdlib.h>
#include <ctype.h>

#define MAX_SPANS 16
typedef struct { size_t start, end; } Span;
static Span g_spans[MAX_SPANS];
static int g_spanCount;

static void addSpan(size_t s, size_t e) {
    if (g_spanCount < MAX_SPANS) { g_spans[g_spanCount].start = s; g_spans[g_spanCount].end = e; g_spanCount++; }
}
static bool inSpan(size_t pos) {
    for (int i = 0; i < g_spanCount; i++)
        if (pos >= g_spans[i].start && pos < g_spans[i].end) return true;
    return false;
}

// 在 pos 解析數字（可含千分位逗號與小數點）。成功回傳結束位置，失敗回傳 pos。
static size_t parseNumber(const char *t, size_t pos, double *out) {
    size_t i = pos; bool any = false; char buf[32]; int bi = 0;
    while (t[i] && (isdigit((unsigned char)t[i]) || t[i] == ',' || t[i] == '.')) {
        if (isdigit((unsigned char)t[i])) any = true;
        if (t[i] != ',' && bi < 30) buf[bi++] = t[i];
        i++;
    }
    if (!any) return pos;
    buf[bi] = '\0';
    *out = strtod(buf, NULL);
    return i;
}
static size_t skipSpaces(const char *t, size_t i) {
    while (t[i] == ' ' || t[i] == '\t') i++;
    return i;
}
// pos 是否為 $ 或全形 ＄，回傳其位元組長度（0 = 不是）
static size_t dollarLen(const char *t, size_t i) {
    if (t[i] == '$') return 1;
    if ((unsigned char)t[i] == 0xEF && (unsigned char)t[i+1] == 0xBC && (unsigned char)t[i+2] == 0x84) return 3;
    return 0;
}
static size_t plusLen(const char *t, size_t i) {
    if (t[i] == '+') return 1;
    if ((unsigned char)t[i] == 0xEF && (unsigned char)t[i+1] == 0xBC && (unsigned char)t[i+2] == 0x8B) return 3;
    return 0;
}

bool UJParse(const char *t, UJResult *out) {
    memset(out, 0, sizeof(*out));
    g_spanCount = 0;
    if (!t) return false;
    size_t len = strlen(t);

    // 1) 錨點：沒有「接受」就不是派單卡，不判
    out->hasAccept = strstr(t, "接受") != NULL;
    if (!out->hasAccept) return false;

    // 2) 基本報酬加成：先抓、先排除，避免被當總金額
    const char *bonusKey = strstr(t, "基本報酬加成");
    if (bonusKey) {
        size_t i = (size_t)(bonusKey - t) + strlen("基本報酬加成");
        size_t limit = i + 48 < len ? i + 48 : len;
        for (; i < limit; i++) {
            size_t dl = dollarLen(t, i);
            if (dl) {
                double v; size_t j = skipSpaces(t, i + dl);
                size_t e = parseNumber(t, j, &v);
                if (e > j) { out->hasBaseBonus = true; out->baseBonus = v; addSpan(i, e); break; }
            }
        }
    }

    // 3) 加單：+ $X 與 + N 分鐘（增加量），抓完排除
    for (size_t i = 0; i < len; i++) {
        size_t pl = plusLen(t, i);
        if (!pl) continue;
        size_t j = skipSpaces(t, i + pl);
        size_t dl = dollarLen(t, j);
        if (dl) {
            double v; size_t k = skipSpaces(t, j + dl);
            size_t e = parseNumber(t, k, &v);
            if (e > k && !out->hasAddonAmount) {
                out->isAddon = true; out->hasAddonAmount = true; out->addonAmount = v; addSpan(i, e);
            }
            continue;
        }
        double v; size_t e = parseNumber(t, j, &v);
        if (e > j) {
            size_t k = skipSpaces(t, e);
            if (strncmp(t + k, "分鐘", strlen("分鐘")) == 0 && !out->hasAddonMinutes) {
                out->isAddon = true; out->hasAddonMinutes = true; out->addonMinutes = v; addSpan(i, e);
            }
        }
    }
    if (strstr(t, "加單")) out->isAddon = true;

    // 4) 總金額：未被排除的 $ 數字中最大者（大數字是總金額）
    for (size_t i = 0; i < len; i++) {
        size_t dl = dollarLen(t, i);
        if (!dl || inSpan(i)) continue;
        double v; size_t j = skipSpaces(t, i + dl);
        size_t e = parseNumber(t, j, &v);
        if (e > j && (!out->hasAmount || v > out->amount)) { out->hasAmount = true; out->amount = v; }
    }
    // 後備：整行只有數字（OCR 漏掉 $ 時），取 >= 10 的最大者
    if (!out->hasAmount) {
        const char *line = t;
        while (*line) {
            const char *nl = strchr(line, '\n');
            size_t ll = nl ? (size_t)(nl - line) : strlen(line);
            char buf[64]; if (ll > 63) ll = 63;
            memcpy(buf, line, ll); buf[ll] = '\0';
            char *p = buf; while (*p == ' ') p++;
            if (strncmp(p, "NT", 2) == 0) p += 2;
            double v; size_t e = parseNumber(p, 0, &v);
            if (e > 0) { size_t k = skipSpaces(p, e); if (p[k] == '\0' && v >= 10 &&
                (!out->hasAmount || v > out->amount)) { out->hasAmount = true; out->amount = v; } }
            if (!nl) break; line = nl + 1;
        }
    }

    // 5) 總分鐘：N 分鐘，排除加單的 + N；有「總/共」標記者優先，否則取最大者
    double bestMin = 0; bool haveMin = false;
    for (size_t i = 0; i < len; i++) {
        if (!isdigit((unsigned char)t[i]) || inSpan(i)) continue;
        if (i > 0 && (isdigit((unsigned char)t[i-1]) || t[i-1] == '.')) continue;
        double v; size_t e = parseNumber(t, i, &v);
        if (e == i) continue;
        size_t k = skipSpaces(t, e);
        if (strncmp(t + k, "分鐘", strlen("分鐘")) != 0) continue;
        // 「總共/共/總」在數字前 12 bytes 內 → 直接採用
        size_t back = i > 12 ? i - 12 : 0;
        char pre[16]; size_t pl2 = i - back; if (pl2 > 15) pl2 = 15;
        memcpy(pre, t + back, pl2); pre[pl2] = '\0';
        if (strstr(pre, "總") || strstr(pre, "共")) { bestMin = v; haveMin = true; break; }
        if (!haveMin || v > bestMin) { bestMin = v; haveMin = true; }
        i = e;
    }
    if (haveMin) { out->hasMinutes = true; out->minutes = bestMin; }

    // 6) 公里：N 公里 或 N km，取第一個
    for (size_t i = 0; i < len && !out->hasKm; i++) {
        if (!isdigit((unsigned char)t[i]) || inSpan(i)) continue;
        if (i > 0 && (isdigit((unsigned char)t[i-1]) || t[i-1] == '.')) continue;
        double v; size_t e = parseNumber(t, i, &v);
        if (e == i) continue;
        size_t k = skipSpaces(t, e);
        if (strncmp(t + k, "公里", strlen("公里")) == 0 ||
            (t[k] == 'k' && t[k+1] == 'm')) { out->hasKm = true; out->km = v; }
    }
    return true;
}
