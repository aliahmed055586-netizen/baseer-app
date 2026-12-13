// Opt-in provider checks: one synthetic image sent to two providers, one spoken phrase, Live handshake.
import { readFileSync, writeFileSync } from "node:fs";
import assert from "node:assert/strict";
// Read the private pilot token via stdin only. Never print credentials or response bodies.
const root = "https://baseer-api-ali-2986.vercel.app/api/";
const token = readFileSync(0, "utf8").trim();
if (!/^[A-Za-z0-9_-]{32,128}$/.test(token)) {
  console.error("Invalid access code format");
  process.exit(1);
}
const options = { redirect: "error" };
const health = await fetch(root + "health", options);
assert.equal((await health.json()).service, "baseer-api");
assert.equal((await fetch(root + "status", options)).status, 401);
async function request(path, body) {
  const start = performance.now();
  const response = await fetch(root + path, {
    ...options,
    signal: AbortSignal.timeout(40000),
    headers: {
      Authorization: "Bearer " + token,
      "content-type": "application/json",
    },
    method: body ? "POST" : "GET",
    body: JSON.stringify(body),
  });
  const bytes = Buffer.from(await response.arrayBuffer());
  console.log(
    path,
    response.status,
    Math.round(performance.now() - start),
    "ms",
    response.headers.get("x-tts-engine") || "",
  );
  if (!response.ok) throw Error("Request failed");
  return path === "tts" ? bytes : JSON.parse(bytes);
}
const caps = await request("status").catch(() => {
  console.error("Check Baseer access code or connection");
  process.exit(1);
});
console.log("Configured:", caps);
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
    writeFileSync(
      bytes.toString("ascii", 0, 4) === "RIFF" ? "sample.wav" : "sample.mp3",
      bytes,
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
for (const [name, check] of Object.entries(checks)) {
  try {
    await check();
    console.log(name, "PASS");
  } catch {
    console.error(name, "failed");
    process.exitCode = 1;
  }
}
