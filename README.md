# UberJudge 測試版（原始碼，未編譯、實機未測）

iOS 外送判單插件：A12/A13（瀏海機）、iOS 18.6、Dopamine（RootHide）。
注入 SpringBoard，只顯示一顆可拖曳的浮動「判」按鈕。按一下抓一次全畫面，
用 Vision（accurate、zh-Hant + en-US）讀字，浮框大字顯示：
金額、總分鐘、公里、基本報酬加成、是否加單（讀不到顯示 ?）。

## 安全界線（寫死在程式裡）

- 不自動點任何按鈕：「接受」只當派單卡辨識錨點，畫面沒這兩個字就不判。
- 不改 Uber App：filter plist 只注入 `com.apple.springboard`。
- 不存、不記錄客人姓名和地址：OCR 文字只在記憶體解析，解析完丟棄，
  不寫檔、不 log 原文。
- 抓圖前先隱藏自己的按鈕與浮框，避免入鏡；抓不到畫面顯示失敗、不崩。

## 解析規則（UJParser.c，tweak 與本機測試共用同一份）

- 大數字是總金額；「包含基本報酬加成 $X」先抓先排除，永遠不當金額。
- 「+ $X / + N 分鐘」是加單增加量，先抓先排除，不當總金額/總分鐘。
- 總分鐘：有「總/共」標記者優先，否則取最大的 N 分鐘（假設派單卡只有一個總分鐘，實機待驗）。
- 總金額：未排除的 $ 數字中最大者；OCR 漏 $ 時後備用整行純數字。

## 編譯（不要在本機 Linux 編）

arm64e 必須新版 ABI，只能 macOS + Xcode clang。已附 GitHub Actions
`.github/workflows/build.yml`（macos-14、roothide/theos、
`THEOS_PACKAGE_SCHEME=roothide ARCHS=arm64e TARGET=iphone:clang:latest:15.0`），
跑完在 Actions 下載 deb，workflow 會印 SHA-256。
`control` 的 Architecture 是 `iphoneos-arm64e`。

## ⚠️ 載入前先看：進安全模式怎麼移除

這是測試版，第一次載入有機會讓 SpringBoard 進安全模式（畫面跳 Safe Mode、
桌面圖示變少）。移除方法，照順序：

1. 安全模式下打開 Sileo/Zebra → 已安裝 → 找 UberJudge → 移除 → 重新啟動 SpringBoard（Respring）。
2. Sileo 開不起來：在安全模式畫面點「Restart」先重啟 SpringBoard，還是不行就
   用 Dopamine App 關掉「啟用插件」或重開機後不要啟用越獄，先移除再啟用。
3. 最後手段：SSH/檔案管理刪
   `/var/jb/Library/MobileSubstrate/DynamicLibraries/UberJudge.dylib` 與
   `UberJudge.plist`（RootHide 路徑），再 Respring。

建議第一次裝的時候人在家、手機有電、不要跑單中裝。

## 本機測試（解析器）

```
clang -std=c11 -Wall -Wextra -O1 -o /tmp/uj_test tests/test_parser.c UJParser.c -lm
/tmp/uj_test
```

涵蓋：一般單、含基本報酬加成、加單 +$/+分鐘、金額與加成混淆防呆、
加單金額不當總金額、無「接受」不判、全形符號與千分位。

## 狀態

- 解析器：本機測試通過（見交付回報）。
- Tweak 本體（浮動按鈕、抓圖、Vision）：**實機未測**，deb 尚未編譯交付。
  抓圖用私有函數 `_UICreateScreenUIImage` 動態解析，iOS 18.6 能否抓到
  Uber 畫面、Vision 讀派單卡準不準，都要實機驗。
