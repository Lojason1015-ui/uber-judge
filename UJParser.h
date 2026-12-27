// UJParser.h — Uber 派單卡 OCR 文字解析（純 C，tweak 與本機測試共用同一份）
// 輸入：Vision 讀到的文字（UTF-8，行以 \n 分隔）。只在記憶體解析，不寫檔、不 log 原文。
#ifndef UJ_PARSER_H
#define UJ_PARSER_H

#include <stdbool.h>

typedef struct {
    bool hasAccept;        // 畫面有「接受」字樣（派單卡錨點；沒有就不判）
    bool hasAmount;        // 大數字總金額
    double amount;
    bool hasMinutes;       // 總分鐘
    double minutes;
    bool hasKm;            // 公里
    double km;
    bool hasBaseBonus;     // 基本報酬加成 $X（不是總金額）
    double baseBonus;
    bool isAddon;          // 加單（+ $X / + N 分鐘）
    bool hasAddonAmount;
    double addonAmount;    // 加單增加金額
    bool hasAddonMinutes;
    double addonMinutes;   // 加單增加分鐘
} UJResult;

// 解析 OCR 文字。回傳 hasAccept（false = 不是派單卡，呼叫端不要判）。
bool UJParse(const char *utf8Text, UJResult *out);

#endif
