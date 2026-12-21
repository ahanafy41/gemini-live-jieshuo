# Architecture Overview

تضم الإضافة ملفاً واحداً للتوزيع (`main.lua`) مقسماً إلى وحدات منطقية متسلسلة:

1. **Imports & Constants**: استيراد فئات Android/AndroLua وتعريف الثوابت والألوان وقوائم النماذج والأصوات.
2. **Security & Utility Helpers**:
   - `redactSecrets(text)`: تنقيح `key=...` و `access_token=...` و `AIza...` من السجلات.
   - `jsQuote(value)`: ترميز النصوص (`escaping`) قبل تمريرها من Lua إلى JavaScript عبر `org.json.JSONObject.quote()`.
   - `maskKeyForSpeech(keyStr)`: إخفاء المفتاح للعرض والنطق بصيغة `ينتهي بـ XXXX`.
   - `speakText` و `getModelLabel` و `ensureValidModel`.
3. **Multi-API Key Storage**:
   - تخزين قائمة المفاتيح كـ JSON Array في `SharedPreferences` (`MODE_PRIVATE`) عبر `org.json.JSONArray` و `org.json.JSONObject`.
   - ترحيل تلقائي للمفتاح القديم `geminiApiKey` عند خلو القائمة باسم `المفتاح الافتراضي` وحذف القيمة القديمة بعد الحفظ.
   - التبديل يدوي من شاشة `إدارة مفاتيح API`؛ مع الرجوع إلى أول مفتاح (`list[1]`) إذا غاب `activeGeminiKeyId` أو عند حذف المفتاح النشط.
4. **UI Style Helpers**: دوال تنسيق الأزرار والحقول والتباعد (`styleButton`, `styleEditText`, `createSpacerLp`).
5. **Permissions & Torch**:
   - فحص وطلب صلاحيتَي `CAMERA` و `RECORD_AUDIO` مع معالجة الرفض في `onRequestPermissionsResult`.
   - `findBackFlashCameraId` و `toggleSystemTorch` لتشغيل الفلاش عبر Android `CameraManager` مع الرجوع إلى JS عند فشل `CameraManager` (والتراجع في JS إلى `SYSTEM_TORCH_TOGGLE`).
6. **WebView Live Engine**:
   - الخادم الأساسي: `wss://generativelanguage.googleapis.com`
   - `Gemini Live 1` و `Gemini 4 Live`: المسار `/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent` مع دعم أداة `tavily_search` (`https://api.tavily.com/search`).
   - `Gemini Live Duplex 1 (تجريبي)`: المسار `/v1beta/interactions/live` باستخدام `event_type` (`interaction.create`, `input.audio.append`, `input.video.append`).
   - تحميل الصفحة عبر `loadDataWithBaseURL("https://localhost", ...)` وجسر `onJsPrompt` / `handleJsPrompt`.
   - رفض شهادات SSL غير الموثوقة عبر `handler.cancel()`، وتعطيل `setSaveFormData(false)` و `setCacheMode(WebSettings.LOAD_NO_CACHE)`، وحماية `onPermissionRequest` و `onConsoleMessage` بـ `pcall`.
7. **Accessible Screens**:
   - `showDashboard`: 4 أزرار رئيسية + سطر الحقوق فقط لتقليل السحبات.
   - `showSettingsWindow`: عناصر مدمجة الوصف الصوتي بدون عناوين مكررة.
   - `showKeysManagerWindow`: إضافة، اختيار يدوي (`RadioButton`)، وحذف بتأكيد.
   - `showHelpWindow`: شرح سطراً بسطر داخل `LinearLayout` (`TextView` مستقل لكل خطوة).
   - `showGeminiLiveWindow`: حالة البث، معاينة الكاميرا، سجل تقني مخفي افتراضياً، وأزرار التحكم المتكيفة مع الحالة.
8. **Lifecycle**:
   - `onKeyDown` للتنقل بين الشاشات و `onDestroy` لتنظيف الموارد وإغلاق `WebView`.

## Production Code Discipline Constraints

- **CODE-1 (Size Limits)**: حد أقصى **150 سطر** لكل ملف، وحد أقصى **30 سطر** لكل دالة. *(استثناء موثق بطلب المستخدم: ملف التوزيع `main.lua` يبقى ملفاً واحداً لتوافق التوزيع في Jieshuo على أندرويد. بعض دوال بناء الواجهة ودالة `startCall` في JS تتجاوز 30 سطراً حالياً، وتُعد ديناً تقنياً مؤجلاً لأي إعادة هيكلة قادمة).*
- **CODE-3 (Nesting)**: عمق تداخل **≤ 3** باستخدام Early Return. *(حالتان حاليتان لتبسيط مستقبلي: `findBackFlashCameraId` و `flashBtn.setOnClickListener`).*
- **PLAN-2 (Feature Isolation)**: عزل كل ميزة في ملفات أو أقسام منطقية مستقلة.
- **DEP-1 (Dependencies)**: منع تثبيت أي حزمة خارجية بدون موافقة؛ الاعتماد الكلي على APIs المدمجة في AndroLua و Android SDK.
- **SEC-1 (Secrets)**: منع كتابة أي أسرار أو مفاتيح API داخل الكود المصدري.
- **TEST-1 & TEST-5 (Verification Gate)**: اختبارات وحدة + بوابة `/root/.gemini/config/skills/production-code-discipline/scripts/check_rules.py` قبل إعلان اكتمال التعديلات البرمجية.
