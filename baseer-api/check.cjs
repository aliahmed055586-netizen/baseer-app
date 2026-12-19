// Opt-in integration check for a private Vercel build. No provider responses,
// keys, or audio are written to logs or to the deployment. Exercise the real
// gateway handler in-process with an isolated, throwaway test session.
const { createHash, randomBytes } = require("node:crypto");
const assert = require("node:assert/strict");
const handler = require(process.cwd() + "/api/[route].js");
const credential = randomBytes(32).toString("hex");
process.env.BASEER_ACCESS_SHA256 = createHash("sha256")
  .update(credential)
  .digest("hex");
let statuses = [],
  engine = "";
const send = global.fetch;
global.fetch = async (url, options) => {
  const label = new URL(url).pathname.endsWith("/voices")
    ? "catalog"
    : "provider";
  try {
    const response = await send(url, options);
    statuses.push(label + ":" + response.status);
    if (label === "catalog" && response.ok) {
      const list = (await response.clone().json()).data;
      statuses.push(
        list?.some((v) => v.id === process.env.HAMSA_VOICE_ID)
          ? "voice-listed"
          : "voice-unverified",
      );
    }
    return response;
  } catch (error) {
    statuses.push(
      label + ":" + (error.name === "TimeoutError" ? "timeout" : "network"),
    );
    throw error;
  }
};
async function request(route, body) {
  const res = {
    code: 200,
    setHeader(name, value) {
      if (name === "X-TTS-Engine") engine = value;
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
      method: "POST",
      query: { route },
      body,
      headers: { authorization: "Bearer " + credential },
    },
    res,
  );
  statuses.push("handler:" + res.code);
  assert.equal(res.code, 200);
  return res.value;
}
const image =
  "/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwSExIQEw8QEBD/2wBDAQMDAwQDBAgEBAgQCwkLEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBD/wAARCACAAIADAREAAhEBAxEB/8QAFQABAQAAAAAAAAAAAAAAAAAAAAj/xAAUEAEAAAAAAAAAAAAAAAAAAAAA/8QAFgEBAQEAAAAAAAAAAAAAAAAAAAcJ/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AnRDGqYAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAD//Z";
const checks = {
  tts: async () => {
    const bytes = await request("tts", {
      text: "أهلا بيك، أنا بصير. ده اختبار للصوت المصري.",
      voice: "ar-EG-ShakirNeural",
      rate: "0%",
      pitch: "0%",
      sentence_pause: "150ms",
    });
    assert.ok(
      bytes.length > 44 &&
        (bytes.toString("ascii", 8, 12) === "WAVE" ||
          bytes[0] === 255 ||
          bytes.toString("ascii", 0, 3) === "ID3"),
    );
    assert.equal(engine, "hamsa");
    assert.equal(bytes.toString("ascii", 0, 4), "RIFF");
    const pos = bytes.indexOf("data");
    assert.ok(
      pos >= 36 &&
        bytes.length > pos + 8 &&
        bytes.subarray(pos + 8).some((b) => b !== 0),
    );
  },
  gemini: async () => {
    const data = await request("gemini", {
      contents: [
        {
          parts: [
            { text: "ما لون الصورة؟ أجب بكلمة واحدة." },
            { inline_data: { mime_type: "image/jpeg", data: image } },
          ],
        },
      ],
      generationConfig: { maxOutputTokens: 120 },
    });
    const reply =
      data.candidates?.[0]?.content?.parts?.find((p) => p.text)?.text || "";

    assert.match(reply, /أحمر|احمر|حمراء|red/i);
  },
  nvidia: async () => {
    const result = await request("nvidia", {
      messages: [
        {
          role: "user",
          content: [
            { type: "text", text: "ما لون الصورة؟ أجب بكلمة واحدة." },
            {
              type: "image_url",
              image_url: { url: "data:image/jpeg;base64," + image },
            },
          ],
        },
      ],
      max_tokens: 1500,
    });
    assert.match(
      result.choices?.[0]?.message?.content || "",
      /أحمر|احمر|حمراء|red/i,
    );
  },
  live: async () => {
    const data = await request("live", {});
    assert.match(data.name, /^auth_tokens\//);
    if (typeof WebSocket === "undefined") throw Error("Node 22 required");
    const dest = new URL(
      "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1alpha.GenerativeService.BidiGenerateContentConstrained",
    );
    dest.searchParams.set("access_token", data.name);
    const ws = new WebSocket(dest);
    ws.binaryType = "arraybuffer";
    try {
      await new Promise((resolve, reject) => {
        const timeout = setTimeout(reject, 15000);
        ws.onopen = () => ws.send(JSON.stringify({ setup: data.setup }));
        ws.onclose = ws.onerror = () => {
          clearTimeout(timeout);
          reject();
        };
        ws.onmessage = ({ data }) => {
          try {
            const message = JSON.parse(
              typeof data === "string" ? data : new TextDecoder().decode(data),
            );
            if (message.setupComplete) {
              clearTimeout(timeout);
              resolve();
            }
            if (message.error) {
              clearTimeout(timeout);
              reject();
            }
          } catch {
            clearTimeout(timeout);
            reject();
          }
        };
      });
    } finally {
      ws.close();
    }
  },
};
async function run() {
  for (const [name, check] of Object.entries(checks)) {
    const t = performance.now();
    statuses = [];
    engine = "";
    let ok = false;
    try {
      await check();
      ok = true;
    } catch {}
    console.log(
      "BASEER_CHECK",
      name,
      ok ? "PASS" : "FAIL",
      Math.round(performance.now() - t) + "ms",
      statuses.join(","),
    );
    if (!ok) process.exitCode = 1;
  }
}
run().catch(() => {
  console.log("BASEER_CHECK aborted");
  process.exitCode = 1;
});
