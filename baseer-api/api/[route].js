// No service role or provider credentials in the client. PostgREST verifies
// the JWT, and resolves the owner and plan inside a single atomic RPC.
async function authorize(bearer, meter) {
  if (!process.env.SUPABASE_PUBLISHABLE_KEY) return 503;
  try {
    const response = await fetch(
      "https://wemtxyhftgdcpdnikxkg.supabase.co/rest/v1/rpc/baseer_account",
      {
        method: "POST",
        redirect: "error",
        signal: AbortSignal.timeout(5000),
        headers: {
          "Content-Type": "application/json",
          apikey: process.env.SUPABASE_PUBLISHABLE_KEY,
          Authorization: bearer,
        },
        body: JSON.stringify({ meter }),
      },
    );
    if (!response.ok) return [401, 403].includes(response.status) ? 401 : 503;
    const data = await response.json();
    if (meter === null) return data?.id ? 200 : 401;
    return data?.allowed === true ? 200 : data?.allowed === false ? 429 : 503;
  } catch {
    return 503;
  }
}
module.exports = async (req, res) => {
  const e = process.env,
    r = req.query.route;
  res.setHeader("Cache-Control", "private, no-store");
  const fail = (n) => res.status(n).json({ error: n });
  if (r === "health" && req.method === "GET")
    return res.json({ service: "baseer-api", version: 2, speechRevision: 3 });
  const bearer = req.headers.authorization;
  if (
    typeof bearer !== "string" ||
    bearer.length > 8192 ||
    !/^Bearer [\w-]+\.[\w-]+\.[\w-]+$/.test(bearer)
  )
    return fail(401);
  const azure =
    e.AZURE_SPEECH_KEY && /^[a-z0-9]+$/.test(e.AZURE_SPEECH_REGION || "");
  if (r === "status" && req.method === "GET") {
    const status = await authorize(bearer, null);
    if (status !== 200) return fail(status);
    return res.json({
      gemini: !!e.GEMINI_API_KEY,
      nvidia: !!e.VISION_API_KEY,
      tts: !!(azure || e.HAMSA_API_KEY),
    });
  }
  if (!["tts", "gemini", "nvidia", "live"].includes(r)) return fail(404);
  if (req.method !== "POST") return fail(405);
  const p = req.body;
  if (!p || typeof p !== "object" || Array.isArray(p)) return fail(400);
  const now = Date.now();
  const post = (url, headers, data, ms) =>
    fetch(url, {
      method: "POST",
      redirect: "error",
      signal: AbortSignal.timeout(ms),
      headers: { "Content-Type": "application/json", ...headers },
      body: typeof data === "string" ? data : JSON.stringify(data),
    });
  const audio = (data, type, engine) => {
    res.setHeader("Content-Type", type);
    res.setHeader("X-TTS-Engine", engine);
    return res.end(data);
  };
  try {
    if (r === "live") {
      if (!e.GEMINI_API_KEY) return fail(503);
      const status = await authorize(bearer, "live");
      if (status !== 200) return fail(status);
      // Only allow a single audio session with server-selected constraints.
      const model =
        "models/" + (e.GEMINI_LIVE_MODEL || "gemini-3.1-flash-live-preview");
      const setup = {
        model,
        generationConfig: { responseModalities: ["AUDIO"] },
        systemInstruction: {
          parts: [
            {
              text: "اتكلم بالمصري ببساطة وباختصار. أنت بصير، مساعد صوتي فقط. مفيش كاميرا في المكالمة. ما توصفش مشهد ولا تقول إن الطريق آمن ولا تدّعي تنفيذ أوامر في التطبيق. لو المستخدم طلب توقف اسكت.",
            },
          ],
        },
      };
      const response = await post(
        "https://generativelanguage.googleapis.com/v1alpha/auth_tokens",
        { "x-goog-api-key": e.GEMINI_API_KEY },
        {
          uses: 1,
          expireTime: new Date(now + 600000).toISOString(),
          newSessionExpireTime: new Date(now + 60000).toISOString(),
          bidiGenerateContentSetup: setup,
        },
        8000,
      );
      if (!response.ok) return fail(response.status === 429 ? 429 : 502);
      const { name } = await response.json();
      if (typeof name !== "string" || !name.startsWith("auth_tokens/"))
        return fail(502);
      return res.json({ name, setup });
    }
    if (r === "tts") {
      const { text, voice, rate, pitch, sentence_pause: pause } = p;
      if (
        typeof text !== "string" ||
        !text.trim() ||
        text.length > 320 ||
        !["ar-EG-ShakirNeural", "ar-EG-SalmaNeural"].includes(voice) ||
        !["-12%", "0%", "+18%"].includes(rate) ||
        pitch !== "0%" ||
        !["150ms", "320ms"].includes(pause)
      )
        return fail(400);
      if (!azure && !e.HAMSA_API_KEY) return fail(503);
      const status = await authorize(bearer, "speech");
      if (status !== 200) return fail(status);
      if (e.HAMSA_API_KEY)
        try {
          const h = await post(
            "https://api.tryhamsa.com/v1/realtime/tts",
            { Authorization: "Token " + e.HAMSA_API_KEY },
            {
              text,
              speaker: await speakerFor(e, voice),
              dialect: "egy",
              languageId: "ar",
            },
            6500,
          );
          if (h.ok) {
            const d = Buffer.from(await h.arrayBuffer());
            if (
              d.length > 44 &&
              d.toString("ascii", 0, 4) === "RIFF" &&
              d.toString("ascii", 8, 12) === "WAVE"
            )
              return audio(d, "audio/wav", "hamsa");
          }
        } catch {}
      if (!azure) return fail(e.HAMSA_API_KEY ? 502 : 503);
      const safe = text
        .replaceAll("&", "&amp;")
        .replaceAll("<", "&lt;")
        .replaceAll(">", "&gt;")
        .replace(/([.!؟?])\s+/g, `$1<break time="${pause}"/>`);
      const z = await post(
        `https://${e.AZURE_SPEECH_REGION}.tts.speech.microsoft.com/cognitiveservices/v1`,
        {
          "Content-Type": "application/ssml+xml",
          "Ocp-Apim-Subscription-Key": e.AZURE_SPEECH_KEY,
          "X-Microsoft-OutputFormat": "audio-24khz-48kbitrate-mono-mp3",
          "User-Agent": "Baseer",
        },
        `<speak version="1.0" xmlns="http://www.w3.org/2001/10/synthesis" xml:lang="ar-EG"><voice name="${voice}"><prosody rate="${rate}">${safe}</prosody></voice></speak>`,
        2400,
      );
      if (!z.ok) return fail(502);
      const d = Buffer.from(await z.arrayBuffer());
      if (
        d.length < 45 ||
        !(d[0] === 255 || d.toString("ascii", 0, 3) === "ID3")
      )
        return fail(502);
      return audio(d, "audio/mpeg", "azure");
    }
    const g = r === "gemini",
      c = g ? p.contents?.[0]?.parts : p.messages?.[0]?.content;
    const text = !g && typeof c === "string" ? c : c?.[0]?.text;
    const img = g ? c?.[1]?.inline_data?.data : c?.[1]?.image_url?.url;
    const n = g ? p.generationConfig?.maxOutputTokens : p.max_tokens;
    if (
      typeof text !== "string" ||
      !text.trim() ||
      text.length > 50000 ||
      !Number.isInteger(n) ||
      n < 1 ||
      n > 8192
    )
      return fail(400);
    if (
      (img !== undefined || (Array.isArray(c) && c.length > 1)) &&
      (typeof img !== "string" ||
        img.length > 3900000 ||
        !(
          g
            ? /^\/9j\/[A-Za-z0-9+/=]+$/
            : /^data:image\/jpeg;base64,\/9j\/[A-Za-z0-9+/=]+$/
        ).test(img))
    )
      return fail(400);
    if (!(g ? e.GEMINI_API_KEY : e.VISION_API_KEY)) return fail(503);
    const status = await authorize(bearer, "vision");
    if (status !== 200) return fail(status);
    const result = g
      ? await post(
          "https://generativelanguage.googleapis.com/v1beta/models/" +
            encodeURIComponent(e.GEMINI_MODEL || "gemini-flash-lite-latest") +
            ":generateContent",
          { "x-goog-api-key": e.GEMINI_API_KEY },
          {
            contents: [
              {
                parts: img
                  ? [
                      { text },
                      { inline_data: { mime_type: "image/jpeg", data: img } },
                    ]
                  : [{ text }],
              },
            ],
            generationConfig: { temperature: 0.2, maxOutputTokens: n },
          },
          30000,
        )
      : await nvidia(e, post, {
          model: e.VISION_MODEL || "nvidia/nemotron-3.5-super-vl-120b-a12b",
          temperature: 0.2,
          max_tokens: n,
          messages: [
            {
              role: "user",
              content: img
                ? [
                    { type: "text", text },
                    { type: "image_url", image_url: { url: img } },
                  ]
                : text,
            },
          ],
        });
    if (!result.ok) return fail(result.status === 429 ? 429 : 502);
    return res.json(await result.json());
  } catch {
    return fail(502);
  }
};

