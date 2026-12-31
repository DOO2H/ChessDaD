<p align="center">
  <img src="assets/banner.png" alt="ChessDaD Banner" width="100%"/>
</p>

<h1 align="center">ChessDaD ♞</h1>
<p align="center">
  <b>Single-Player Chess Analysis Helper for iPhone 13 Pro Max (iOS 16.6, Dopamine roothide &amp; rootless)</b><br/>
  <b>مساعد تحليل الشطرنج الفردي — يعمل محلياً بمحرك Stockfish 19 + شبكة NNUE الكاملة</b>
</p>

---

> ### ⚠️ Scope Notice / تنبيه نطاق الاستخدام
> **English:** ChessDaD is built **strictly for single-player analysis against the computer (AI)** inside **ChessAIRumble**. Online/multiplayer chess apps (**Chess.com, Lichess, chess24, Play Magnus, Chess Kingdom, SocialChess, Chess Time, Chess Online+, Chess Universe, Chess Clash**, etc.) are **hard-blocked in code** even if the filter plist is modified, and the tweak automatically pauses if an in-app PvP/online screen is detected.
>
> **العربية:** أداة **ChessDaD** مصممة **حصراً للتحليل الفردي ضد الكمبيوتر (AI)** داخل تطبيق **ChessAIRumble**. جميع تطبيقات اللعب أونلاين (مثل Chess.com و Lichess و chess24 و Play Magnus وغيرها) **محظورة برمجياً داخل الكود** حتى لو تم تعديل ملف الفلتر، كما تتوقف الأداة تلقائياً إذا اكتشفت شاشة لعب أونلاين/PvP داخل التطبيق.

---

## ✨ Features / المميزات

| Feature | الوصف بالعربية |
|---|---|
| **Stockfish 19 + Full NNUE (`nn-1a298aa575a0.nnue`)** | محرك Stockfish 19 محلي بالكامل مدمج داخل الأداة مع دعم NEON + DotProd لرقاقة A15، مضبوط افتراضياً على نواتي الأداء (**2 Threads**) وذاكرة **64MB Hash** وحماية تلقائية ضد الحرارة. |
| **Real-Time Board Recognition & Auto Turn Detection** | التقاط فوري للرقعة عند تغيير العرض أو نهاية اللمس، وكشف تلقائي لنقلة الخصم (الكمبيوتر) وتحديث التحليل مباشرة بدون ضغط أي زر. |
| **MultiPV 3 + Path & Square Highlights** | إبراز مربع البداية (FROM) ومربع الوجهة (TO) بوضوح، مع تتبّع مسار القطعة: مسار **L** للحصان، خط مستقيم + نقاط مسار للقطع المنزلقة، وسهم للملك والرخ معاً عند التبييت، وأسهم معاينة لـ 2–3 نقلات قادمة (PV). |
| **Pre-Move & Post-Move Blunder Warning** | تحذير فوري **قبل اللعب** عند سحب القطعة أو تمريرها فوق مربع يؤدي إلى خطأ فادح (Inaccuracy / Mistake / Blunder) مع شرح السبب ("تترك الوزير بلا حماية"، "تسمح بكش مات في 2"). |
| **Educational Mode (Arabic RTL + English)** | لوحة شرح تعليمية قابلة للطي تشرح سبب أفضل نقلة (شوكة، تثبيت، سيخ، هجوم مكشوف، إنقاذ قطعة معلقة، أمان الملك، السيطرة على المركز) + تهديد آخر نقلة للخصم + "لماذا ليس النقلة الثانية؟". |
| **Live In-Game Menu & Settings Pane** | زر عائم قابل للسحب يلتصق بحواف الشاشة ويتجنب منطقة الرقعة تلقائياً؛ يفتح قائمة زجاجية سريعة داخل اللعبة لتغيير القوة (متوازن / سريع / أقصى دقة / تدريب Elo) والأسهم والمحاذاة فوراً، متزامنة مع الإعدادات عبر `jbroot()`. |

---

## 📦 Installation / التثبيت (Sileo)

1. Download the **roothide** `.deb` (`iphoneos-arm64e`) from the [Releases](https://github.com/DOO2H/ChessDaD/releases) page (or `rootless` for Dopamine rootless).
2. Open the `.deb` in **Sileo** and install, then respring.
3. On install, `postinst` automatically runs `chessdad-bind` to locate **ChessAIRumble** on your device and bind `ChessDaD.plist` strictly to its bundle ID.
   - If you install **ChessAIRumble** *after* installing ChessDaD, simply run `chessdad-bind` once in terminal (or NewTerm) and reopen the game.

---

## 🎯 One-Time Calibration / المعايرة (مرة واحدة)

1. Open **ChessAIRumble** and start a new game against the AI (standard starting position).
2. Tap the floating **♞** button → tap **معايرة / Calibrate** (and choose **White / Black** if needed).
3. ChessDaD learns all 12 piece templates + empty light/dark squares (synthesizing opposite-color templates automatically) and saves them under `jbroot("/Library/Application Support/ChessDaD/")`.

---

## 🧪 Automated Verification Results (Linux Core Suite + Stockfish 19 Full NNUE)

| Component | Measured Result |
|---|---|
| **CV Board Detection** (66 full mobile screenshots, 3 themes × 2 orientations) | **66 / 66 (100.0%)**, avg **0.8 ms** |
| **Piece Recognition** (60 random legal positions w/ last-move highlights) | **3839 / 3840 squares (99.97%)**, **59 / 60 exact 64/64 boards (98.3%)**, avg **2.7 ms** |
| **Full Pipeline Latency** (image → FEN → auto turn diff → SF19 MultiPV 3 → AR/EN explanation) | **3.9 ms** vision/diff + configured engine time |
| **Engine Strength vs Weak AI** (Skill Level 6, 100ms) | **6W – 0D – 0L (100%)** |
| **Engine Strength vs Strong AI** (`UCI_Elo 2500`, 300ms) | **6W – 0D – 0L (100%)** |
| **Engine Strength vs Fast Full SF19** (1t, 40ms) | **6W – 0D – 0L (100%)** |
| **Unit Tests** (Fork, Pin, Skewer, Discovered Attack, Hanging Save, Blunder Classifier, MultiPV Parser, Elo, 2-ply Turn Diff) | **102 / 102 Passed (100%)** |

---

## 📄 License
Stockfish 19 is licensed under GPLv3. ChessDaD is open-source under GPLv3.
