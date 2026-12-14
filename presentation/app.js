"use strict";
const $ = (id) => document.getElementById(id);
const deck = $("deck"),
  dialog = $("dialog"),
  audio = $("sample");
const files = window.BUNDLED || {};
const src = (name) => files[name] || "assets/" + name;
if (!$("icons").firstElementChild)
  fetch("icons.svg")
    .then((r) => r.text())
    .then((svg) => ($("icons").innerHTML = svg));
const titles = [
  ["المقدمة", "Introduction"],
  ["المشكلة الهندسية", "Engineering problem"],
  ["جولة في التطبيق", "Product tour"],
  ["تجربة الوصف", "Audio demo"],
  ["آلية العمل", "System design"],
  ["محاكاة التأخير", "Latency simulator"],
  ["لغات البرمجة", "Programming languages"],
  ["المكتبات والخدمات", "Libraries & services"],
  ["مكتبة الصوت", "Voice library"],
  ["المساعد الشخصي", "Voice assistant"],
  ["تجربة مطابقة العبارات", "Routing experiment"],
  ["منهجية القياس", "Test protocol"],
  ["نتائج التحقق", "Verification"],
  ["الحدود والأمان", "Limits & safety"],
  ["الخطوة القادمة", "Next steps"],
];
const total = titles.length;
let en = location.search.includes("lang=en"),
  current = Math.max(
    0,
    Math.min(total - 1, (parseInt(location.hash.slice(1)) || 1) - 1),
  ),
  tab = 0,
  point = 0,
  conversation = 0,
  activeAudio = "";
const T = (ar, english) => (en ? english : ar);
const two = (n) => String(n).padStart(2, "0");
const icon = (name) =>
  `<svg class="ic" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.85" stroke-linejoin="round" stroke-linecap="round"><use href="#i-${name}"/></svg>`;
const button = (action, contents, css = "", label = "", extra = "") =>
  `<button class="${css}" data-action="${action}" ${label ? `aria-label="${label}" title="${label}"` : ""} ${extra}>${contents}</button>`;
const wave = () =>
  `<span class="wave" aria-hidden="true">${[14, 22, 38, 60, 35, 83, 41, 68, 100, 72, 44, 56, 36, 89, 76, 49, 37, 60, 36, 26, 33, 20, 13].map((h, i) => `<span style="--h:${h}%;--d:-${i * 0.13}s"></span>`).join("")}</span>`;
const nextIcon = () => icon(en ? "arrow-right" : "arrow-left");
const heading = (title, lead = "", more = "") =>
  `<div class="topic"><div class="kicker">${T(...titles[current])}</div><h2>${title}</h2>${lead ? `<p class="intro">${lead}</p>` : ""}${more}</div>`;
const split = (a, b, cls = "") => `<div class="split ${cls}">${a}${b}</div>`;
const note = (symbol, text) =>
  `<div class="row bar-note">${icon(symbol)}<span>${text}</span></div>`;
const box = (title, text) =>
  `<div class="feature"><strong>${title}</strong><p>${text}</p></div>`;
const cards = (items) =>
  `<div class="cards">${items.map(([symbol, title, text], i) => `<article class="card"><div class="icon-row"><i class="glyph ${i === 1 ? "violet" : ""}">${icon(symbol)}</i><span class="index">0${i + 1}</span></div><h3>${title}</h3><p>${text}</p></article>`).join("")}</div>`;
const tabs = (items, selected, action) =>
  `<div class="tabs">${items.map((item, i) => button(action + ":" + i, item, "chip " + (i === selected ? "active" : ""), "", `aria-pressed="${i === selected}"`)).join("")}</div>`;
