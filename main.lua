require "import"

-- 1. Imports
import "android.app.*"
import "android.os.*"
import "android.widget.*"
import "android.view.*"
import "android.text.InputType"
import "android.content.Context"
import "android.content.DialogInterface"
import "android.content.pm.PackageManager"
import "android.graphics.drawable.GradientDrawable"
import "android.graphics.Typeface"
import "java.util.ArrayList"
import "android.webkit.WebView"
import "android.webkit.WebSettings"
import "android.webkit.WebChromeClient"
import "android.webkit.WebViewClient"
import "android.webkit.PermissionRequest"
import "android.hardware.camera2.CameraManager"
import "android.hardware.camera2.CameraCharacteristics"
import "android.hardware.camera2.CameraMetadata"
import "java.text.SimpleDateFormat"
import "java.util.Date"
import "java.util.Locale"
import "org.json.JSONArray"
import "org.json.JSONObject"

-- 2. Constants & State
local PREFS_NAME = "gemini_live_standalone_prefs"
local KEY_LEGACY_API = "geminiApiKey"
local KEY_API_LIST = "geminiApiKeys"
local KEY_ACTIVE_ID = "activeGeminiKeyId"
local KEY_TAVILY = "tavilyApiKey"
local KEY_SYSTEM_INST = "geminiLiveSystemInstruction"
local KEY_VOICE = "geminiLiveVoiceName"
local KEY_MODEL = "geminiLiveModel"
local DEFAULT_MODEL = "models/gemini-live-1"
local DEFAULT_VOICE = "Fola"
local DEFAULT_INSTRUCTION = "أنت مساعد صوتي ذكي. رد بإيجاز وبصوتك فقط."
local PERM_REQUEST_CODE = 1001
local BACK_KEY_CODE = 4

local COLORS = {
    bg = 0xFF0A0A0A,
    card = 0xFF141414,
    input = 0xFF1E1E1E,
    border = 0xFF3A3A3A,
    text = 0xFFFFFFFF,
    muted = 0xFFB0B0B0,
    accent = 0xFF00BFA5,
    accentText = 0xFF000000,
    primary = 0xFF1976D2,
    danger = 0xFFD32F2F,
    secondary = 0xFF2C2C2C,
    secondaryText = 0xFF64B5F6,
    status = 0xFF00FFCC
}

local GEMINI_MODELS = {
    { id = "models/gemini-live-1", name = "Gemini Live 1" },
    { id = "models/gemini-4-live", name = "Gemini 4 Live" },
    { id = "models/gemini-live-duplex-1", name = "Gemini Live Duplex 1 (تجريبي)" }
}

local GEMINI_VOICES = {
    { id = "Fola", name = "Fola (افتراضي)" },
    { id = "Zephyr", name = "Zephyr (مشرق)" },
    { id = "Puck", name = "Puck (مبتهج)" },
    { id = "Charon", name = "Charon (معلوماتي)" },
    { id = "Kore", name = "Kore (حازم)" },
    { id = "Fenrir", name = "Fenrir (متحمس)" },
    { id = "Leda", name = "Leda (شاب)" },
    { id = "Orus", name = "Orus (حازم)" },
    { id = "Aoede", name = "Aoede (منعش)" },
    { id = "Callirrhoe", name = "Callirrhoe (هادئ)" },
    { id = "Autonoe", name = "Autonoe (مشرق)" },
    { id = "Enceladus", name = "Enceladus (هادئ النفس)" },
    { id = "Iapetus", name = "Iapetus (واضح)" },
    { id = "Umbriel", name = "Umbriel (هادئ)" },
    { id = "Algieba", name = "Algieba (سلس)" },
    { id = "Despina", name = "Despina (سلس)" }
}

local ctx = activity or service
local mainHandler = Handler(Looper.getMainLooper())
local prefs = ctx.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

local currentScreen = "dashboard"
local liveEngineView = nil
local engineStatusCallback = nil
local engineLogCallback = nil
local engineStateCallback = nil
local isNativeTorchActive = false

local tavilyApiKey = prefs.getString(KEY_TAVILY, "")
local geminiLiveSystemInstruction = prefs.getString(KEY_SYSTEM_INST, DEFAULT_INSTRUCTION)
local geminiLiveVoiceName = prefs.getString(KEY_VOICE, DEFAULT_VOICE)
local geminiLiveModel = prefs.getString(KEY_MODEL, DEFAULT_MODEL)

-- 3. Security & Utility Helpers
local function speakText(msg)
    if service and service.asyncSpeak then
        service.asyncSpeak(msg)
        return
    end
    if activity then
        Toast.makeText(activity, msg, Toast.LENGTH_SHORT).show()
    end
end

local function redactSecrets(text)
    if not text then return "" end
    local s = tostring(text)
    s = s:gsub("key=[^&%s\"']+", "key=[REDACTED]")
    s = s:gsub("access_token=[^&%s\"']+", "access_token=[REDACTED]")
    s = s:gsub("AIza[%w%-_]+", "[REDACTED_KEY]")
    return s
end

local function jsQuote(value)
    if value == nil then return '""' end
    return JSONObject.quote(tostring(value))
end

local function maskKeyForSpeech(keyStr)
    if not keyStr or #keyStr == 0 then return "فارغ" end
    if #keyStr <= 4 then return "ينتهي بـ " .. keyStr end
    return "ينتهي بـ " .. keyStr:sub(-4)
end

local function getModelLabel(modelId)
    for _, m in ipairs(GEMINI_MODELS) do
        if m.id == modelId then return m.name end
    end
    return GEMINI_MODELS[1].name
end

local function ensureValidModel(modelId)
    for _, m in ipairs(GEMINI_MODELS) do
        if m.id == modelId then return modelId end
    end
    return DEFAULT_MODEL
end

geminiLiveModel = ensureValidModel(geminiLiveModel)

-- 4. Multi-API Key Storage & Legacy Migration
local function loadApiKeys()
    local list = {}
    local raw = prefs.getString(KEY_API_LIST, "")
    if not raw or raw == "" then return list end
    local ok, arr = pcall(function() return JSONArray(raw) end)
    if not ok or not arr then return list end
    for i = 0, arr.length() - 1 do
        local obj = arr.optJSONObject(i)
        if obj then
            table.insert(list, {
                id = obj.optString("id", ""),
                label = obj.optString("label", "مفتاح"),
                key = obj.optString("key", "")
            })
        end
    end
    return list
end

local function saveApiKeys(list, activeId)
    local arr = JSONArray()
    for _, item in ipairs(list) do
        local obj = JSONObject()
        obj.put("id", item.id)
        obj.put("label", item.label)
        obj.put("key", item.key)
        arr.put(obj)
    end
    local editor = prefs.edit()
    editor.putString(KEY_API_LIST, arr.toString())
    editor.putString(KEY_ACTIVE_ID, activeId or "")
    return editor.commit()
end