// The realtime API expects a speaker name, not the job API's UUID. Resolve
// against the account's catalogue, never send an unknown ID as a speaker.
let cachedVoice;
async function speakerFor(e, voice) {
  const fallback = voice.includes("Shakir") ? "Samir" : "Mariam";
  if (!e.HAMSA_VOICE_ID) return fallback;
  if (
    !cachedVoice ||
    cachedVoice.until < Date.now() ||
    cachedVoice.id !== e.HAMSA_VOICE_ID
  ) {
    let selected;
    try {
      const result = await fetch(
        "https://api.tryhamsa.com/v1/tts/voices?take=100",
        {
          headers: { Authorization: "Token " + e.HAMSA_API_KEY },
          redirect: "error",
          signal: AbortSignal.timeout(700),
        },
      );
      if (result.ok)
        selected = (await result.json()).data.find(
          (v) => v.id === e.HAMSA_VOICE_ID,
        );
    } catch {}
    cachedVoice = {
      id: e.HAMSA_VOICE_ID,
      until: Date.now() + (selected ? 600000 : 30000),
      selected,
    };
  }
  const v = cachedVoice.selected;
  if (!v || typeof v.name !== "string" || !v.name.trim()) return fallback;
  const tags = Array.isArray(v.tags)
    ? v.tags.map((x) => String(x).toLowerCase())
    : [];
  const female =
    tags.includes("female") ||
    v.gender?.toLowerCase?.() === "female" ||
    v.name === "Mariam";
  return female === (fallback === "Mariam") ? v.name : fallback;
}
async function nvidia(e, post, payload) {
  const keys = new Set(
    [
      e.VISION_API_KEY,
      e.VISION_API_KEY_FAILOVER,
      e.VISION_API_KEY_FAILOVER2,
      e.VISION_API_KEY_FAILOVER3,
    ].filter(Boolean),
  );
  let response;
  for (const key of keys) {
    response = await post(
      "https://integrate.api.nvidia.com/v1/chat/completions",
      { Authorization: "Bearer " + key },
      payload,
      30000,
    );
    // Do not retry quota, permission or rate-limit failures across credentials.
    if (response.status !== 401) break;
    await response.body?.cancel();
  }
  return response;
}