const samples = {
  example: [
    "قدّامك كرسي. على يمينك باب. على شمالك موبايل.",
    "A chair ahead. A door to your right. A phone to your left.",
  ],
  scene_ahead_0: ["قدّامك كرسي.", "A chair ahead."],
  scene_right_6: ["على يمينك باب.", "A door to your right."],
  scene_left_18: ["على شمالك موبايل.", "A phone to your left."],
  scene_unknown: ["مش قادر أحدّد أمان الطريق.", "I cannot verify a clear path."],
  scene_slow: [
    "الاتصال بطيء، مفيش تنبيه حديث.",
    "Slow connection. No fresh alert.",
  ],
};
function listen(id, label) {
  return button(
    "audio:" + id,
    icon("audio-lines") + `<span>${label}</span>`,
    "secondary audio",
    "",
    `aria-pressed="false"`,
  );
}
const gallery = () => [
  [
    "home",
    T("الرئيسية", "Home"),
    T("أربع مهام في متناول اليد", "Four quick actions"),
    T(
      "تشغيل وضع المشي، تصوير صفحة، فتح كتاب أو اختيار صورة. لكل مهمة زر كبير بلون مختلف واسم يمكن لقارئ الشاشة نطقه.",
      "Start walking mode, photograph a page, open a book or choose an image. Large, color-coded buttons include accessible names.",
    ),
  ],
  [
    "live",
    T("الوصف", "Live"),
    T("المشهد حسب الحاجة", "The right level of detail"),
    T(
      "يختار المستخدم وصفًا مختصرًا أو تفصيليًا، أو ينتقل إلى الوضع التفاعلي ليسأل عن شيء محدد بدل الاستماع المستمر.",
      "Choose short or detailed narration, or switch to interactive mode to ask about a specific object instead of receiving continuous descriptions.",
    ),
  ],
  [
    "scan",
    T("القراءة", "Reading"),
    T("من الصورة إلى الكلام", "From pixels to speech"),
    T(
      "يختار المستخدم الكاميرا أو المعرض، فيستخرج التطبيق النص ويقرأه. ويمكن طلب وصف للصورة أو لقطات مختارة من فيديو.",
      "The camera or gallery supplies an image for text extraction and read-aloud. The app can also describe pictures and selected video frames.",
    ),
  ],
  [
    "assistant",
    T("المساعد", "Assistant"),
    T("مساعد يستجيب لاسمه", "A personal wake name"),
    T(
      "يختار المستخدم اسم النداء ويبدأ جلسة محدودة. مشاركة الشاشة وإرسال رسائل واتساب ميزتان منفصلتان ولكل منهما إذن خاص.",
      "A custom wake name activates commands during a time-limited session. Screen sharing and WhatsApp assistance require separate permissions.",
    ),
  ],
  [
    "room",
    T("التجربة", "Demo"),
    T("تجربة بدون تسجيل دخول", "No sign-in required"),
    T(
      "يمكن للجنة سماع ثلاثة تسجيلات من التطبيق بالضغط على أجزاء الصورة. التجربة لا تحتاج إلى حساب أو كاميرا أو اتصال بالشبكة.",
      "Tap three image regions to hear clips stored in the app. This demonstration requires no account, camera or network connection.",
    ),
  ],
  [
    "login",
    T("الدخول", "Sign in"),
    T("حساب للوصول إلى الخدمات", "Account-based access"),
    T(
      "تسجيل الدخول بالبريد وكلمة المرور يتيح استخدام خدمات التحليل السحابية حسب حدود الباقة، من غير وضع مفاتيح المزوّدين داخل التطبيق.",
      "Email and password sign-in enables metered cloud analysis without embedding provider keys in the app.",
    ),
  ],
];
function galleryView() {
  const list = gallery(),
    [file, name, title, desc] = list[tab];
  const other = (offset, cls) =>
    `<div class="phone sibling ${cls}" aria-hidden="true"><img src="${src(list[(tab + offset + list.length) % list.length][0] + ".webp")}" alt=""></div>`;
  return split(
    heading(
      T("داخل تطبيق <em>Baseer</em>", "Inside <em>Baseer</em>"),
      "",
      tabs(
        list.map((a) => a[1]),
        tab,
        "tab",
      ) +
        `<h3>${title}</h3><p class="body desc" aria-live="polite">${desc}</p><small>${T("صور من واجهات Flutter في بيئة اختبار ببيانات فارغة. اضغط على الشاشة لتكبيرها.", "Flutter screens rendered with empty test data. Select the phone to enlarge.")}</small>`,
    ),
    `<div class="devices">${other(-1, "")}${other(1, "end")}${button("zoom", `<img src="${src(file + ".webp")}" alt="${name}">`, "phone main", T("تكبير", "Enlarge") + " " + name)}${button("zoom", icon("zoom-in"), "round zoom", T("تكبير الشاشة", "Enlarge screen"))}</div>`,
    "showcase",
  );
}
const spots = [
  ["scene_ahead_0", "كرسي", "Chair", 50, 61],
  ["scene_right_6", "باب", "Door", 88, 45],
  ["scene_left_18", "موبايل", "Phone", 17, 84],
];
function demo() {
  const id = spots[point][0];
  const options = spots.map(([, ar, title], i) => `${i + 1} · ${T(ar, title)}`);
  return split(
    heading(
      T("أين يقع <em>الشيء؟</em>", "Where is <em>the object?</em>"),
      T(
        "اختر نقطة في الصورة لتسمع كيف يصف بصير موقعها بالمصري.",
        "Pick a point in the picture to hear the location in Egyptian Arabic.",
      ),
      tabs(options, point, "point") +
        button(
          "audio:" + id,
          `<i>${icon("play")}</i><span><small>${T("الوصف الصوتي", "Egyptian Arabic audio")}</small><b>${T(...samples[id])}</b></span>` +
            wave(),
          "speech audio",
        ) +
        `<small>${T("محاكاة تعليمية بمواقع محددة مسبقًا وتسجيلات من التطبيق، وليست تحليلًا حيًا للصورة.", "Illustrative simulation using predefined positions and app audio, not live image analysis.")}</small>`,
    ),
    `<figure class="picture scene"><img src="${src("scene.jpg")}" alt="${T("كرسي في المنتصف، باب على اليمين وموبايل على طاولة يسارًا", "Chair in the center, door on the right and phone on the left")}">${spots.map(([, ar, name, x, y], i) => button("point:" + i, i + 1, "pin " + (point === i ? "active" : ""), T(ar, name), `style="left:${x}%;top:${y}%" aria-pressed="${i === point}"`)).join("")}</figure>`,
  );
}
function chat() {
  let body = `<div class="bubble user"><small>${T("المستخدم", "User")}</small>${T("يا نور، ابعت واتساب لأحمد وقوله هتأخر عشر دقايق.", "Noor, send Ahmed a WhatsApp message saying I’ll be ten minutes late.")}</div><div class="bubble"><small>Baseer</small>${T("أحمد، آخر أرقام ١٢٣٤. نص الرسالة: هتأخر عشر دقايق. أكّد الإرسال أو قول إلغاء.", "Ahmed, number ending 1234. Message: I’ll be ten minutes late. Confirm or cancel?")}</div>`;
  if (conversation === 0)
    body += `<div class="row">${button("confirm", T("تأكيد تجريبي", "Simulate confirmation"), "primary")}${button("cancel", T("إلغاء", "Cancel"), "secondary")}</div>`;
  else
    body += `<div class="bubble user">${conversation === 1 ? T("يا نور، أكّد الإرسال.", "Noor, confirm sending.") : T("إلغاء.", "Cancel.")}</div><div class="bubble">${conversation === 1 ? T("الخطوة التالية في التطبيق: مطابقة المحادثة والنص قبل محاولة الضغط مرة واحدة.", "Next in the app: verify the chat and text before attempting a single click.") : T("أُلغي الطلب. لن يحاول التطبيق الإرسال.", "Cancelled. No send attempt.")}</div>${button("restart", icon("rotate-ccw") + T("إعادة التجربة", "Try again"), "chip")}`;
  return split(
    heading(
      T(
        "القرار الأخير <em>للمستخدم</em>",
        "The user has <em>the final say</em>",
      ),
      T(
        "يقرأ المساعد الاسم وآخر أربعة أرقام ونص الرسالة. إذا تشابهت الأسماء، يطلب من المستخدم اختيار المستلم.",
        "The assistant reads the name, last four digits and message back. Ambiguous contacts require the user to choose.",
      ),
      box(
        T("مهلة تأكيد: ٣٠ ثانية", "30-second confirmation window"),
        T(
          "الإلغاء أو انتهاء المهلة يوقف الطلب. الضغط على زر الإرسال لا يثبت وصول الرسالة.",
          "Cancelling or timing out clears the request. A send-button click does not prove delivery.",
        ),
      ) +
        `<small>${T("محاكاة نصية فقط. لا تتصل بواتساب ولا ترسل أي رسالة.", "Text simulation only. No WhatsApp access or real messages.")}</small>`,
    ),
    `<div class="panel conversation" aria-live="polite">${body}</div>`,
  );
}
const refsButton = () =>
  button(
    "refs",
    icon("book-marked") + T("المراجع والبيانات", "Sources & data"),
    "secondary",
  );
let layer = 0,
  group = 0,
  trial = 1,
  delay = 1200;
