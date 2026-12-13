const test = require("node:test");
const assert = require("node:assert/strict");
const handler = require("./api/[route]");
const token = "test.user.signature";
let upstream,
  charges = [],
  allowed = true;
global.fetch = async (url, options) => {
  if (url.endsWith("/rest/v1/rpc/baseer_account")) {
    if (options.headers.Authorization !== "Bearer " + token)
      return new Response("", { status: 401 });
    const { meter } = JSON.parse(options.body);
    if (!meter) return Response.json({ id: "test" });
    charges.push(meter);
    return Response.json({ allowed });
  }
  return upstream(url, options);
};
const env = process.env;
for (const key of [
  "SUPABASE_PUBLISHABLE_KEY",
  "HAMSA_VOICE_ID",
  "VISION_API_KEY_FAILOVER",
  "VISION_API_KEY_FAILOVER2",
  "VISION_API_KEY_FAILOVER3",
  "GEMINI_API_KEY",
  "VISION_API_KEY",
  "AZURE_SPEECH_KEY",
  "HAMSA_API_KEY",
])
  delete env[key];
async function run(route, body, auth = token) {
  const res = {
    code: 200,
    headers: {},
    setHeader(k, v) {
      this.headers[k] = v;
    },
    status(n) {
      this.code = n;
      return this;
    },
    json(v) {
      this.value = v;
    },
    end(v) {
      this.value = v;
    },
  };
  await handler(
    {
      method: body ? "POST" : "GET",
      query: { route },
      headers: { authorization: "Bearer " + auth },
      body,
    },
    res,
  );
  assert.match(res.headers["Cache-Control"], /no-store/);
  return res;
}
const speech = {
  text: "أهلا <test>",
  voice: "ar-EG-ShakirNeural",
  rate: "0%",
  pitch: "0%",
  sentence_pause: "150ms",
};
test("health is public, all other routes fail closed", async () => {
  assert.equal((await run("health")).code, 200);
  assert.equal((await run("health")).value.speechRevision, 3);
  assert.equal((await run("tts", speech)).code, 503);
  env.SUPABASE_PUBLISHABLE_KEY = "test";
  assert.equal((await run("status", null, "bad.jwt.signature")).code, 401);
  assert.equal((await run("status", null, "y".repeat(40))).code, 401);
  assert.deepEqual((await run("status")).value, {
    gemini: false,
    nvidia: false,
    tts: false,
  });
  assert.equal((await run("tts", speech)).code, 503);
});
test("validation rejects arbitrary URLs, long speech and markup options", async () => {
  assert.equal(
    (
      await run("nvidia", {
        messages: [
          {
            content: [
              { text: "x" },
              { image_url: { url: "https://example.invalid" } },
            ],
          },
        ],
        max_tokens: 123,
      })
    ).code,
    400,
  );
  assert.equal(
    (await run("tts", { ...speech, text: "x".repeat(321) })).code,
    400,
  );
  assert.equal((await run("tts", { ...speech, voice: "<invalid>" })).code, 400);
});
test("speech falls back to escaped Azure SSML on invalid primary audio", async () => {
  Object.assign(env, {
    HAMSA_API_KEY: "fake",
    AZURE_SPEECH_REGION: "westeurope",
    AZURE_SPEECH_KEY: "fake",
  });
  upstream = async (url, opt) => {
    if (url.includes("hamsa")) return new Response("invalid");
    assert.match(opt.body, /&lt;test&gt;/);
    return new Response("ID3" + "x".repeat(50));
  };
  assert.equal((await run("tts", speech)).headers["X-TTS-Engine"], "azure");
});
test("only server credentials, fixed provider destinations and whitelisted fields forwarded", async () => {
  env.GEMINI_API_KEY = env.VISION_API_KEY = "fake";
  upstream = async (url, opt) => {
    assert.ok(
      [
        "generativelanguage.googleapis.com",
        "integrate.api.nvidia.com",
      ].includes(new URL(url).host),
    );
    assert.ok(!opt.body.includes("tools"));
    assert.ok(!JSON.stringify(opt.headers).includes(token));
    return Response.json({ ok: true });
  };
  assert.equal(
    (
      await run("gemini", {
        contents: [
          { parts: [{ text: "اهلا" }, { inline_data: { data: "/9j/AA==" } }] },
        ],
        generationConfig: { maxOutputTokens: 20 },
        tools: ["x"],
      })
    ).code,
    200,
  );
  assert.equal(
    (await run("nvidia", { messages: [{ content: "اهلا" }], max_tokens: 20 }))
      .code,
    200,
  );
});
test("one use constrained audio token without key leakage", async () => {
  let config;
  upstream = async (url, opt) => {
    config = JSON.parse(opt.body);
    return Response.json({ name: "auth_tokens/test" });
  };
  const reply = await run("live", { model: "ignored" });
  assert.equal(reply.code, 200);
  assert.equal(config.uses, 1);
  assert.deepEqual(config.bidiGenerateContentSetup, reply.value.setup);
  assert.deepEqual(reply.value.setup.generationConfig.responseModalities, [
    "AUDIO",
  ]);
  assert.ok(!JSON.stringify(reply.value).includes("fake"));
});
test("voice id resolves to a speaker name, not a raw identifier", async () => {
  env.HAMSA_VOICE_ID = "fixture";
  let speaker;
  upstream = async (url, opt) => {
    if (url.includes("voices"))
      return Response.json({
        data: [{ id: "fixture", name: "Example", tags: ["male"] }],
      });
    speaker = JSON.parse(opt.body).speaker;
    return new Response("RIFF0000WAVE" + "x".repeat(50));
  };
  const reply = await run("tts", speech);
  assert.equal(speaker, "Example");
  assert.equal(reply.headers["X-TTS-Engine"], "hamsa");
});
test("expired NVIDIA key falls back, quota does not", async () => {
  env.VISION_API_KEY_FAILOVER = "backup";
  let calls = 0;
  upstream = async () =>
    ++calls === 1
      ? new Response("", { status: 401 })
      : Response.json({ ok: true });
  const data = { messages: [{ content: "سؤال" }], max_tokens: 20 };
  assert.equal((await run("nvidia", data)).code, 200);
  assert.equal(calls, 2);
  upstream = async () => {
    calls++;
    return new Response("", { status: 429 });
  };
  assert.equal((await run("nvidia", data)).code, 429);
  assert.equal(calls, 3);
});
test("one charge per validated logical call, including provider retries", () => {
  assert.deepEqual(charges, [
    "speech",
    "vision",
    "vision",
    "live",
    "speech",
    "vision",
    "vision",
  ]);
});
test("exhaustion and database outage both block upstream calls", async () => {
  let calls = 0;
  upstream = async () => {
    calls++;
    return Response.json({});
  };
  allowed = false;
  assert.equal((await run("tts", speech)).code, 429);
  delete env.SUPABASE_PUBLISHABLE_KEY;
  assert.equal((await run("live", {})).code, 503);
  assert.equal(calls, 0);
});