local function migrateLegacyKeyIfNeeded()
    local list = loadApiKeys()
    if #list > 0 then return end
    local legacy = prefs.getString(KEY_LEGACY_API, "")
    if not legacy or legacy == "" then return end
    local migrated = {
        { id = "legacy_1", label = "المفتاح الافتراضي", key = legacy }
    }
    local saved = saveApiKeys(migrated, "legacy_1")
    if saved then
        local editor = prefs.edit()
        editor.remove(KEY_LEGACY_API)
        editor.apply()
    end
end

migrateLegacyKeyIfNeeded()

local function getActiveKeyEntry()
    local list = loadApiKeys()
    if #list == 0 then return nil end
    local activeId = prefs.getString(KEY_ACTIVE_ID, "")
    for _, item in ipairs(list) do
        if item.id == activeId and item.key ~= "" then
            return item
        end
    end
    return list[1]
end

local function getActiveKeySummary()
    local entry = getActiveKeyEntry()
    if not entry then return "لا يوجد مفتاح مضاف" end
    return entry.label .. "، " .. maskKeyForSpeech(entry.key)
end

-- 5. UI Style Helpers
local function styleButton(btn, colorType)
    local bg = GradientDrawable()
    bg.setCornerRadius(18)
    btn.setPadding(24, 24, 24, 24)
    btn.setTextSize(16)
    btn.setTypeface(nil, Typeface.BOLD)
    if colorType == "primary" then
        bg.setColor(COLORS.primary)
        btn.setTextColor(COLORS.text)
    elseif colorType == "danger" then
        bg.setColor(COLORS.danger)
        btn.setTextColor(COLORS.text)
    elseif colorType == "accent" then
        bg.setColor(COLORS.accent)
        btn.setTextColor(COLORS.accentText)
    else
        bg.setColor(COLORS.secondary)
        bg.setStroke(2, COLORS.border)
        btn.setTextColor(COLORS.secondaryText)
    end
    btn.setBackgroundDrawable(bg)
end

local function styleEditText(et)
    local bg = GradientDrawable()
    bg.setColor(COLORS.input)
    bg.setCornerRadius(14)
    bg.setStroke(2, COLORS.border)
    et.setBackgroundDrawable(bg)
    et.setTextColor(COLORS.text)
    et.setHintTextColor(0xFF888888)
    et.setPadding(22, 22, 22, 22)
end

local function createLabel(text)
    local lbl = TextView(ctx)
    lbl.setText(text)
    lbl.setTextSize(15)
    lbl.setTextColor(COLORS.muted)
    lbl.setPadding(0, 18, 0, 8)
    return lbl
end

local function createSpacerLp(topMargin, bottomMargin)
    local lp = LinearLayout.LayoutParams(-1, -2)
    lp.topMargin = topMargin or 0
    lp.bottomMargin = bottomMargin or 0
    return lp
end

-- 6. Permissions & Torch
local function checkAppPermissions()
    if not activity or not activity.checkSelfPermission then return end
    local need = {}
    if activity.checkSelfPermission("android.permission.CAMERA") ~= PackageManager.PERMISSION_GRANTED then
        table.insert(need, "android.permission.CAMERA")
    end
    if activity.checkSelfPermission("android.permission.RECORD_AUDIO") ~= PackageManager.PERMISSION_GRANTED then
        table.insert(need, "android.permission.RECORD_AUDIO")
    end
    if #need > 0 then
        activity.requestPermissions(need, PERM_REQUEST_CODE)
    end
end

function onRequestPermissionsResult(requestCode, permissions, grantResults)
    if requestCode ~= PERM_REQUEST_CODE or not permissions or not grantResults then return end
    local denied = {}
    for i = 0, #permissions - 1 do
        if grantResults[i] ~= PackageManager.PERMISSION_GRANTED then
            local p = tostring(permissions[i])
            if p:find("CAMERA") then table.insert(denied, "الكاميرا") end
            if p:find("RECORD_AUDIO") then table.insert(denied, "الميكروفون") end
        end
    end
    if #denied > 0 then
        speakText("تم رفض صلاحية " .. table.concat(denied, " و "))
    end
end

local function findBackFlashCameraId(camManager)
    local camList = camManager.getCameraIdList()
    local fallbackId = nil
    for i = 0, #camList - 1 do
        local id = camList[i]
        local chars = camManager.getCameraCharacteristics(id)
        local facing = chars.get(CameraCharacteristics.LENS_FACING)
        local hasFlashObj = chars.get(CameraCharacteristics.FLASH_INFO_AVAILABLE)
        local hasFlash = false
        if hasFlashObj ~= nil then
            local ok, val = pcall(function() return hasFlashObj == true or hasFlashObj:booleanValue() end)
            hasFlash = ok and val
        end
        if hasFlash then
            if not fallbackId then fallbackId = id end
            local isBack = (facing == CameraMetadata.LENS_FACING_BACK) or (tonumber(tostring(facing)) == 1)
            if isBack then return id end
        end
    end
    return fallbackId
end

local function toggleSystemTorch(enable, callback)
    Thread(Runnable{
        run = function()
            local ok, err = pcall(function()
                local camManager = ctx.getSystemService(Context.CAMERA_SERVICE)
                local targetId = findBackFlashCameraId(camManager)
                if not targetId then
                    mainHandler.post(Runnable{ run = function() if callback then callback(false) end end })
                    return
                end
                camManager.setTorchMode(targetId, enable)
                isNativeTorchActive = enable
                mainHandler.post(Runnable{ run = function() if callback then callback(true) end end })
            end)
            if not ok and callback then
                mainHandler.post(Runnable{ run = function() callback(false, redactSecrets(err)) end })
            end
        end
    }).start()
end