const stackData = () => [
  [
    "smartphone",
    "Dart",
    "Flutter",
    T("واجهة التطبيق", "App interface"),
    T(
      "يبني Flutter الشاشات، ويدير كود Dart انتقال الجلسة من الانتظار إلى التحليل ثم النطق. تبقى واجهة المستخدم متزامنة مع الكاميرا والميكروفون.",
      "Flutter renders each screen. Dart coordinates capture, analysis and speech so controls track the camera and microphone.",
    ),
    "live_assist_cubit.dart",
  ],
  [
    "layers",
    "Kotlin",
    "Android",
    T("خدمات الهاتف", "Native services"),
    T(
      "تتواصل واجهة Flutter مع أندرويد عبر MethodChannel. بعد موافقة المستخدم تلتقط خدمة MediaProjection صورة للشاشة عند الطلب، وتتوقف بانتهاء الجلسة.",
      "Flutter calls Android through a MethodChannel. After consent, the MediaProjection service captures a screen on request and stops at session end.",
    ),
    "ScreenCaptureService.kt",
  ],
  [
    "cloud",
    "JavaScript",
    "Node.js",
    T("بوابة الخدمات", "API gateway"),
    T(
      "تتحقق بوابة على Vercel من جلسة الحساب وحصة الاستخدام، ثم تمرّر الطلب إلى خدمة الرؤية أو الصوت. مفاتيح المزوّدين لا تُضمّن في التطبيق.",
      "A Vercel function checks the user session and quota before routing requests to vision or speech services. Provider keys stay off the device.",
    ),
    "baseer-api/api/[route].js",
  ],
  [
    "database",
    "SQL",
    "PostgreSQL",
    T("الحسابات والاستخدام", "Accounts & usage"),
    T(
      "يدير Supabase تسجيل الدخول. تفصل سياسات أمان الصفوف بيانات المستخدمين، وتحتسب دالة في قاعدة البيانات الطلبات حسب الباقة.",
      "Supabase handles authentication. Row-level policies isolate user records, and a database function meters requests for each plan.",
    ),
    "baseer-api/schema.sql",
  ],
];
function stackView() {
  const rows = stackData(),
    [symbol, language, runtime, title, info, path] = rows[layer];
  const layers = rows
    .map(([glyph, lang, env], i) =>
      button(
        "layer:" + i,
        `<bdi class="index">0${i + 1}</bdi>${icon(glyph)}<strong>${lang}</strong><span>${env}</span>${icon("chevron-right")}`,
        "layer " + (i === layer ? "chosen" : ""),
        "",
        `aria-pressed="${i === layer}"`,
      ),
    )
    .join("");
  return (
    heading(
      T(
        "أربع لغات، <em>أربع مسؤوليات</em>",
        "Four languages, <em>four roles</em>",
      ),
    ) +
    split(
      `<div class="layers" dir="ltr">${layers}</div>`,
      `<article class="panel detail" aria-live="polite"><div class="row"><i class="glyph">${icon(symbol)}</i><bdi>${language} · ${runtime}</bdi></div><h3>${title}</h3><p>${info}</p><code dir="ltr">${path}</code></article>`,
      "stackView",
    ) +
    `<small>${T("اختَر طبقة لاستكشافها. الواجهة بالعربية والإنجليزية، وتعرض إعدادات الوصف خمس لغات.", "Select a layer to explore it. The UI is Arabic and English; Live Assist lists five language options.")}</small>`
  );
}
const libs = () => [
  [
    T("الصور والرؤية", "Imaging"),
    [
      [
        "camera",
        "camera",
        T("التقاط الإطار", "Frame capture"),
        T(
          "تزوّد التطبيق بإطارات المعاينة. يعالج التطبيق إطارًا واحدًا في المرة لتجنّب تكدّس الطلبات.",
          "Feeds preview frames into a single-in-flight analysis loop to avoid a backlog.",
        ),
      ],
      [
        "scan-line",
        "image",
        T("تجهيز الصورة", "Image preparation"),
        T(
          "تعديل أبعاد الصورة وتجهيزها للإرسال يقلّلان حجم البيانات قبل طلب التحليل.",
          "Resizes and encodes frames to reduce the image payload sent for analysis.",
        ),
      ],
      [
        "scan-eye",
        "ML Kit",
        T("تسميات محلية", "Local labels"),
        T(
          "توفّر google_mlkit_image_labeling تسميات عامة لبعض الصور. لا تحدّد المسافة أو أمان الطريق.",
          "google_mlkit_image_labeling provides basic image labels, not distance or evidence that a path is safe.",
        ),
      ],
    ],
  ],
  [
    T("الصوت والأوامر", "Speech"),
    [
      [
        "mic",
        "speech_to_text",
        T("من الكلام إلى النص", "Speech input"),
        T(
          "يستقبل نتائج جزئية ونهائية من خدمة الهاتف. يتعامل مع أوامر الإيقاف بسرعة وينتظر النتيجة النهائية لباقي المهام.",
          "Receives partial and final transcripts from the OS. Stop can interrupt early; ordinary actions wait for a final result.",
        ),
      ],
      [
        "audio-lines",
        "just_audio",
        T("تشغيل التسجيلات", "Audio playback"),
        T(
          "يشغّل ملفات MP3 المدمجة والردود الصوتية المنزّلة. يمكن قطع التسجيل عند تغيير الطلب.",
          "Plays bundled MP3s and downloaded speech. A newer request can interrupt the previous one.",
        ),
      ],
      [
        "speaker",
        "flutter_tts",
        T("نطق الجهاز", "Device speech"),
        T(
          "يُستخدم عند اختياره أو لتنبيه عاجل لا يطابق تسجيلًا. لا يتحوّل إليه الوصف المصري تلقائيًا عند فشل الشبكة بالإعداد الافتراضي.",
          "Used by choice or for unmatched urgent alerts. Ordinary Egyptian narration does not switch on network failure by default.",
        ),
      ],
    ],
  ],
  [
    T("إدارة التطبيق", "Coordination"),
    [
      [
        "layers",
        "flutter_bloc",
        T("حالة الجلسة", "Session state"),
        T(
          "يدير Cubit حالات مثل «جارٍ التجهيز» و«مباشر» و«متوقّف»، وتعرض الشاشة الحالة الحالية.",
          "Cubits represent lifecycle stages such as preparing, live and idle, which are reflected in the UI.",
        ),
      ],
      [
        "waypoints",
        "get_it",
        T("مشاركة الخدمات", "Shared services"),
        T(
          "يسجّل خدمة واحدة للميكروفون حتى لا تتنافس الشاشات على فتحه، ويوحّد الوصول إلى الصوت.",
          "Supplies shared recognition and playback services so screens do not compete for the microphone.",
        ),
      ],
      [
        "cloud",
        "dio",
        T("الاتصال والإلغاء", "Network & cancellation"),
        T(
          "يرسل الطلبات إلى البوابة. عند تغيّر الجلسة يمكن إلغاء الطلب القديم بدل انتظار نتيجته.",
          "Routes requests through the gateway. Cancellation tokens allow outdated work to be dropped.",
        ),
      ],
    ],
  ],
];
function libraries() {
  const data = libs();
  return (
    heading(
      T("ما دور كل <em>مكتبة؟</em>", "What does each <em>library do?</em>"),
      "",
      tabs(
        data.map((r) => r[0]),
        group,
        "group",
      ),
    ) +
    `<div class="cards libraries">${data[group][1].map(([glyph, lib, title, info], i) => `<article class="card"><i class="glyph ${i === 1 ? "violet" : ""}">${icon(glyph)}</i><bdi>${lib}</bdi><h3>${title}</h3><p>${info}</p></article>`).join("")}</div>` +
    note(
      "brain-circuit",
      T(
        "خدمات خارجية وليست مكتبات: Gemini أو NVIDIA NIM للرؤية، وHamsa لتوليد الصوت المصري.",
        "External services, not libraries: Gemini or NVIDIA NIM for vision and Hamsa for Egyptian speech synthesis.",
      ),
    )
  );
}
function verdict() {
  return delay < 2000
    ? T("الإطار ما زال صالحًا زمنيًا", "Frame within time limit")
    : T("تجاهُل الإطار المتأخر", "Discard expired frame");
}
function ageDemo() {
  return split(
    heading(
      T("متى يكون <em>الصمت أفضل؟</em>", "When is <em>silence better?</em>"),
      T(
        "في وضع المشي، يبدأ العدّ لحظة التقاط الصورة. إذا بلغ عمر الإطار ثانيتين قبل بدء النطق، تُرفض النتيجة حتى لو بدت صحيحة.",
        "Walking mode measures age from capture. A result that reaches two seconds before playback is rejected even if the description seems correct.",
      ),
      box(
        T("حرّك المؤشّر وراقب القرار", "Move the slider to test the rule"),
        T(
          "يشمل العمر الالتقاط والرفع والتحليل وانتظار الصوت. نفترض هنا أن المشهد والجلسة لم يتغيّرا.",
          "Age includes capture, upload, analysis and audio waiting time. Assume an unchanged scene and session.",
        ),
      ) +
        `<small>${T("محاكاة لقاعدة برمجية، وليست قياسًا لسرعة الهاتف.", "A rule simulation, not measured phone performance.")}</small>`,
    ),
    `<div class="panel age ${delay >= 2000 ? "expired" : ""}" id="age"><div class="row"><i class="glyph">${icon("timer")}</i><strong>${T("عمر الإطار", "Frame age")}</strong></div><output for="delay" id="time" dir="ltr">${(delay / 1000).toFixed(2)} s</output><div dir="ltr" class="scale"><input type="range" id="delay" aria-label="${T("عمر الإطار بالمللي ثانية", "Frame age in milliseconds")}" min="0" max="4000" step="50" value="${delay}"><div><bdi>0 s</bdi><bdi>2 s</bdi><bdi>4 s</bdi></div></div><div id="verdict" aria-live="polite">${verdict()}</div><code dir="ltr">frameAge &lt; 2000 ms</code></div>`,
  );
}
document.addEventListener("input", (e) => {
  if (e.target.id !== "delay") return;
  delay = +e.target.value;
  $("age").classList.toggle("expired", delay >= 2000);
  $("time").textContent = (delay / 1000).toFixed(2) + " s";
  $("verdict").textContent = verdict();
});
function experiment() {
  const variants = [
    [
      T("صيغة بسيطة", "Standard"),
      "قدامك كرسي.",
      360,
      T(
        "النتيجة المتوقعة: تشغيل تسجيل الشيء في الاتجاه الصحيح.",
        "Expected: exact object and direction clip.",
      ),
    ],
    [
      T("علامات ترقيم", "Punctuation"),
      "قدامك، فيه كرسي!",
      0,
      T(
        "التعديل يتعرّف على الفاصلة وعلامة التعجّب دون إسقاط الاتجاه.",
        "The updated parser handles a comma and exclamation point without losing direction.",
      ),
    ],
    [
      T("عدم يقين", "Uncertainty"),
      "ممكن يكون قدامك كرسي.",
      360,
      T(
        "النتيجة الصحيحة هنا هي رفض التسجيل الجازم حتى لا تتحوّل الاحتمالية إلى يقين.",
        "Correct means rejecting a definitive recording to preserve the uncertainty.",
      ),
    ],
    [
      T("سؤال", "Question"),
      "قدامك كرسي؟",
      360,
      T(
        "النتيجة الصحيحة هي عدم تحويل السؤال إلى جملة خبرية مسجّلة.",
        "Correct means not replacing a question with a recorded statement.",
      ),
    ],
  ];
  const [, line, before, detail] = variants[trial];
  return split(
    heading(
      T(
        "هل تغيّر الفاصلة <em>قرار النطق؟</em>",
        "Can a comma change <em>audio routing?</em>",
      ),
      T(
        "مرّرنا ١٤٤٠ جملة مُنشأة برمجيًا إلى نسختين من دالة مطابقة التسجيلات: ١٢٠ اسمًا × ٣ اتجاهات × ٤ صيغ.",
        "We ran 1,440 generated phrases through two versions of the clip matcher: 120 nouns × 3 directions × 4 templates.",
      ),
      tabs(
        variants.map((v) => v[0]),
        trial,
        "trial",
      ) +
        `<small>${T("اختبار موجّه لقواعد النص فقط. لا يقيس دقة الرؤية أو فهم الكلام الطبيعي.", "A targeted text regression test. It does not measure vision accuracy or real-world speech recognition.")}</small>`,
    ),
    `<div class="panel chart" aria-live="polite"><small>${T("مثال من مجموعة الاختبار", "Example test input")}</small><h3 dir="rtl">«${line}»</h3><p>${detail}</p>${[before, 360].map((v, i) => `<div class="series"><div dir="ltr"><bdi>${i ? "v1.4.0" : "v1.3.1"}</bdi><strong>${v} / 360</strong></div><div class="meter" dir="ltr"><i style="width:${v / 3.6}%"></i></div></div>`).join("")}<small>${T("عدد القرارات المطابقة للمتوقّع في الصيغة المختارة.", "Correct routing decisions for the selected template.")}</small></div>`,
  );
}
function questions() {
  const answers = [
    [
      T("ما اللغات المتاحة للمستخدم؟", "Which languages can a user choose?"),
      T(
        "الواجهة بالعربية والإنجليزية. تعرض إعدادات المساعد المباشر العربية والإنجليزية والفرنسية والإسبانية والألمانية. الصوت المصري والتسجيلات الجاهزة مخصّصة للعربية. يعتمد نطق اللغات الأخرى على أصوات الجهاز ولا ندّعي تساوي دقة الوصف بين اللغات.",
        "The interface is Arabic and English. Live Assist lists Arabic, English, French, Spanish and German. Egyptian recordings are Arabic only. Other speech relies on device voices; equal description quality across languages has not been established.",
      ),
    ],
    [
      T(
        "ما الإضافة الهندسية مقارنة بطلب وصف صورة من نموذج جاهز؟",
        "What goes beyond a vision API call?",
      ),
      T(
        "لا يدرّب المشروع نموذج رؤية جديدًا. الإضافة هي إدارة عمر الإطار، ومنع تكرار الوصف، واختيار تسجيل يطابق العبارة كاملة، وإلغاء الرد القديم عند تغيّر الطلب. يمكن فحص كل قرار على حدة.",
        "Baseer does not train a new vision model. Its engineering contribution is coordinating frame expiry, repeat suppression, exact phrase matching and interruption. Each decision can be tested independently.",
      ),
    ],
    [
      T("لماذا ثانيتان؟", "Why two seconds?"),
      T(
        "هذا حدّ اختاره التصميم للتخلّص من النتائج القديمة، وليس حدًا مثاليًا أثبتته دراسة. لاختباره نقارن أعمارًا مختلفة ونحسب نسبة التنبيهات المرفوضة وعدد الأوصاف التي أصبحت قديمة.",
        "Two seconds is a design choice, not a validated optimum. A follow-up could compare cutoffs using rejection rates and stale descriptions.",
      ),
    ],
    [
      T("هل التطبيق يعمل دون إنترنت؟", "Does everything work offline?"),
      T(
        "يمكن تشغيل التسجيلات وتجربة الغرفة بدون اتصال. توجد تسميات محلية محدودة للصور، لكن تحليل المشي يعتمد على مزوّد رؤية متصل. والتعرّف على الكلام يعتمد على خدمة الهاتف.",
        "The room demo and stored clips work offline. Local image labels are limited; walking analysis needs a remote vision service. Speech recognition depends on the phone’s speech service.",
      ),
    ],
    [
      T(
        "لماذا لا نكتفي بالبحث عن كلمة «كرسي»؟",
        "Why not just match the word “chair”?",
      ),
      T(
        "وجود الكلمة في جملة مثل «مفيش كرسي قدامك» لا يسمح بنطق «قدامك كرسي». لذلك تُطابق الدالة الجملة واتجاهها، وترفض الاختصار في حالات مثل النفي وعدم اليقين.",
        "“There is no chair ahead” still contains “chair”. Matching a whole phrase and its direction avoids turning negation or uncertainty into an affirmative recording.",
      ),
    ],
    [
      T(
        "كيف نحمي الخصوصية عند العرض؟",
        "How is privacy handled in a demonstration?",
      ),
      T(
        "نستخدم بيانات وصورة تجريبية وليس شاشة شخصية. في التطبيق الفعلي، تحتاج مشاركة الشاشة إلى موافقة لكل جلسة، ونشرح أن التحليل قد يتم سحابيًا قبل الإرسال.",
        "Use a prepared image and synthetic examples, not a private screen. In the application, screen sharing requires per-session consent and users must understand that analysis may occur in the cloud.",
      ),
    ],
    [
      T("ماذا لم نُثبت بعد؟", "What is still unverified?"),
      T(
        "لم نقِس التأخير على هاتف حقيقي أو دقة رصد العوائق في الشارع. الاختبارات المعروضة تؤكد سلوكًا برمجيًا محددًا، ولا تثبت أمان التنقّل.",
        "Phone latency and real-world obstacle accuracy remain unmeasured. These tests verify software behavior, not safe navigation.",
      ),
    ],
  ];
  modal(
    T("أسئلة اللجنة", "Judge Q&A"),
    answers
      .map(([q, a]) => `<details><summary>${q}</summary><p>${a}</p></details>`)
      .join("") +
      button(
        "refs",
        icon("book-marked") + T("المراجع والبيانات", "Sources & data"),
        "sources",
      ),
  );
}

