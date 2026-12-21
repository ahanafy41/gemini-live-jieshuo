# Gemini Live for Jieshuo (Commentary Screen Reader / CSR)

إضافة محادثة صوتية ومرئية مباشرة بالكاميرا والميكروفون مع Gemini Live لقارئ الشاشة **Jieshuo (جيشو / CSR)** للمكفوفين وضعاف البصر على أندرويد، بواجهة مختصرة لتقليل السحبات.

- تطوير: **أحمد حنفي**
- فكرة: **فريد محمد**

## المميزات

- محادثة صوتية مباشرة عبر الميكروفون.
- بث مرئي مباشر من الكاميرا مع دعم تبديل الكاميرا (أمامية أو خلفية) وتشغيل الفلاش عبر نظام أندرويد.
- دعم التبديل بين عدة نماذج لبث Gemini المباشر من الإعدادات.
- إضافة أكثر من مفتاح Gemini API وحفظها محلياً، مع اختيار المفتاح النشط يدوياً من الإعدادات.
- دعم 16 صوتاً (الافتراضي: `Fola`) وتخصيص تعليمات المساعد.
- دعم اختياري لمفتاح **Tavily** للبحث في الإنترنت أثناء المحادثة (في وضعي `Gemini Live 1` و `Gemini 4 Live`).
- شاشة مساعدة تعرض خطوات الاستخدام سطراً بسطر للتنقل بالسحب.
- تقليل السحبات في جميع الشاشات عبر إزالة العناوين المكررة وإخفاء السجل التقني افتراضياً.

## النماذج المتاحة

- **Gemini Live 1** (`models/gemini-live-1`): النموذج الافتراضي.
- **Gemini 4 Live** (`models/gemini-4-live`): نموذج الجيل الرابع للبث المباشر.
- **Gemini Live Duplex 1 (تجريبي)** (`models/gemini-live-duplex-1`): نموذج تجريبي مزدوج الاتجاه (Full-Duplex) يدعم الصوت والفيديو المتزامنين بدون تناوب الأدوار.

## التثبيت

1. حمّل ملف الإضافة مباشرة: [تنزيل Gemini Live.xpk](https://github.com/ahanafy41/gemini-live-jieshuo/releases/download/v1.0.0/Gemini.Live.xpk) (أو من [صفحة الإصدارات](https://github.com/ahanafy41/gemini-live-jieshuo/releases)).
2. افتح الملف باستخدام قارئ الشاشة **Jieshuo** لتثبيت الإضافة تلقائياً، أو انسخ ملف `main.lua` داخل مجلد أدوات Jieshuo.
3. امنح الإضافة صلاحية الميكروفون والكاميرا عند أول استخدام.

## طريقة الاستخدام

1. افتح الإعدادات ثم زر **إدارة المفاتيح** (يُقرأ وصفه الصوتي كـ `إدارة مفاتيح API، المفتاح النشط...`).
2. اضغط **إضافة مفتاح جديد**، واكتب اسماً للمفتاح، وألصق مفتاح Gemini API، ثم اضغط حفظ.
3. ارجع للشاشة الرئيسية واضغط **بدء البث** ثم **ابدأ المحادثة**.
4. بعد بدء البث ستظهر أزرار **تشغيل الكاميرا**، و**تبديل** (وصفها الصوتي `تبديل الكاميرا`)، و**تشغيل الفلاش**.
5. عند حدوث أي خطأ يمكنك الضغط على **إظهار السجل التقني** داخل شاشة البث.

## الأمان والخصوصية

- تُحفظ مفاتيح Gemini API ومفتاح Tavily محلياً داخل `SharedPreferences` بوضع `MODE_PRIVATE` فقط، ولا توجد أي مفاتيح مضمنة في الكود.
- تُعرض مفاتيح Gemini في الواجهة بصيغة `ينتهي بـ XXXX`، وتُنقّح تلقائياً من السجل التقني ورسائل الخطأ (`key=` و `access_token=` و `AIza...` في Lua، و `key=` و `AIza...` في JS).
- يرفض التطبيق شهادات SSL غير الموثوقة عبر `handler.cancel()`.
- تُرمّز النصوص عبر `org.json.JSONObject.quote()` قبل تمريرها من Lua إلى JavaScript لمنع حقن الكود.
- يتم تعطيل حفظ بيانات النماذج وكاش الـ WebView، وإيقاف الكاميرا والميكروفون وتدمير المحرك داخل `onDestroy()`.

---

## English Overview

**Gemini Live for Jieshuo (Commentary Screen Reader / CSR)** is an Android screen reader plugin for blind and visually impaired users. It provides real-time voice conversation and live camera vision powered by Google Gemini Live API, built with a compact layout to minimize swipe gestures.

### Features
- Real-time voice chat via microphone and live camera streaming (front/rear camera switching and Android flashlight toggle).
- Model switching in settings: `Gemini Live 1` (default), `Gemini 4 Live`, and experimental full-duplex `Gemini Live Duplex 1`.
- Local multi-key Gemini API management (`MODE_PRIVATE` `SharedPreferences`), 16 voice options (default: `Fola`), custom instructions, and optional Tavily web search.
- Screen-reader-first navigation: step-by-step swipeable help screen, deduplicated headings, and hidden technical logs by default.

### Quick Install
1. Download [Gemini.Live.xpk](https://github.com/ahanafy41/gemini-live-jieshuo/releases/download/v1.0.0/Gemini.Live.xpk) directly, or copy `main.lua` into your Jieshuo tools folder.
2. Open the `.xpk` file with Jieshuo to install automatically, then grant microphone and camera permissions on first launch.
3. Open **Settings → Manage API Keys**, save your Gemini API key, and start streaming.