-- 7. Embedded WebView Media Engine
local ENGINE_HTML = [==[
<!DOCTYPE html>
<html lang="ar" dir="rtl">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<style>
    * { box-sizing: border-box; }
    body, html {
        margin: 0; padding: 0; width: 100%; height: 100%;
        background: #000; overflow: hidden; display: flex;
        justify-content: center; align-items: center; font-family: sans-serif;
    }
    #previewBox {
        position: relative; width: 100%; height: 100%;
        display: flex; justify-content: center; align-items: center; background: #0c0c0c;
    }
    #video { width: 100%; height: 100%; object-fit: cover; display: none; }
    #video.front { transform: scaleX(-1); }
    #placeholder { color: #00ffcc; font-size: 14px; text-align: center; padding: 10px; font-weight: bold; }
    #canvas { display: none; }
</style>
</head>
<body>
    <div id="previewBox">
        <div id="placeholder">الكاميرا مغلقة</div>
        <video id="video" autoplay playsinline muted></video>
        <canvas id="canvas"></canvas>
    </div>
<script>
    let ws = null, micStream = null, camStream = null, videoInterval = null;
    let audioCtx = null, nextStart = 0, activeSources = [];
    let isCamActive = false, currentFacing = 'environment', isTorchActive = false;
    let isDuplexMode = false, micStarted = false, audioChunkLogged = false, micReadyTimer = null;

    const video = document.getElementById('video');
    const canvas = document.getElementById('canvas');
    const placeholder = document.getElementById('placeholder');

    function scrub(m) {
        return String(m || '').replace(/key=[^&\s"']+/g, 'key=[REDACTED]').replace(/AIza[\w\-_]+/g, '[REDACTED_KEY]');
    }
    function notifyStatus(s) { prompt("STATUS_UPDATE", s); }
    function notifyState(k, v) { prompt("STATE_UPDATE", k + ":" + v); }
    function log(m) { prompt("LOG_UPDATE", scrub(m)); }
    function speak(m) { prompt("SPEAK", m); }

    function stopAllAudio() {
        activeSources.forEach(s => { try { s.stop(); } catch(e){} });
        activeSources = [];
        if (audioCtx) nextStart = audioCtx.currentTime;
    }

    function playAudio(base64) {
        if (!audioCtx) audioCtx = new (window.AudioContext || window.webkitAudioContext)({ sampleRate: 24000 });
        if (audioCtx.state === 'suspended') audioCtx.resume().catch(() => {});
        if (!audioChunkLogged) { audioChunkLogged = true; log("وصل أول صوت من السيرفر"); }
        try {
            const bin = atob(base64);
            const bytes = new Uint8Array(bin.length);
            for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
            const pcm16 = new Int16Array(bytes.buffer);
            const f32 = new Float32Array(pcm16.length);
            for (let i = 0; i < pcm16.length; i++) f32[i] = pcm16[i] / 32768;
            const buffer = audioCtx.createBuffer(1, f32.length, 24000);
            buffer.getChannelData(0).set(f32);
            const source = audioCtx.createBufferSource();
            source.buffer = buffer;
            source.connect(audioCtx.destination);
            const now = audioCtx.currentTime;
            if (nextStart < now) nextStart = now;
            source.start(nextStart);
            nextStart += buffer.duration;
            activeSources.push(source);
            source.onended = () => {
                const idx = activeSources.indexOf(source);
                if (idx > -1) activeSources.splice(idx, 1);
            };
        } catch(e) { log("خطأ صوت: " + e.message); }
    }

    async function startMic() {
        try {
            micStream = await navigator.mediaDevices.getUserMedia({ audio: true });
            const micCtx = new (window.AudioContext || window.webkitAudioContext)({ sampleRate: 16000 });
            const source = micCtx.createMediaStreamSource(micStream);
            const processor = micCtx.createScriptProcessor(2048, 1, 1);
            source.connect(processor);
            processor.connect(micCtx.destination);
            processor.onaudioprocess = (e) => {
                if (!ws || ws.readyState !== WebSocket.OPEN) return;
                const input = e.inputBuffer.getChannelData(0);
                const pcm = new Int16Array(input.length);
                for (let i = 0; i < input.length; i++) pcm[i] = input[i] * 0x7FFF;
                const b64 = btoa(String.fromCharCode(...new Uint8Array(pcm.buffer)));
                if (isDuplexMode) {
                    ws.send(JSON.stringify({ event_type: "input.audio.append", data: b64 }));
                } else {
                    ws.send(JSON.stringify({ realtimeInput: { audio: { data: b64, mimeType: "audio/pcm;rate=16000" } } }));
                }
            };
            log("تم تشغيل الميكروفون");
        } catch(e) { log("تعذر تشغيل الميكروفون: " + e.message); speak("تعذر تشغيل الميكروفون"); }
    }

    function sendCameraFrame() {
        if (!ws || ws.readyState !== WebSocket.OPEN || !camStream || !isCamActive) return;
        if (video.videoWidth === 0 || video.videoHeight === 0) return;
        let w = video.videoWidth, h = video.videoHeight;
        if (w > 640) { h = Math.round(h * (640 / w)); w = 640; }
        canvas.width = w; canvas.height = h;
        canvas.getContext('2d').drawImage(video, 0, 0, w, h);
        const b64 = canvas.toDataURL('image/jpeg', 0.55).split(',')[1];
        if (!b64 || b64.length < 50) return;
        if (isDuplexMode) {
            ws.send(JSON.stringify({ event_type: "input.video.append", data: b64 }));
        } else {
            ws.send(JSON.stringify({ realtimeInput: { video: { data: b64, mimeType: 'image/jpeg' } } }));
        }
    }

    window.startCameraStream = async function() {
        try {
            camStream = await navigator.mediaDevices.getUserMedia({
                video: { facingMode: currentFacing, width: { ideal: 640 }, height: { ideal: 480 } }
            });
            video.srcObject = camStream;
            video.className = (currentFacing === 'user') ? 'front' : '';
            await video.play();
            video.style.display = 'block';
            placeholder.style.display = 'none';
            isCamActive = true;
            notifyState("CAM", "true");
            speak("الكاميرا تعمل");
            if (videoInterval) clearInterval(videoInterval);
            videoInterval = setInterval(sendCameraFrame, 1500);
            return true;
        } catch(err) {
            log("خطأ كاميرا: " + err.message);
            speak("تعذر فتح الكاميرا");
            return false;
        }
    };

    window.stopCameraStream = function() {
        isCamActive = false;
        if (camStream) { camStream.getTracks().forEach(t => t.stop()); camStream = null; }
        if (videoInterval) { clearInterval(videoInterval); videoInterval = null; }
        video.style.display = 'none';
        placeholder.style.display = 'block';
        placeholder.innerText = "الكاميرا مغلقة";
        notifyState("CAM", "false");
    };

    window.toggleCamera = async function() {
        if (isCamActive) { window.stopCameraStream(); speak("تم إيقاف الكاميرا"); return false; }
        return await window.startCameraStream();
    };

    window.switchCameraFacing = async function() {
        currentFacing = (currentFacing === 'environment') ? 'user' : 'environment';
        if (isCamActive) {
            if (camStream) { camStream.getTracks().forEach(t => t.stop()); camStream = null; }
            await window.startCameraStream();
        }
        speak(currentFacing === 'environment' ? "الكاميرا الخلفية" : "الكاميرا الأمامية");
    };

    window.toggleTorch = async function() {
        const nextState = !isTorchActive;
        if (camStream && currentFacing === 'environment') {
            const track = camStream.getVideoTracks()[0];
            if (track) {
                try {
                    await track.applyConstraints({ advanced: [{ torch: nextState }] });
                    isTorchActive = nextState;
                    notifyState("TORCH", nextState ? "true" : "false");
                    speak(nextState ? "الفلاش يعمل" : "تم إطفاء الفلاش");
                    return;
                } catch(e) {}
            }
        }
        prompt("SYSTEM_TORCH_TOGGLE", nextState.toString());
    };

    window.onSystemTorchToggled = function(state) {
        if (state !== null) { isTorchActive = state; notifyState("TORCH", state ? "true" : "false"); }
    };

    async function executeTavily(fName, callId, query, tavilyKey) {
        if (!tavilyKey) { sendToolResponse(fName, callId, { error: "Tavily key missing" }); return; }
        try {
            const resp = await fetch("https://api.tavily.com/search", {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                body: JSON.stringify({ api_key: tavilyKey, query: query, include_answer: true, max_results: 3 })
            });
            const data = await resp.json();
            let res = data.answer || "";
            if (data.results && data.results.length > 0) {
                res += "\n\n" + data.results.map(r => r.content).join("\n");
            }
            sendToolResponse(fName, callId, { result: res });
        } catch(err) { sendToolResponse(fName, callId, { error: "Search failed" }); }
    }

    function sendToolResponse(name, id, responseObj) {
        if (ws && ws.readyState === WebSocket.OPEN) {
            ws.send(JSON.stringify({ toolResponse: { functionResponses: [{ name: name, id: id, response: responseObj }] } }));
            log("تم إرسال نتيجة البحث");
        }
    }

    function buildSetupPayload(modelId, voice, fullSys, tavilyKey) {
        const setup = {
            model: modelId,
            systemInstruction: { parts: [{ text: fullSys }] },
            generationConfig: {
                responseModalities: ["AUDIO"],
                speechConfig: { voiceConfig: { prebuiltVoiceConfig: { voiceName: voice } } }
            }
        };
        if (tavilyKey) {
            setup.tools = [{
                functionDeclarations: [{
                    name: "tavily_search",
                    description: "ابحث في الإنترنت عن أحدث المعلومات أو الإجابة على أسئلة المستخدم.",
                    parameters: {
                        type: "OBJECT",
                        properties: { query: { type: "STRING", description: "نص البحث" } },
                        required: ["query"]
                    }
                }]
            }];
        }
        return { setup: setup };
    }

    function beginLiveSession(label) {
        if (micStarted) return;
        micStarted = true;
        if (micReadyTimer) { clearTimeout(micReadyTimer); micReadyTimer = null; }
        notifyStatus("البث مباشر الآن");
        speak("تم بدء البث. يمكنك التحدث الآن.");
        startMic();
        if (label) log("بدأ البث: " + label);
    }

    function handleDuplexEvent(msg) {
        const et = msg.event_type;
        const audioB64 = (et.includes("audio") && (msg.data || msg.audio || (msg.delta && (msg.delta.data || msg.delta.audio || (typeof msg.delta === "string" ? msg.delta : null))))) ||
            (msg.delta && (msg.delta.audio || (msg.delta.type === "audio" && msg.delta.data)));
        if (audioB64) { playAudio(audioB64); return; }
        if (et.includes("error")) { log("خطأ سيرفر: " + JSON.stringify(msg).slice(0, 200)); return; }
        if (et.startsWith("interaction.") && !et.includes("closed")) { beginLiveSession(et); return; }
        if (et === "output.audio.interrupted" || et === "output.interrupted" || et === "interrupted") { stopAllAudio(); return; }
        if (et !== "output.transcript.delta" && et !== "step.delta") {
            log("حدث: " + et + " " + JSON.stringify(msg).slice(0, 120));
        }
    }

    window.startCall = function(apiKey, model, voice, sysInstr, dateStr, tavilyKey) {
        notifyStatus("جاري الاتصال...");
        micStarted = false; audioChunkLogged = false;
        if (micReadyTimer) { clearTimeout(micReadyTimer); micReadyTimer = null; }
        const selectedModel = model || "models/gemini-live-1";
        isDuplexMode = selectedModel.includes("gemini-live-duplex-1");
        const cleanModelId = selectedModel.replace(/^models\//, "");
        const url = isDuplexMode
            ? "wss://generativelanguage.googleapis.com/v1beta/interactions/live?key=" + encodeURIComponent(apiKey)
            : "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key=" + encodeURIComponent(apiKey);
        log("النموذج: " + cleanModelId);
        ws = new WebSocket(url);

        ws.onopen = () => {
            log("تم الاتصال بالخادم");
            const fullSys = sysInstr + " (لديك رؤية مباشرة عبر الكاميرا. ساعد المستخدم الكفيف بوصف موجز ودقيق. لو الصور سوداء أو مغلقة، قل بوضوح إن الكاميرا مغلقة ولا تخترع تفاصيل.) [التاريخ والوقت: " + dateStr + "]";
            if (isDuplexMode) {
                ws.send(JSON.stringify({
                    event_type: "interaction.create",
                    model: cleanModelId,
                    store: false,
                    system_instruction: fullSys,
                    generation_config: { thinking_level: "medium", speech_config: [{ voice: voice || "Fola" }] }
                }));
                log("تم إرسال إعدادات Duplex");
                micReadyTimer = setTimeout(() => { if (ws && ws.readyState === WebSocket.OPEN) beginLiveSession("auto"); }, 1200);
            } else {
                ws.send(JSON.stringify(buildSetupPayload(selectedModel, voice || "Fola", fullSys, tavilyKey)));
                log("تم إرسال الإعدادات");
            }
        };

        ws.onmessage = async (e) => {
            try {
                const txt = (e.data instanceof Blob) ? await e.data.text() : e.data;
                const msg = JSON.parse(txt);
                if (msg.event_type) { handleDuplexEvent(msg); return; }
                if (msg.setupComplete || msg.setup_complete) { beginLiveSession("ready"); return; }
                if (msg.serverContent && msg.serverContent.interrupted) { stopAllAudio(); }
                if (msg.serverContent && msg.serverContent.modelTurn) {
                    (msg.serverContent.modelTurn.parts || []).forEach(p => { if (p.inlineData && p.inlineData.data) playAudio(p.inlineData.data); });
                }
                if (msg.toolCall && msg.toolCall.functionCalls) {
                    msg.toolCall.functionCalls.forEach(fc => {
                        if (fc.name === "tavily_search") executeTavily(fc.name, fc.id || "", fc.args.query, tavilyKey);
                    });
                }
            } catch(err) { log("خطأ قراءة: " + err.message); }
        };

        ws.onclose = (e) => {
            const reason = (e && (e.reason || e.code)) ? " (كود " + e.code + " " + (e.reason || "") + ")" : "";
            log("انغلق الاتصال" + reason);
            notifyStatus("انتهت الجلسة");
            speak("انتهت الجلسة");
            if (micStream) { micStream.getTracks().forEach(t => t.stop()); micStream = null; }
            stopAllAudio();
        };

        ws.onerror = () => {
            notifyStatus("انقطع الاتصال");
            speak("حدث خطأ في الاتصال");
            if (micStream) { micStream.getTracks().forEach(t => t.stop()); micStream = null; }
            stopAllAudio();
        };
    };

    window.stopCall = function() {
        if (micReadyTimer) { clearTimeout(micReadyTimer); micReadyTimer = null; }
        window.stopCameraStream();
        if (ws) { try { ws.close(); } catch(e){} ws = null; }
        if (micStream) { micStream.getTracks().forEach(t => t.stop()); micStream = null; }
        stopAllAudio();
        notifyStatus("انتهت الجلسة");
    };
</script>
</body>
</html>
]==]

local function handleJsPrompt(view, message, defaultValue, result)
    if message == "STATUS_UPDATE" then
        if engineStatusCallback then engineStatusCallback(defaultValue) end
    elseif message == "STATE_UPDATE" then
        if engineStateCallback then engineStateCallback(defaultValue) end
    elseif message == "LOG_UPDATE" then
        if engineLogCallback then engineLogCallback(redactSecrets(defaultValue)) end
    elseif message == "SPEAK" then
        speakText(defaultValue)
    elseif message == "SYSTEM_TORCH_TOGGLE" then
        local enable = (defaultValue == "true")
        toggleSystemTorch(enable, function(ok)
            speakText(ok and (enable and "الفلاش يعمل" or "تم إطفاء الفلاش") or "تعذر تشغيل الفلاش")
            view.evaluateJavascript(string.format("window.onSystemTorchToggled(%s);", ok and tostring(enable) or "null"), nil)
        end)
    else
        return false
    end
    result.confirm("OK")
    return true
end

local function initLiveEngineView()
    if liveEngineView then return end
    liveEngineView = WebView(ctx)
    local settings = liveEngineView.getSettings()
    settings.setJavaScriptEnabled(true)
    settings.setDomStorageEnabled(true)
    settings.setSaveFormData(false)
    settings.setCacheMode(WebSettings.LOAD_NO_CACHE)
    settings.setMediaPlaybackRequiresUserGesture(false)

    liveEngineView.setWebChromeClient(luajava.override(WebChromeClient, {
        onPermissionRequest = function(super, request)
            pcall(function()
                request.grant(request.getResources())
            end)
        end,
        onConsoleMessage = function(super, msg)
            pcall(function()
                if engineLogCallback and msg and msg.message then
                    engineLogCallback(redactSecrets(msg.message()))
                end
            end)
            return true
        end,
        onJsPrompt = function(super, view, url, message, defaultValue, result)
            if handleJsPrompt(view, message, defaultValue, result) then return true end
            return super.onJsPrompt(view, url, message, defaultValue, result)
        end
    }))

    liveEngineView.setWebViewClient(luajava.override(WebViewClient, {
        onReceivedSslError = function(super, view, handler, error)
            handler.cancel()
            speakText("تم إيقاف الاتصال بسبب شهادة أمان غير موثوقة")
            if engineStatusCallback then engineStatusCallback("خطأ في شهادة الأمان") end
        end
    }))

    liveEngineView.loadDataWithBaseURL("https://localhost", ENGINE_HTML, "text/html", "UTF-8", nil)
end

local function destroyEngineView()
    if not liveEngineView then return end
    pcall(function()
        liveEngineView.evaluateJavascript("if(window.stopCall){window.stopCall();}", nil)
        liveEngineView.stopLoading()
        liveEngineView.loadUrl("about:blank")
        liveEngineView.clearCache(true)
        liveEngineView.destroy()
    end)
    liveEngineView = nil
end

-- 8. Screens: Key Management Sub-Screen
local showSettingsWindow, showDashboard, showGeminiLiveWindow, showKeysManagerWindow, showHelpWindow

local function openAddKeyDialog(onSaved)
    local box = LinearLayout(ctx)
    box.setOrientation(LinearLayout.VERTICAL)
    box.setPadding(35, 25, 35, 10)

    local nameInput = EditText(ctx)
    nameInput.setHint("اسم المفتاح (مثال: مفتاحي الأساسي)")
    styleEditText(nameInput)
    box.addView(nameInput, createSpacerLp(0, 18))

    local keyInput = EditText(ctx)
    keyInput.setHint("ألصق مفتاح Gemini API")
    keyInput.setInputType(InputType.TYPE_CLASS_TEXT + InputType.TYPE_TEXT_VARIATION_PASSWORD)
    styleEditText(keyInput)
    box.addView(keyInput, createSpacerLp(0, 10))

    local builder = AlertDialog.Builder(ctx)
    builder.setTitle("إضافة مفتاح جديد")
    builder.setView(box)
    builder.setPositiveButton("حفظ", DialogInterface.OnClickListener{
        onClick = function()
            local label = nameInput.getText().toString():match("^%s*(.-)%s*$")
            local keyVal = keyInput.getText().toString():match("^%s*(.-)%s*$")
            if not keyVal or keyVal == "" then
                speakText("المفتاح لا يمكن أن يكون فارغاً")
                return
            end
            local list = loadApiKeys()
            if not label or label == "" then label = "مفتاح " .. (#list + 1) end
            local newId = "key_" .. tostring(os.time()) .. "_" .. tostring(#list + 1)
            table.insert(list, { id = newId, label = label, key = keyVal })
            local activeId = prefs.getString(KEY_ACTIVE_ID, "")
            if activeId == "" then activeId = newId end
            saveApiKeys(list, activeId)
            speakText("تم حفظ " .. label)
            if onSaved then onSaved() end
        end
    })
    builder.setNegativeButton("إلغاء", nil)
    builder.show()
end

local function confirmDeleteKey(item, onDeleted)
    local builder = AlertDialog.Builder(ctx)
    builder.setTitle("حذف المفتاح")
    builder.setMessage("هل تريد حذف " .. item.label .. "؟")
    builder.setPositiveButton("حذف", DialogInterface.OnClickListener{
        onClick = function()
            local list = loadApiKeys()
            local updated = {}
            for _, entry in ipairs(list) do
                if entry.id ~= item.id then table.insert(updated, entry) end
            end
            local activeId = prefs.getString(KEY_ACTIVE_ID, "")
            if activeId == item.id then
                activeId = (#updated > 0) and updated[1].id or ""
            end
            saveApiKeys(updated, activeId)
            speakText("تم حذف " .. item.label)
            if onDeleted then onDeleted() end
        end
    })
    builder.setNegativeButton("إلغاء", nil)
    builder.show()
end

showKeysManagerWindow = function()
    currentScreen = "keys"
    local root = LinearLayout(ctx)
    root.setOrientation(LinearLayout.VERTICAL)
    root.setBackgroundColor(COLORS.bg)
    root.setPadding(30, 30, 30, 30)

    local addBtn = Button(ctx)
    addBtn.setText("إضافة مفتاح جديد")
    styleButton(addBtn, "accent")
    addBtn.setOnClickListener(function() openAddKeyDialog(showKeysManagerWindow) end)
    root.addView(addBtn, createSpacerLp(0, 20))

    local scroll = ScrollView(ctx)
    local listBox = LinearLayout(ctx)
    listBox.setOrientation(LinearLayout.VERTICAL)
    scroll.addView(listBox)
    root.addView(scroll, LinearLayout.LayoutParams(-1, 0, 1.0))

    local keys = loadApiKeys()
    local activeEntry = getActiveKeyEntry()
    local activeId = activeEntry and activeEntry.id or ""

    if #keys == 0 then
        local empty = TextView(ctx)
        empty.setText("لا توجد مفاتيح محفوظة بعد.")
        empty.setTextColor(COLORS.muted)
        empty.setTextSize(16)
        empty.setGravity(Gravity.CENTER)
        empty.setPadding(0, 40, 0, 40)
        listBox.addView(empty)
    else
        for _, item in ipairs(keys) do
            local row = LinearLayout(ctx)
            row.setOrientation(LinearLayout.HORIZONTAL)
            row.setGravity(Gravity.CENTER_VERTICAL)
            local rowBg = GradientDrawable()
            rowBg.setColor(COLORS.card)
            rowBg.setCornerRadius(14)
            rowBg.setStroke(2, (item.id == activeId) and COLORS.accent or COLORS.border)
            row.setBackgroundDrawable(rowBg)
            row.setPadding(18, 16, 18, 16)

            local radio = RadioButton(ctx)
            local summary = item.label .. "، " .. maskKeyForSpeech(item.key)
            radio.setText(summary)
            radio.setTextColor(COLORS.text)
            radio.setTextSize(15)
            radio.setChecked(item.id == activeId)
            radio.setContentDescription((item.id == activeId and "مفتاح نشط: " or "اختيار ") .. summary)
            radio.setOnClickListener(function()
                saveApiKeys(keys, item.id)
                speakText("تم اختيار " .. item.label)
                showKeysManagerWindow()
            end)
            row.addView(radio, LinearLayout.LayoutParams(0, -2, 1.0))

            local delBtn = Button(ctx)
            delBtn.setText("حذف")
            delBtn.setContentDescription("حذف " .. item.label)
            styleButton(delBtn, "danger")
            delBtn.setOnClickListener(function() confirmDeleteKey(item, showKeysManagerWindow) end)
            row.addView(delBtn)

            listBox.addView(row, createSpacerLp(0, 14))
        end
    end

    local backBtn = Button(ctx)
    backBtn.setText("رجوع")
    styleButton(backBtn, "secondary")
    backBtn.setOnClickListener(function() showSettingsWindow() end)
    root.addView(backBtn, createSpacerLp(16, 0))

    if activity then activity.setContentView(root) end
end

-- 9. Settings Screen
showSettingsWindow = function()
    currentScreen = "settings"
    local root = LinearLayout(ctx)
    root.setOrientation(LinearLayout.VERTICAL)
    root.setBackgroundColor(COLORS.bg)
    root.setPadding(30, 30, 30, 30)

    local scroll = ScrollView(ctx)
    local content = LinearLayout(ctx)
    content.setOrientation(LinearLayout.VERTICAL)
    scroll.addView(content)
    root.addView(scroll, LinearLayout.LayoutParams(-1, 0, 1.0))

    local manageKeysBtn = Button(ctx)
    manageKeysBtn.setText("إدارة المفاتيح (" .. getActiveKeySummary() .. ")")
    manageKeysBtn.setContentDescription("إدارة مفاتيح API، المفتاح النشط: " .. getActiveKeySummary())
    styleButton(manageKeysBtn, "secondary")
    manageKeysBtn.setOnClickListener(function() showKeysManagerWindow() end)
    content.addView(manageKeysBtn, createSpacerLp(0, 20))

    local tavilyInput = EditText(ctx)
    tavilyInput.setText(tavilyApiKey)
    tavilyInput.setHint("مفتاح Tavily (اختياري للبحث)")
    tavilyInput.setContentDescription("مفتاح Tavily اختياري للبحث في الإنترنت")
    tavilyInput.setInputType(InputType.TYPE_CLASS_TEXT + InputType.TYPE_TEXT_VARIATION_PASSWORD)
    styleEditText(tavilyInput)
    content.addView(tavilyInput, createSpacerLp(0, 18))

    local sysInput = EditText(ctx)
    sysInput.setText(geminiLiveSystemInstruction)
    sysInput.setHint("تعليمات المساعد")
    sysInput.setContentDescription("تعليمات المساعد")
    styleEditText(sysInput)
    content.addView(sysInput, createSpacerLp(0, 18))

    local mNames = ArrayList()
    local mIdx = 0
    for i, m in ipairs(GEMINI_MODELS) do
        mNames.add(m.name)
        if m.id == geminiLiveModel then mIdx = i - 1 end
    end
    local modelSpinner = Spinner(ctx)
    modelSpinner.setContentDescription("اختيار النموذج")
    modelSpinner.setAdapter(ArrayAdapter(ctx, android.R.layout.simple_spinner_item, mNames))
    modelSpinner.setSelection(mIdx)
    content.addView(modelSpinner, createSpacerLp(0, 18))

    local vNames = ArrayList()
    local vIdx = 0
    for i, v in ipairs(GEMINI_VOICES) do
        vNames.add(v.name)
        if v.id == geminiLiveVoiceName then vIdx = i - 1 end
    end
    local voiceSpinner = Spinner(ctx)
    voiceSpinner.setContentDescription("اختيار الصوت")
    voiceSpinner.setAdapter(ArrayAdapter(ctx, android.R.layout.simple_spinner_item, vNames))
    voiceSpinner.setSelection(vIdx)
    content.addView(voiceSpinner, createSpacerLp(0, 18))

    local saveBtn = Button(ctx)
    saveBtn.setText("حفظ")
    styleButton(saveBtn, "primary")
    content.addView(saveBtn, createSpacerLp(30, 0))

    local backBtn = Button(ctx)
    backBtn.setText("رجوع")
    styleButton(backBtn, "danger")
    content.addView(backBtn, createSpacerLp(16, 0))

    saveBtn.setOnClickListener(function()
        tavilyApiKey = tavilyInput.getText().toString():match("^%s*(.-)%s*$")
        geminiLiveSystemInstruction = sysInput.getText().toString()
        geminiLiveModel = GEMINI_MODELS[modelSpinner.getSelectedItemPosition() + 1].id
        geminiLiveVoiceName = GEMINI_VOICES[voiceSpinner.getSelectedItemPosition() + 1].id

        local editor = prefs.edit()
        editor.putString(KEY_TAVILY, tavilyApiKey)
        editor.putString(KEY_SYSTEM_INST, geminiLiveSystemInstruction)
        editor.putString(KEY_MODEL, geminiLiveModel)
        editor.putString(KEY_VOICE, geminiLiveVoiceName)
        editor.apply()
        speakText("تم حفظ الإعدادات")
        showDashboard()
    end)

    backBtn.setOnClickListener(function() showDashboard() end)
    if activity then activity.setContentView(root) end
end

-- 10. Live Broadcast Screen
showGeminiLiveWindow = function()
    currentScreen = "live"
    checkAppPermissions()
    initLiveEngineView()

    local root = LinearLayout(ctx)
    root.setOrientation(LinearLayout.VERTICAL)
    root.setBackgroundColor(COLORS.bg)
    root.setPadding(24, 24, 24, 24)

    local header = LinearLayout(ctx)
    header.setOrientation(LinearLayout.HORIZONTAL)
    header.setGravity(Gravity.CENTER_VERTICAL)

    local statusText = TextView(ctx)
    statusText.setText("جاهز - " .. getModelLabel(geminiLiveModel))
    statusText.setTextSize(17)
    statusText.setTextColor(COLORS.status)
    statusText.setTypeface(nil, Typeface.BOLD)
    header.addView(statusText, LinearLayout.LayoutParams(0, -2, 1.0))

    local exitBtn = Button(ctx)
    exitBtn.setText("رجوع")
    exitBtn.setContentDescription("إنهاء والعودة للرئيسية")
    styleButton(exitBtn, "danger")
    header.addView(exitBtn)
    root.addView(header)

    local dm = ctx.getResources().getDisplayMetrics()
    local previewCard = FrameLayout(ctx)
    local cardBg = GradientDrawable()
    cardBg.setColor(COLORS.card)
    cardBg.setCornerRadius(20)
    cardBg.setStroke(2, COLORS.border)
    previewCard.setBackgroundDrawable(cardBg)
    if liveEngineView.getParent() ~= nil then
        liveEngineView.getParent().removeView(liveEngineView)
    end
    previewCard.addView(liveEngineView, FrameLayout.LayoutParams(-1, -1))
    root.addView(previewCard, createSpacerLp(0, 14))
    previewCard.getLayoutParams().height = math.floor(210 * dm.density)

    local logToggleBtn = Button(ctx)
    logToggleBtn.setText("إظهار السجل التقني")
    styleButton(logToggleBtn, "secondary")
    root.addView(logToggleBtn, createSpacerLp(0, 10))

    local logScroll = ScrollView(ctx)
    logScroll.setVisibility(View.GONE)
    local logText = TextView(ctx)
    logText.setText("")
    logText.setTextColor(COLORS.muted)
    logText.setTextSize(12)
    logText.setTypeface(Typeface.MONOSPACE)
    logScroll.addView(logText)
    root.addView(logScroll, LinearLayout.LayoutParams(-1, 0, 1.0))

    logToggleBtn.setOnClickListener(function()
        local isHidden = (logScroll.getVisibility() == View.GONE)
        logScroll.setVisibility(isHidden and View.VISIBLE or View.GONE)
        logToggleBtn.setText(isHidden and "إخفاء السجل التقني" or "إظهار السجل التقني")
    end)

    local controls = LinearLayout(ctx)
    controls.setOrientation(LinearLayout.VERTICAL)
    controls.setPadding(0, 12, 0, 0)

    local startBtn = Button(ctx)
    startBtn.setText("ابدأ المحادثة")
    styleButton(startBtn, "accent")
    controls.addView(startBtn, createSpacerLp(0, 0))

    local camRow = LinearLayout(ctx)
    camRow.setOrientation(LinearLayout.HORIZONTAL)
    camRow.setVisibility(LinearLayout.GONE)
    camRow.setLayoutParams(createSpacerLp(14, 0))

    local toggleCamBtn = Button(ctx)
    toggleCamBtn.setText("تشغيل الكاميرا")
    styleButton(toggleCamBtn, "secondary")
    local camLp = LinearLayout.LayoutParams(0, -2, 1.0)
    camLp.rightMargin = 8
    camRow.addView(toggleCamBtn, camLp)

    local switchCamBtn = Button(ctx)
    switchCamBtn.setText("تبديل")
    switchCamBtn.setContentDescription("تبديل الكاميرا")
    styleButton(switchCamBtn, "secondary")
    local swLp = LinearLayout.LayoutParams(0, -2, 1.0)
    swLp.rightMargin = 8
    camRow.addView(switchCamBtn, swLp)

    local flashBtn = Button(ctx)
    flashBtn.setText("تشغيل الفلاش")
    styleButton(flashBtn, "secondary")
    camRow.addView(flashBtn, LinearLayout.LayoutParams(0, -2, 1.0))
    controls.addView(camRow)

    local stopBtn = Button(ctx)
    stopBtn.setText("إنهاء المكالمة")
    styleButton(stopBtn, "danger")
    stopBtn.setVisibility(View.GONE)
    controls.addView(stopBtn, createSpacerLp(14, 0))
    root.addView(controls)

    engineLogCallback = function(msg)
        mainHandler.post(Runnable{
            run = function()
                logText.append("> " .. redactSecrets(msg) .. "\n")
                logScroll.fullScroll(ScrollView.FOCUS_DOWN)
            end
        })
    end

    engineStateCallback = function(payload)
        mainHandler.post(Runnable{
            run = function()
                if payload == "CAM:true" then
                    toggleCamBtn.setText("إيقاف الكاميرا")
                    toggleCamBtn.setContentDescription("إيقاف الكاميرا")
                elseif payload == "CAM:false" then
                    toggleCamBtn.setText("تشغيل الكاميرا")
                    toggleCamBtn.setContentDescription("تشغيل الكاميرا")
                elseif payload == "TORCH:true" then
                    flashBtn.setText("إيقاف الفلاش")
                    flashBtn.setContentDescription("إيقاف الفلاش")
                elseif payload == "TORCH:false" then
                    flashBtn.setText("تشغيل الفلاش")
                    flashBtn.setContentDescription("تشغيل الفلاش")
                end
            end
        })
    end

    engineStatusCallback = function(st)
        mainHandler.post(Runnable{
            run = function()
                statusText.setText(st)
                if st == "البث مباشر الآن" then
                    startBtn.setVisibility(View.GONE)
                    stopBtn.setVisibility(View.VISIBLE)
                    camRow.setVisibility(LinearLayout.VISIBLE)
                    stopBtn.requestFocus()
                elseif st == "انتهت الجلسة" or st == "انقطع الاتصال" or st == "خطأ في شهادة الأمان" then
                    startBtn.setVisibility(View.VISIBLE)
                    startBtn.setEnabled(true)
                    stopBtn.setVisibility(View.GONE)
                    camRow.setVisibility(LinearLayout.GONE)
                end
            end
        })
    end

    startBtn.setOnClickListener(function()
        local active = getActiveKeyEntry()
        if not active or active.key == "" then
            speakText("أضف مفتاح API أولاً")
            showKeysManagerWindow()
            return
        end
        startBtn.setEnabled(false)
        local sdf = SimpleDateFormat("EEEE, d MMMM yyyy - HH:mm", Locale("ar", "EG"))
        local dateStr = sdf.format(Date())
        local js = string.format(
            "window.startCall(%s, %s, %s, %s, %s, %s);",
            jsQuote(active.key),
            jsQuote(geminiLiveModel),
            jsQuote(geminiLiveVoiceName),
            jsQuote(geminiLiveSystemInstruction),
            jsQuote(dateStr),
            jsQuote(tavilyApiKey)
        )
        liveEngineView.evaluateJavascript(js, nil)
    end)

    toggleCamBtn.setOnClickListener(function()
        if activity and activity.checkSelfPermission and activity.checkSelfPermission("android.permission.CAMERA") ~= PackageManager.PERMISSION_GRANTED then
            speakText("يرجى السماح بصلاحية الكاميرا أولاً")
            activity.requestPermissions({"android.permission.CAMERA"}, PERM_REQUEST_CODE)
            return
        end
        liveEngineView.evaluateJavascript("window.toggleCamera();", nil)
    end)
    switchCamBtn.setOnClickListener(function() liveEngineView.evaluateJavascript("window.switchCameraFacing();", nil) end)
    flashBtn.setOnClickListener(function()
        local nextEnable = not isNativeTorchActive
        toggleSystemTorch(nextEnable, function(ok)
            if ok then
                flashBtn.setText(nextEnable and "إيقاف الفلاش" or "تشغيل الفلاش")
                flashBtn.setContentDescription(nextEnable and "إيقاف الفلاش" or "تشغيل الفلاش")
                speakText(nextEnable and "الفلاش يعمل" or "تم إطفاء الفلاش")
                liveEngineView.evaluateJavascript(string.format("window.onSystemTorchToggled(%s);", tostring(nextEnable)), nil)
            else
                liveEngineView.evaluateJavascript("window.toggleTorch();", nil)
            end
        end)
    end)
    stopBtn.setOnClickListener(function() liveEngineView.evaluateJavascript("window.stopCall();", nil) end)
    exitBtn.setOnClickListener(function()
        liveEngineView.evaluateJavascript("window.stopCall();", nil)
        showDashboard()
    end)

    if activity then activity.setContentView(root) end
end

showHelpWindow = function()
    currentScreen = "help"
    local root = LinearLayout(ctx)
    root.setOrientation(LinearLayout.VERTICAL)
    root.setBackgroundColor(COLORS.bg)
    root.setPadding(30, 30, 30, 30)

    local scroll = ScrollView(ctx)
    local listBox = LinearLayout(ctx)
    listBox.setOrientation(LinearLayout.VERTICAL)

    local helpLines = {
        "إضافة Gemini Live - تطوير: أحمد حنفي - فكرة: فريد محمد",
        "1. افتح الإعدادات ثم إدارة مفاتيح API.",
        "2. اضغط إضافة مفتاح جديد واكتب اسماً للمفتاح.",
        "3. ألصق مفتاح Gemini API ثم اضغط حفظ.",
        "4. يمكنك إضافة أكثر من مفتاح واختيار المفتاح النشط يدوياً.",
        "5. من الرئيسية اضغط بدء البث ثم ابدأ المحادثة.",
        "6. اسمح بصلاحية الميكروفون والكاميرا عند الطلب.",
        "7. بعد بدء البث ستظهر أزرار تشغيل الكاميرا وتبديلها والفلاش.",
        "8. النماذج المتاحة: Gemini Live 1 (الافتراضي).",
        "9. Gemini 4 Live: نموذج الجيل الرابع للبث المباشر.",
        "10. Gemini Live Duplex 1 (تجريبي): يسمع ويشوف ويتكلم في نفس الوقت بدون انتظار دور.",
        "11. من الإعدادات يمكنك تغيير الصوت وتعليمات المساعد.",
        "12. يمكنك إضافة مفتاح Tavily اختيارياً للبحث في الإنترنت.",
        "13. لو ظهر خطأ، افتح السجل التقني داخل شاشة البث."
    }

    for _, line in ipairs(helpLines) do
        local tv = TextView(ctx)
        tv.setText(line)
        tv.setTextColor(COLORS.text)
        tv.setTextSize(16)
        tv.setPadding(0, 14, 0, 14)
        tv.setFocusable(true)
        listBox.addView(tv)
    end

    scroll.addView(listBox)
    root.addView(scroll, LinearLayout.LayoutParams(-1, 0, 1.0))

    local backBtn = Button(ctx)
    backBtn.setText("رجوع")
    styleButton(backBtn, "primary")
    backBtn.setOnClickListener(function() showDashboard() end)
    root.addView(backBtn, createSpacerLp(20, 0))

    if activity then activity.setContentView(root) end
end

-- 11. Dashboard Screen
showDashboard = function()
    currentScreen = "dashboard"
    local root = LinearLayout(ctx)
    root.setOrientation(LinearLayout.VERTICAL)
    root.setBackgroundColor(0xFF000000)
    root.setGravity(Gravity.CENTER_VERTICAL)
    root.setPadding(35, 35, 35, 35)

    local startBtn = Button(ctx)
    startBtn.setText("بدء البث")
    styleButton(startBtn, "primary")
    root.addView(startBtn, createSpacerLp(0, 22))

    local settingsBtn = Button(ctx)
    settingsBtn.setText("الإعدادات")
    styleButton(settingsBtn, "secondary")
    root.addView(settingsBtn, createSpacerLp(0, 22))

    local helpBtn = Button(ctx)
    helpBtn.setText("مساعدة")
    helpBtn.setContentDescription("مساعدة وشرح طريقة استخدام الإضافة")
    styleButton(helpBtn, "secondary")
    root.addView(helpBtn, createSpacerLp(0, 22))

    local closeBtn = Button(ctx)
    closeBtn.setText("إغلاق")
    styleButton(closeBtn, "danger")
    root.addView(closeBtn, createSpacerLp(0, 24))

    local credit = TextView(ctx)
    credit.setText("تطوير: أحمد حنفي - فكرة: فريد محمد")
    credit.setTextSize(14)
    credit.setTextColor(COLORS.status)
    credit.setGravity(Gravity.CENTER)
    credit.setFocusable(true)
    root.addView(credit)

    startBtn.setOnClickListener(function()
        if not getActiveKeyEntry() then
            speakText("أضف مفتاح API أولاً")
            showKeysManagerWindow()
            return
        end
        showGeminiLiveWindow()
    end)
    settingsBtn.setOnClickListener(function() showSettingsWindow() end)
    helpBtn.setOnClickListener(function() showHelpWindow() end)
    closeBtn.setOnClickListener(function()
        destroyEngineView()
        if activity then activity.finish() end
    end)

    if activity then activity.setContentView(root) end
end

-- 12. Lifecycle & Hardware Back Navigation
function onKeyDown(keyCode, event)
    if keyCode ~= BACK_KEY_CODE then return false end
    if currentScreen == "keys" then
        showSettingsWindow()
        return true
    end
    if currentScreen == "live" then
        if liveEngineView then liveEngineView.evaluateJavascript("window.stopCall();", nil) end
        showDashboard()
        return true
    end
    if currentScreen == "settings" or currentScreen == "help" then
        showDashboard()
        return true
    end
    destroyEngineView()
    if activity then activity.finish() end
    return true
end

function onDestroy()
    destroyEngineView()
end

mainHandler.post(Runnable{
    run = function()
        showDashboard()
    end
})