function judgeNotes() {
  const checklist = [
    [
      T("قبل البداية", "Before you start"),
      T(
        "افتح العرض محليًا، اختبر مستوى صوت الوسائط، وأوقف الإشعارات الخاصة. افتح تجربة الغرفة من شاشة الدخول في التطبيق.",
        "Open the local copy, test media volume, silence private notifications and open the room demo on the sign-in screen.",
      ),
    ],
    [
      T("افتتاحية • ٣٠ ثانية", "Hook • 30 seconds"),
      T(
        "اسأل: لو عرفت إن في كرسي قدامي بس بعد ما اتحركت، هل الوصف لسه مفيد؟ شغّل عينة الغلاف.",
        "Ask whether a chair description is still useful after the listener has moved. Play the opening sample.",
      ),
    ],
    [
      T("الديمو • دقيقة", "Demo • 1 minute"),
      T(
        "خلّي أحد الحكّام يختار نقطة في الغرفة. وضّح إن المواضع معدّة مسبقًا. لو هتجرّب الكاميرا استخدم أشياء ثابتة من غير تصوير الحضور.",
        "Invite a judge to select a hotspot. Explain that positions are predefined. For a live camera trial, use stationary objects away from faces.",
      ),
    ],
    [
      T("الإضافة الهندسية • دقيقة", "Contribution • 1 minute"),
      T(
        "فرّق بين النماذج الجاهزة وبين منطق المشروع: رفض الإطارات القديمة، مطابقة الجملة الكاملة بالتسجيل، وحماية أوامر التأكيد.",
        "Separate third-party models from the project logic: frame expiry, full-phrase routing and confirmation safeguards.",
      ),
    ],
    [
      T("النتائج والحدود • دقيقة", "Evidence • 1 minute"),
      T(
        "قارن نتيجة علامات الترقيم بالسؤال وعدم اليقين. أكّد أن زمن الاستجابة ودقة الرؤية في الواقع ما زالا يحتاجان تجربة مستقلة.",
        "Compare punctuation with questions and uncertainty. Stress that actual response time and field accuracy still need independent testing.",
      ),
    ],
  ];
  modal(
    T("دليل التقديم", "Presenter guide"),
    checklist
      .map(
        ([title, text]) => `<article><h3>${title}</h3><p>${text}</p></article>`,
      )
      .join("") +
      button("go:3", icon("play") + T("فتح الديمو", "Open demo"), "secondary"),
  );
}

