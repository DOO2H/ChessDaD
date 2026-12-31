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
3. On install, and every time ChessDaD's settings pane opens, the helper scans installed apps and identifies the target by **CFBundleIdentifier**, with **CFBundleExecutable** as a secondary key. Changing the app's display name does not change the binding.
4. Open **Settings → ChessDaD → التطبيق المستهدف (Target Application)** to choose an installed single-player chess app or return to automatic detection. After choosing an app, you can relaunch it from the prompt. Online chess apps are hidden from this list and remain blocked at runtime.

**العربية:** تتعرف الأداة على التطبيق بمعرّفه الثابت حتى إذا تغيّر اسمه. يمكنك اختيار التطبيق من الإعدادات ← ChessDaD ← **التطبيق المستهدف**.

## 🎯 Automatic Calibration / المعايرة التلقائية

1. Open **ChessAIRumble** and start a new game against the AI, showing the standard starting position.
2. ChessDaD detects the board corners and square size from the live window at the beginning of each new game, learns the current theme and piece set, and detects whether the board is flipped. It first tries to read an accessible board model from the app and falls back to screen recognition.
3. The SAN move strip can cross-check the position or reconstruct it when a complete history is available. If the reading is uncertain, ChessDaD hides the arrows.
4. You can request calibration again from the floating **♞** button → **معايرة / Calibrate**. Calibration is saved under `jbroot("/var/mobile/Library/ChessDaD/")`.

**العربية:** تحدد الأداة حدود الرقعة وحجم المربعات تلقائياً عند بداية كل مباراة جديدة، وتتعلم شكل القطع واتجاه الرقعة. إذا لم تكن القراءة موثوقة، تخفي الأسهم.

### Diagnostics / التشخيص

Enable **Settings → ChessDaD → Save Diagnostics** to save the discovered class/property list (classes.txt) and one board image (board.png) locally in `jbroot("/var/mobile/Library/ChessDaD/diag/")`. Turn the option off and on to save another report. These files are not uploaded.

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

### Additional Regression Tests

These tests ran on Linux x86-64. Synthetic tests use rendered images; the additional real-screenshot test uses two screenshots supplied from ChessAIRumble.

| Test | Result |
|---|---|
| Real ChessAIRumble screenshots (original start and midgame) | Both boards detected exactly; **64/64 squares** and white at the bottom on each |
| Real screenshots resized, JPEG-recompressed, and rearranged into flipped orientation | **18/18** images passed |
| Real-image tracking, model conflicts, refusal and SAN parsing | **13/13** checks passed |
| Adaptive calibration across five themes and both orientations | **10/10** starting positions; **40/40** later positions (**2560/2560** squares) |
| Low-confidence and occluded synthetic images | **5/5** refused |
| Objective-C model reader with mock classes | **14/14** checks passed |

See the tests directory for the test programs. The two original screenshots are in tests/real.

### Closed-loop games / اختبار المباريات الكامل

Frames were reconstructed from sprites and UI elements in the real screenshots. See [details and reproduction steps](tests/E2E_RESULTS.md).

| Opponent | W/D/L | Correct squares | Exact boards | Avg latency (ms) | Blunders warned | Adjudicated games |
|---|---|---|---|---|---|---|
| Skill 3 | 6/0/0 | 24256/24256 | 379/379 | 105.93 | 6/6 | 6 |
| Skill 10 | 4/2/0 | 38016/38016 | 594/594 | 104.64 | 6/6 | 6 |
| UCI_Elo 2000 | 6/0/0 | 30464/30464 | 476/476 | 105.77 | 6/6 | 6 |
| UCI_Elo 2500 | 5/1/0 | 30336/30336 | 474/474 | 104.93 | 6/6 | 6 |
| Full strength | 0/5/1 | 35264/35264 | 551/551 | 104.33 | 6/6 | 4 |

No frame was misread or refused. جميع المربعات والوضعيات في هذا الاختبار قُرئت بشكل صحيح.

### v1.0.1 target discovery

Run `python3 tests/test_discovery.py` on Linux with GNUstep installed. The test uses mock installed apps and covers renamed apps, automatic discovery, manual selection, blocked apps, upgrades and relaunching.

## 📄 License
Stockfish 19 is licensed under GPLv3. ChessDaD is open-source under GPLv3.