function slideContent() {
  switch (current) {
    case 0:
      return `<div class="hero"><div class="eyebrow"><i class="dot"></i><bdi>ISEF</bdi><span style="opacity:.45">/</span>${T("هندسة البرمجيات", "Software engineering")}</div><h1 lang="en">Baseer<em>.</em></h1><h2>${T("عينٌ تسمع بها <em>العالم</em>", "See the world <em>through sound</em>")}</h2><p>${T("مساعد للمكفوفين وضعاف البصر يصف المشهد ويقرأ النصوص بالمصري، ويستجيب للأوامر الصوتية.", "An assistive Android app that turns scenes and text into spoken Egyptian Arabic for people who are blind or have low vision.")}</p><div class="cta">${button("next", T("ابدأ العرض", "Start presentation") + nextIcon(), "primary")}${listen("example", T("اسمع بصير", "Hear Baseer"))}</div></div>`;
    case 1:
      return split(
        heading(
          T(
            "ماذا لو وصل الوصف <em>متأخرًا؟</em>",
            "What if the description arrives <em>too late?</em>",
          ),
          T(
            "قد يتغيّر موقع الشخص أو العائق بينما ينتظر الهاتف تحليل الصورة وتوليد الصوت. وصفٌ صحيح للقطة قديمة يمكن أن يضلّل المستخدم.",
            "A person or obstacle may move while the phone waits for image analysis and speech synthesis. Even an accurate description of an old frame can mislead.",
          ),
          box(
            T("السؤال الهندسي", "Engineering question"),
            T(
              "هل يمكن تقليل زمن بدء النطق للعبارات المتكررة، من غير فقد الاتجاه أو نطق وصف لم يعد صالحًا؟",
              "Can we shorten time to first audio for frequent phrases without losing direction or speaking an outdated scene?",
            ),
          ) +
            `<small>${T("معيار التصميم: لا يعلن التطبيق أن الطريق آمن عندما لا يظهر عائق واضح.", "Design constraint: never declare a path safe because no obvious obstacle was detected.")}</small>`,
        ),
        `<figure class="picture problem"><img src="${src("problem.jpg")}" alt="${T("شخص يستخدم عصا بيضاء عند حافة الرصيف", "A white cane at a curb")}"><figcaption>${T("صورة توضيحية", "Illustration")}</figcaption></figure>`,
      );
    case 2:
      return galleryView();
    case 3:
      return demo();
    case 4:
      return (
        heading(
          T(
            "من إطار الكاميرا إلى <em>الأذن</em>",
            "From camera frame to <em>speech</em>",
          ),
          T(
            "في وضع المشي، يبدأ حساب عمر الصورة لحظة الالتقاط. يجري تحليل إطار واحد في كل مرة.",
            "In walking mode, frame age starts at capture. Only one frame is analyzed at a time.",
          ),
        ) +
        cards([
          [
            "camera",
            T("التقاط المشهد", "Capture"),
            T(
              "تُجهّز الكاميرا صورة صغيرة بالاتجاه الصحيح. تغيّر المشهد أو إيقاف الجلسة يلغي النتيجة المنتظرة.",
              "The camera prepares an upright, bounded image. A scene change or stopped session invalidates pending results.",
            ),
          ],
          [
            "brain-circuit",
            T("تحديد العائق", "Interpret"),
            T(
              "يطلب التطبيق من نموذج الرؤية تحديد العائق الظاهر وجهته دون تخمين المسافة. لا تكفي تسميات الصور المحلية لتحديد القرب.",
              "The vision model describes a visible obstacle and its direction without guessing distance. Local labels cannot establish proximity.",
            ),
          ],
          [
            "audio-lines",
            T("اختيار الصوت", "Route audio"),
            T(
              "عند تطابق العبارة يُشغّل تسجيلًا محليًا. للتنبيه العاجل غير المطابق يستخدم نطق الجهاز بدل انتظار السحابة، مع اهتزاز عند رصد القرب.",
              "An exact phrase plays locally. Unmatched urgent alerts use device speech, not cloud synthesis. Proximity alerts include vibration.",
            ),
          ],
        ]) +
        note(
          "timer",
          T(
            "ثانيتان حدّ صلاحية إطار المشي قبل بدء التنبيه، وليستا وعدًا بزمن استجابة.",
            "Two seconds is the walking-frame freshness limit before starting a cue, not a guaranteed response time.",
          ),
        )
      );
    case 5:
      return ageDemo();
    case 6:
      return stackView();
    case 7:
      return libraries();
    case 8:
      return split(
        heading(
          T(
            "لِمَ نولّد الصوت <em>كل مرة؟</em>",
            "Why synthesize <em>every time?</em>",
          ),
          T(
            "سجّلنا أسماء الأشياء والاتجاهات وركّبنا منها عبارات جاهزة. عند التطابق لا يحتاج تشغيل الصوت إلى طلب شبكة إضافي.",
            "We combined object names and directional recordings into ready-to-play phrases. A match skips the extra speech request.",
          ),
          box(
            T("المعنى قبل السرعة", "Meaning before speed"),
            T(
              "«قدامك كرسي» تطابق التسجيل. أمّا «ممكن يكون فيه كرسي» فلا نختصرها إلى وصف مؤكد.",
              "“A chair ahead” matches a clip. “There might be a chair” must not become a statement of certainty.",
            ),
          ) +
            listen(
              "scene_unknown",
              T("اسمع ردّ عدم اليقين", "Hear an uncertainty cue"),
            ),
        ),
        `<div class="panel"><div class="metric"><bdi class="big">500</bdi><span>${T("ملف صوتي مدمج", "bundled audio files")}</span></div><div class="stack"><i style="--size:360;--tone:var(--mint)"></i><i style="--size:120;--tone:var(--lilac)"></i><i style="--size:20;--tone:#ffca89"></i></div>${[
          [
            360,
            "var(--mint)",
            T("١٢٠ شيئًا × ٣ اتجاهات", "120 objects × 3 directions"),
          ],
          [120, "var(--lilac)", T("أسماء الأشياء منفردة", "Object names")],
          [20, "#ffca89", T("إرشادات ورسائل حالة", "Guidance and status cues")],
        ]
          .map(
            ([n, c, l]) =>
              `<div class="key" style="--tone:${c}">${l}<strong>${n}</strong></div>`,
          )
          .join(
            "",
          )}<hr style="border:0;border-top:1px solid var(--line)"><small>${T("إجمالي حجم الملفات: ٦٫٠٤ ميجابايت تقريبًا. تحليل المشهد نفسه قد يحتاج إلى الإنترنت.", "Total file size: about 6.04 MB. Scene analysis itself may still require the internet.")}</small></div>`,
      );
    case 9:
      return chat();
    case 10:
      return experiment();
    case 11:
      return (
        heading(
          T(
            "كيف نختبر <em>فرق الزمن؟</em>",
            "How should we test <em>latency?</em>",
          ),
          T(
            "خطة تجربة مقترحة، لم تُنفّذ بعد. الفرضية: التسجيل المحلي يقلّل زمن بدء الصوت مقارنة بتوليد العبارة نفسها عبر الشبكة.",
            "Proposed experiment, not yet conducted. Hypothesis: local playback reduces time to first audio compared with synthesizing the same phrase online.",
          ),
        ) +
        cards([
          [
            "layers",
            T("مقارنة مزدوجة", "Paired comparison"),
            T(
              "نختار ٣٠ عبارة تغطي الاتجاهات الثلاثة. نشغّل كل عبارة محليًا وسحابيًا عشر مرات بترتيب عشوائي.",
              "Choose 30 phrases covering three directions. Play each locally and in the cloud ten times in randomized order.",
            ),
          ],
          [
            "ruler",
            T("ضبط المتغيّرات", "Controls"),
            T(
              "نثبّت الهاتف وإصدار التطبيق ومستوى الصوت والعبارات. نكرر التجربة على شبكة مستقرة وأخرى بطيئة ونفصل نتائج الشبكتين.",
              "Keep the phone, build, volume and phrases fixed. Repeat on stable and slow networks and report them separately.",
            ),
          ],
          [
            "timer",
            T("قياس وتأكّد", "Measurements"),
            T(
              "نقيس من جاهزية النص إلى أول صوت، ونعرض الوسيط والمئين ٩٥ ومعدل الفشل. نفحص أخطاء الاتجاه والنفي بشكل مستقل.",
              "Measure from text ready to first audible sound. Report the median, 95th percentile and failure rate. Check direction and negation separately.",
            ),
          ],
        ]) +
        note(
          "flask-conical",
          T(
            "نقيس زمن تحليل الصورة في تجربة منفصلة حتى لا ننسب تأخير الرؤية إلى الصوت.",
            "Measure image-analysis latency separately so it is not attributed to speech.",
          ),
        )
      );
    case 12:
      return (
        heading(
          T("ما الذي <em>تحقّقنا منه؟</em>", "What have we <em>verified?</em>"),
          T(
            "نتائج فنية لنموذج Android 1.4.0، وليست دراسة مستخدمين أو قياسًا لدقة اكتشاف العوائق.",
            "Technical checks on Android build 1.4.0, not a user study or obstacle-detection accuracy measurement.",
          ),
        ) +
        `<div class="cards">${[
          [
            "298",
            T("اختبار تطبيق ناجح", "App tests passed"),
            T(
              "شملت منطق الأوامر وإلغاء الردود القديمة. تخطّى التشغيل ٩ اختبارات أخرى.",
              "Includes command logic and stale-response cancellation. Nine additional tests were skipped.",
            ),
          ],
          [
            "500<span> / 500</span>",
            T("ملف صوتي مطابق", "Matching audio files"),
            T(
              "قورنت ملفات الصوت داخل حزمة APK بالملفات الأصلية بايتًا ببايت. هذا لا يقيّم جودة النطق.",
              "Every audio asset in the APK matched its source byte for byte. This does not assess pronunciation.",
            ),
          ],
          [
            "15",
            T("إصدار أندرويد على المحاكي", "Android emulator version"),
            T(
              "نجح التثبيت وفتح التطبيق وبقي في الواجهة بعد ١٢ ثانية. لم نختبر به المشي أو إرسال رسائل حقيقية.",
              "The app installed, launched and remained in the foreground after 12 seconds. No real walking or messaging trial was performed.",
            ),
          ],
        ]
          .map(
            ([num, title, desc]) =>
              `<article class="card"><bdi class="value">${num}</bdi><h3>${title}</h3><p>${desc}</p></article>`,
          )
          .join("")}</div><div class="row">${refsButton()}</div>`
      );
    case 13:
      return (
        heading(
          T(
            "الاستقلالية تبدأ <em>بحدود واضحة</em>",
            "Independence needs <em>clear boundaries</em>",
          ),
        ) +
        cards([
          [
            "triangle-alert",
            T("سلامة الحركة", "Mobility safety"),
            T(
              "يتأثر الوصف بالإضاءة والشبكة ودقة النموذج. قد يفوّت عائقًا أو يخطئ في جهته. لا يحلّ محل العصا البيضاء أو التدريب على التنقّل.",
              "Lighting, network and model errors can cause missed obstacles or wrong directions. The app does not replace a white cane or mobility training.",
            ),
          ],
          [
            "lock-keyhole",
            T("خصوصية الشاشة", "Screen privacy"),
            T(
              "مشاركة الشاشة تحتاج موافقة لكل جلسة. قد تحتوي اللقطة المرسلة للتحليل السحابي على رسائل خاصة؛ يجب تجنّب شاشات الدفع وكلمات المرور.",
              "Each screen session requires consent. Images sent for cloud analysis may contain private messages. Avoid passwords and payment screens.",
            ),
          ],
          [
            "mic",
            T("صلاحيات محدودة", "Limited permissions"),
            T(
              "جلسة الميكروفون خارج التطبيق محدودة بعشر دقائق. اسم النداء لا يثبت هوية المتحدث. إرسال واتساب يعتمد على توافق واجهته وخدمة إمكانية الوصول.",
              "Background listening lasts up to ten minutes. A wake name is not identity verification. WhatsApp actions depend on its UI and accessibility support.",
            ),
          ],
        ]) +
        `<div class="row">${listen("scene_slow", T("اسمع تنبيه بطء الاتصال", "Hear the slow connection cue"))}</div>`
      );
    case 14:
      return split(
        heading(
          T(
            "كيف نجعل الوصف <em>أكثر فائدة؟</em>",
            "How can descriptions <em>help more?</em>",
          ),
          T(
            "الخطوة القادمة هي قياس التأخير على هواتف حقيقية، ثم دراسة وضوح الوصف وعدد التنبيهات المضللة في بيئة آمنة.",
            "Next, measure latency on physical phones and study clarity and misleading alerts in a controlled setting.",
          ),
          box(
            T("قبل أي تجربة مع مشاركين", "Before any study with participants"),
            T(
              "نراجع متطلبات المسابقة ونحصل أولًا على الموافقات الأخلاقية المطلوبة والموافقة المستنيرة.",
              "Review fair requirements and obtain required ethics approvals and informed consent first.",
            ),
          ) +
            `<div class="tabs">${button("questions", icon("message-circle") + T("أسئلة اللجنة", "Judge Q&A"), "primary")}${refsButton()}${button("home", icon("rotate-ccw") + T("إعادة العرض", "Replay"), "chip")}</div>`,
        ),
        `<div class="end-mark" aria-hidden="true">${document.querySelector(".brand svg").outerHTML}</div>`,
      );
  }
}
function tools() {
  $("tools").innerHTML =
    button(
      "guide",
      icon("sticky-note") +
        `<span>${T("دليل التقديم", "Presenter guide")}</span>`,
      "tool guide",
      T("دليل التقديم", "Presenter guide"),
    ) +
    button(
      "lang",
      icon("globe") + T("EN", "عربي"),
      "tool",
      T("English", "العربية"),
    ) +
    button(
      "full",
      icon(document.fullscreenElement ? "minimize" : "maximize"),
      "round",
      document.fullscreenElement
        ? T("خروج من ملء الشاشة", "Exit fullscreen")
        : T("ملء الشاشة", "Fullscreen"),
    );
}
function render() {
  document.documentElement.lang = en ? "en" : "ar";
  document.documentElement.dir = en ? "ltr" : "rtl";
  deck.classList.toggle("cover", !current);
  tools();
  const title = T(...titles[current]),
    prev = T("الشريحة السابقة", "Previous slide"),
    next = T("الشريحة التالية", "Next slide");
  $("controls").innerHTML =
    `<div class="arrows">${button("next", nextIcon(), "round", next, current === total - 1 ? "disabled" : "")}${button("prev", icon(en ? "arrow-left" : "arrow-right"), "round", prev, current === 0 ? "disabled" : "")}</div><div class="count"><strong>${two(current + 1)}</strong> / ${two(total)}</div><div class="rail">${titles.map((t, i) => button("go:" + i, "", i < current ? "past" : "", `${two(i + 1)} · ${T(...t)}`, i === current ? 'aria-current="step"' : "")).join("")}</div>` +
    button(
      "list",
      `<span>${T("كل الشرائح", "All slides")}</span>${icon("layout-grid")}`,
      "gridBtn",
      T("كل الشرائح", "All slides"),
    );
  const content = $("slide");
  deck.dataset.page = current;
  content.setAttribute("aria-label", title);
  content.innerHTML = slideContent();
  $("viewport").scrollTop = 0;
  if (!matchMedia("(prefers-reduced-motion: reduce)").matches)
    content.animate(
      [
        { opacity: 0.1, transform: "translateY(7px)" },
        { opacity: 1, transform: "none" },
      ],
      { duration: 330, easing: "ease-out" },
    );
  $("announce").textContent = `${current + 1} / ${total} · ${title}`;
  document.title = "Baseer · " + title + " | ISEF";
}
function move(index) {
  if (index < 0 || index >= total) return;
  if (dialog.open) dialog.close();
  stop();
  current = index;
  conversation = 0;
  try {
    history.replaceState(null, "", "#" + (index + 1));
  } catch {}
  render();
  $("slide").focus({ preventScroll: true });
}
function modal(title, body, cls = "") {
  dialog.className = cls;
  dialog.innerHTML =
    `<div class="row top"><h2 id="dialogTitle">${title}</h2>${button("close", icon("x"), "round", T("إغلاق", "Close"))}</div>` +
    body;
  dialog.setAttribute("aria-labelledby", "dialogTitle");
  if (!dialog.open) dialog.showModal();
  dialog.scrollTop = 0;
}
function list() {
  modal(
    T("فهرس العرض", "Presentation outline"),
    `<div class="chapters">${titles.map((a, i) => button("go:" + i, `<bdi>${two(i + 1)}</bdi>${T(...a)}`, i === current ? "active" : "")).join("")}</div>${button("questions", icon("message-circle") + T("أسئلة اللجنة", "Judge Q&A"), "sources")} &nbsp; ${button("refs", icon("book-marked") + T("المراجع والبيانات", "Sources & data"), "sources")}<p class="note">${T("الأسهم للتنقّل · M للفهرس · F لملء الشاشة · Esc للإغلاق", "Arrows to navigate · M for menu · F for fullscreen · Esc to close")}</p>`,
  );
}
function references() {
  const info = [
    [
      T("مقارنة مطابقة العبارات", "Clip routing comparison"),
      T(
        "تشغيل 49225302693 قارن دالة SceneClips في الإصدارين 1.3.1 و1.4.0 على أربع صيغ محددة سلفًا. ملفات التجربة:",
        "Run 49225302693 compared SceneClips in 1.3.1 and 1.4.0 on four fixed templates. Study files:",
      ) + " <bdi>presentation/study/compare.dart · results.csv</bdi>",
    ],
    [
      T("التقنيات المستخدمة", "Implementation sources"),
      "<bdi>scribe_me_app/pubspec.yaml · vision_service.dart · injector.dart · baseer-api/api/[route].js · baseer-api/schema.sql</bdi>",
    ],
    [
      "Baseer 1.4.0 · 58e2733",
      T(
        "المصدر: مستودع المشروع، إصدار أندرويد. ملفات التصميم:",
        "Source: Android project repository. Implementation files:",
      ) +
        " <bdi>live_assist_cubit.dart · scene_clips.dart · tts_service.dart · phone_assistant.dart · ScreenCaptureService.kt</bdi>",
    ],
    [
      T("سجل التحقق", "Verification record"),
      T(
        "تشغيل GitHub Actions رقم 49225201411، مهمة checks: نجح 298 وتخطّى 9. مهمة emulator: تثبيت وفتح على Android 15 فقط. محاكاة أوامر واتساب لا تثبت التسليم الفعلي.",
        "GitHub Actions run 49225201411, checks: 298 passed, 9 skipped. Emulator: Android 15 installation and launch only. Mocked WhatsApp tests do not demonstrate delivery.",
      ),
    ],
    [
      T("ملفات الصوت", "Audio inventory"),
      T(
        "المجلد assets/audio في التطبيق: 500 ملف MP3 بحجم 6,039,098 بايت. 120 اسمًا و360 تركيبًا بالاتجاه و20 رسالة. التسجيلات مولّدة بالذكاء الاصطناعي. عينة الغلاف توضيحية، وأصوات تجربة الغرفة من الحزمة.",
        "App assets/audio: 500 MP3s, 6,039,098 bytes. 120 nouns, 360 directional combinations, 20 prompts. AI-generated speech. The opening sample is illustrative; the room demo uses bundled clips.",
      ),
    ],
    [
      T("الصور والتصميم", "Visual credits"),
      T(
        "واجهات التطبيق مرسومة من كود Flutter في بيئة اختبار باللغة العربية. صور الغلاف والعصا والغرفة مولّدة بالذكاء الاصطناعي؛ لا تمثّل مشاركين في دراسة. استُخدمت مساعدة الذكاء الاصطناعي في تطوير الكود وإعداد العرض.",
        "Arabic UI rendered from Flutter widgets in a test environment. Cover, cane and room images are AI-generated illustrations, not research participants. AI assistance was used in software development and presentation preparation.",
      ) + " <bdi>Lucide · Cairo · Manrope · Space Grotesk</bdi>",
    ],
    [
      T("حالة العرض", "Presentation status"),
      T(
        "عرض تعريفي مُعدّ للمسابقة، وليس اعتمادًا رسميًا من ISEF. خطة قياس الزمن لم تُنفّذ بعد. لا يتضمن العرض نتائج تجربة بشرية.",
        "An engineering presentation prepared for the fair, not an official ISEF endorsement. Latency testing is proposed. No human-participant results are presented.",
      ),
    ],
  ];
  modal(
    T("المراجع والبيانات", "Sources & data"),
    info
      .map(([a, b]) => `<article><h3>${a}</h3><p>${b}</p></article>`)
      .join("") +
      button(
        "list",
        icon("layout-grid") + T("فهرس العرض", "Outline"),
        "sources",
      ),
  );
}
function stop() {
  activeAudio = "";
  audio.pause();
  $("player").hidden = true;
  document.querySelectorAll(".audio.playing").forEach((el) => {
    el.classList.remove("playing");
    el.setAttribute("aria-pressed", "false");
  });
}
function play(id) {
  const same = activeAudio === id;
  stop();
  if (same) return;
  activeAudio = id;
  audio.src = src(id + ".mp3");
  const el = document.querySelector(`[data-action="audio:${id}"]`);
  if (el) {
    el.classList.add("playing");
    el.setAttribute("aria-pressed", "true");
  }
  const box = $("player");
  box.innerHTML = `<div class="playerText"><small>${T("عينة صوتية · بالمصري", "Egyptian Arabic sample")}</small><p>${T(...samples[id])}</p></div><div class="playing">${wave()}</div>${button("stop", icon("pause"), "round", T("إيقاف الصوت", "Stop audio"))}`;
  box.hidden = false;
  audio.play().catch(() => {
    if (activeAudio !== id) return;
    stop();
    modal(
      T("تعذّر تشغيل الصوت", "Playback unavailable"),
      `<p>${T(...samples[id])}</p>`,
    );
  });
}
audio.addEventListener("ended", stop);
async function fullscreen() {
  try {
    if (document.fullscreenElement) await document.exitFullscreen();
    else await document.documentElement.requestFullscreen();
  } catch {
    modal(
      T("ملء الشاشة", "Fullscreen"),
      `<p>${T("المتصفح لا يسمح بملء الشاشة هنا. افتح ملف العرض في نافذة مستقلة، أو استخدم F11 على الكمبيوتر.", "This view does not allow fullscreen. Open the presentation in its own browser window or press F11 on desktop.")}</p>`,
    );
  }
}
document.addEventListener("fullscreenchange", tools);
function changePanel(action) {
  const y = $("viewport").scrollTop;
  $("slide").innerHTML = slideContent();
  $("viewport").scrollTop = y;
  const target = document.querySelector(`[data-action="${action}"]`);
  if (target) target.focus({ preventScroll: true });
}
document.addEventListener("click", (e) => {
  const el = e.target.closest("button");
  if (!el || el.disabled) return;
  const [act, num] = el.dataset.action.split(":");
  switch (act) {
    case "questions":
      stop();
      questions();
      break;
    case "guide":
      stop();
      judgeNotes();
      break;
    case "group":
      group = +num;
      changePanel(el.dataset.action);
      break;
    case "layer":
      layer = +num;
      changePanel(el.dataset.action);
      break;
    case "trial":
      trial = +num;
      changePanel(el.dataset.action);
      break;
    case "next":
      move(current + 1);
      break;
    case "prev":
      move(current - 1);
      break;
    case "home":
      move(0);
      break;
    case "go":
      move(+num);
      break;
    case "lang":
      stop();
      en = !en;
      render();
      break;
    case "full":
      fullscreen();
      break;
    case "list":
      stop();
      list();
      break;
    case "close":
      dialog.close();
      break;
    case "refs":
      stop();
      references();
      break;
    case "tab":
      tab = +num;
      changePanel(el.dataset.action);
      break;
    case "zoom": {
      const [file, title] = gallery()[tab];
      modal(
        title,
        `<img src="${src(file + ".webp")}" alt="${title}">`,
        "image",
      );
      break;
    }
    case "point":
      stop();
      point = +num;
      changePanel(el.dataset.action);
      play(spots[point][0]);
      break;
    case "audio":
      play(num);
      break;
    case "stop":
      stop();
      break;
    case "confirm":
    case "cancel":
    case "restart":
      conversation = act === "restart" ? 0 : act === "confirm" ? 1 : 2;
      changePanel(conversation ? "restart" : "confirm");
      break;
  }
});
dialog.addEventListener("click", (e) => {
  if (e.target !== dialog) return;
  const r = dialog.getBoundingClientRect();
  if (
    e.clientX < r.left ||
    e.clientX > r.right ||
    e.clientY < r.top ||
    e.clientY > r.bottom
  )
    dialog.close();
});
document.addEventListener("keydown", (e) => {
  if (e.target.matches("input")) return;
  if (e.altKey || e.ctrlKey || e.metaKey || dialog.open) return;
  switch (e.key) {
    case "ArrowLeft":
      move(current + (en ? -1 : 1));
      break;
    case "ArrowRight":
      move(current + (en ? 1 : -1));
      break;
    case "PageDown":
      move(current + 1);
      break;
    case "PageUp":
      move(current - 1);
      break;
    case "Home":
      move(0);
      break;
    case "End":
      move(total - 1);
      break;
    case " ":
      if (e.target.closest("button")) return;
      move(current + 1);
      break;
    case "Escape":
      stop();
      break;
    case "f":
    case "F":
      fullscreen();
      break;
    case "m":
    case "M":
      stop();
      list();
      break;
    default:
      return;
  }
  e.preventDefault();
});
let touch = null;
$("viewport").addEventListener(
  "touchstart",
  (e) => {
    touch =
      !e.target.matches("input") && e.touches.length === 1
        ? e.touches[0]
        : null;
  },
  { passive: true },
);
$("viewport").addEventListener(
  "touchend",
  (e) => {
    if (!touch) return;
    const dx = e.changedTouches[0].clientX - touch.clientX,
      dy = e.changedTouches[0].clientY - touch.clientY;
    touch = null;
    if (Math.abs(dx) > 60 && Math.abs(dx) > Math.abs(dy) * 1.7)
      move(current + Math.sign(dx) * (en ? -1 : 1));
  },
  { passive: true },
);
window.addEventListener("hashchange", () =>
  move((Number(location.hash.slice(1)) || 1) - 1),
);
document.addEventListener("visibilitychange", () => {
  if (document.hidden) stop();
});
render();
