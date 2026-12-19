"""Baseer TTS proxy: Azure AI Speech for Egyptian Arabic, key server-side.

Why a proxy at all: the Flutter client must never hold the Azure key. This
service is the only place the key exists, and it is also where repeated phrases
are cached, because Azure bills per character.

Endpoints
    GET  /health            -> {"ok": true, "azure": "<configured|missing>"}
    POST /tts               -> audio/mpeg (MP3)

POST /tts body (JSON):
    {"text": "...", "voice": "ar-EG-ShakirNeural", "rate": "-12%",
     "pitch": "0%", "sentence_pause": "320ms"}

Only the text the app already planned to speak is sent. No user id, no
location, no image, no history: the request carries nothing that could
identify who is speaking or where.
"""

from __future__ import annotations

import asyncio
import hashlib
import json
import os
import re
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

# --------------------------------------------------------------------------- config

AZURE_KEY = os.environ.get("AZURE_SPEECH_KEY", "")
AZURE_REGION = os.environ.get("AZURE_SPEECH_REGION", "westeurope")

# Hamsa (tryhamsa.com) is the primary Egyptian-Arabic engine. Its key lives only
# here, in the server environment: the Flutter client never sees it.
HAMSA_KEY = os.environ.get("HAMSA_API_KEY", "")
HAMSA_URL = os.environ.get("HAMSA_TTS_URL", "https://api.tryhamsa.com/v1/realtime/tts")
# Egyptian-dialect speakers, by name, for the realtime endpoint.
HAMSA_SPEAKERS = {"ar-EG-ShakirNeural": "Samir", "ar-EG-SalmaNeural": "Mariam"}
HAMSA_TIMEOUT = 30

# Edge TTS: Microsoft's free read-aloud endpoint serving the *same* ar-EG
# neural voices as paid Azure (Salma/Shakir). The `edge-tts` package is an
# optional install (`pip install edge-tts`): when it is absent the proxy simply
# skips this tier and goes straight to Azure, so the stdlib-only deployment
# keeps working. Microsoft offers no SLA on this endpoint, which is exactly
# why it sits between Hamsa and Azure rather than replacing either.
EDGE_ENABLED = os.environ.get("EDGE_TTS_ENABLED", "1").lower() not in ("0", "false", "no", "off")
EDGE_TIMEOUT = 30
try:  # optional dependency, imported lazily so a missing package is not fatal
    import edge_tts as _edge_tts
except Exception:  # ImportError, or a broken/partial install
    _edge_tts = None

HOST = os.environ.get("TTS_PROXY_HOST", "127.0.0.1")
PORT = int(os.environ.get("TTS_PROXY_PORT", "8765"))
CACHE_DIR = Path(os.environ.get("TTS_CACHE_DIR", Path(__file__).parent / "cache"))
MAX_TEXT = 600

# Only these voices can be requested. Anything else is refused, so a client
# cannot turn this proxy into a general-purpose Azure billing endpoint.
ALLOWED_VOICES = {"ar-EG-ShakirNeural", "ar-EG-SalmaNeural"}

# Azure accepts rate/pitch as signed percentages with a bounded range; the
# sign is optional because "0%" is the documented neutral value.
_RATE = re.compile(r"^[+-]?\d{1,3}%$")
_PAUSE = re.compile(r"^\d{1,4}ms$")

_lock = threading.Lock()


# --------------------------------------------------------------------------- SSML


def escape_ssml(text: str) -> str:
    return (
        text.replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
        .replace("'", "&apos;")
    )


def build_ssml(
    text: str,
    voice: str,
    rate: str = "0%",
    pitch: str = "0%",
    sentence_pause: str = "320ms",
) -> str:
    """Egyptian-Arabic SSML.

    The text is spoken exactly as the app wrote it: Egyptian colloquial stays
    colloquial. Nothing here normalises it toward MSA; Azure's ar-EG voices
    handle the dialect natively. Pauses are added after sentence enders so long
    passages stay parseable by ear.
    """
    body = escape_ssml(text.strip())
    # A short break after Arabic sentence enders, for clarity on long text.
    body = re.sub(r"([.؟!؟])\s+", r"\1<break time='%s'/> " % sentence_pause, body)
    return (
        f"<speak version='1.0' xml:lang='ar-EG'>"
        f"<voice name='{voice}'>"
        f"<prosody rate='{rate}' pitch='{pitch}'>{body}</prosody>"
        f"</voice></speak>"
    )


# --------------------------------------------------------------------------- Azure


class AzureError(RuntimeError):
    pass


class HamsaError(RuntimeError):
    pass


class EdgeError(RuntimeError):
    pass


def synthesize_hamsa(text: str, voice: str) -> bytes:
    """Calls Hamsa's realtime TTS and returns WAV bytes.

    The proxy serves whatever container the engine returns (WAV from Hamsa,
    MP3 from Azure); `just_audio` decodes both, so the client contract does not
    change when the engine does.
    """
    if not HAMSA_KEY:
        raise HamsaError("hamsa_not_configured")
    speaker = HAMSA_SPEAKERS.get(voice, "Mariam")
    payload = json.dumps(
        {"text": text.strip(), "speaker": speaker, "dialect": "egy", "languageId": "ar"},
        ensure_ascii=False,
    ).encode("utf-8")
    request = urllib.request.Request(
        HAMSA_URL,
        data=payload,
        headers={
            "Authorization": f"Token {HAMSA_KEY}",
            "Content-Type": "application/json",
            "User-Agent": "BaseerTTSProxy",
        },
    )
    with urllib.request.urlopen(request, timeout=HAMSA_TIMEOUT) as response:
        audio = response.read()
    return audio


def _edge_rate(rate: str) -> str:
    """Azure-style rate ("-12%"/"0%") -> edge-tts rate ("-12%"/"+0%")."""
    rate = (rate or "0%").strip()
    if rate.endswith("%") and rate[:-1].lstrip("+-").isdigit():
        return rate if rate[0] in "+-" else f"+{rate}"
    return "+0%"


def _edge_pitch(pitch: str) -> str:
    """Azure-style pitch percentage -> edge-tts pitch in Hz ("+0Hz").

    Edge wants an absolute Hz offset; doubling the percentage is a close
    enough musical approximation for the -20%..+20% range the app uses, and
    the exact contour matters far less than the Egyptian voice itself.
    """
    pitch = (pitch or "0%").strip()
    try:
        pct = int(pitch.rstrip("%"))
    except ValueError:
        return "+0Hz"
    hz = max(-200, min(200, pct * 2))
    return f"{hz:+d}Hz"


async def _collect_edge_audio(text: str, voice: str, rate: str, pitch: str) -> bytes:
    communicate = _edge_tts.Communicate(
        text.strip(),
        voice,
        rate=_edge_rate(rate),
        pitch=_edge_pitch(pitch),
    )
    audio = bytearray()
    async for chunk in communicate.stream():
        if chunk.get("type") == "audio":
            audio.extend(chunk.get("data") or b"")
    return bytes(audio)


def synthesize_edge(text: str, voice: str, rate: str = "0%", pitch: str = "0%") -> bytes:
    """Calls Microsoft's free Edge read-aloud endpoint; returns MP3 bytes.

    Same ar-EG voices as Azure (this is the endpoint the Edge browser reads
    pages aloud with), so swapping it in costs nothing in voice quality —
    only in reliability guarantees, which is why Azure remains the last tier.
    """
    if not EDGE_ENABLED or _edge_tts is None:
        raise EdgeError("edge_not_configured")
    try:
        audio = asyncio.run(
            asyncio.wait_for(
                _collect_edge_audio(text, voice, rate, pitch), timeout=EDGE_TIMEOUT
            )
        )
    except EdgeError:
        raise
    except Exception as exc:  # network, protocol drift, timeout — all the same to the caller
        raise EdgeError(f"edge_failed: {exc}") from exc
    if not audio:
        raise EdgeError("edge_empty_audio")
    return audio


def synthesize(ssml: str) -> bytes:
    """Calls Azure AI Speech and returns MP3 bytes."""
    if not AZURE_KEY:
        raise AzureError("azure_not_configured")
    url = f"https://{AZURE_REGION}.tts.speech.microsoft.com/cognitiveservices/v1"
    request = urllib.request.Request(
        url,
        data=ssml.encode("utf-8"),
        headers={
            "Ocp-Apim-Subscription-Key": AZURE_KEY,
            "Content-Type": "application/ssml+xml",
            "X-Microsoft-OutputFormat": "audio-24khz-48kbitrate-mono-mp3",
            "User-Agent": "BaseerTTSProxy",
        },
    )
    with urllib.request.urlopen(request, timeout=20) as response:
        return response.read()


# --------------------------------------------------------------------------- cache


def cache_key(text: str, voice: str, rate: str, pitch: str, pause: str) -> str:
    raw = "\x1f".join([text.strip(), voice, rate, pitch, pause])
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


# The engine is part of the cached entry, in its file extension: a cached Hamsa
# WAV must never be served labelled as Azure MP3 (or the reverse).
# Edge gets its own suffix even though it also returns MP3: an Edge file must
# never be served labelled as Azure (the X-TTS-Engine header is how the app
# and the logs tell which tier produced a clip).
_ENGINE_EXT = {"hamsa": "wav", "azure": "mp3", "edge": "edge.mp3"}


def cache_get(key: str) -> tuple[bytes, str] | None:
    for engine, ext in _ENGINE_EXT.items():
        path = CACHE_DIR / f"{key}.{ext}"
        if path.exists():
            return path.read_bytes(), engine
    return None


def cache_put(key: str, audio: bytes, engine: str = "azure") -> None:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    path = CACHE_DIR / f"{key}.{_ENGINE_EXT.get(engine, 'mp3')}"
    tmp = path.with_suffix(".tmp")
    tmp.write_bytes(audio)
    tmp.replace(path)


# --------------------------------------------------------------------------- validators


def parse_request(payload: dict) -> tuple[str, str, str, str, str]:
    text = payload.get("text")
    voice = payload.get("voice", "ar-EG-ShakirNeural")
    rate = payload.get("rate", "0%")
    pitch = payload.get("pitch", "0%")
    pause = payload.get("sentence_pause", "320ms")

    if not isinstance(text, str) or not text.strip():
        raise ValueError("text_required")
    if len(text) > MAX_TEXT:
        raise ValueError("text_too_long")
    if voice not in ALLOWED_VOICES:
        raise ValueError("voice_not_allowed")
    if not isinstance(rate, str) or not _RATE.match(rate):
        raise ValueError("bad_rate")
    if not isinstance(pitch, str) or not _RATE.match(pitch):
        raise ValueError("bad_pitch")
    if not isinstance(pause, str) or not _PAUSE.match(pause):
        raise ValueError("bad_pause")
    return text, voice, rate, pitch, pause


# --------------------------------------------------------------------------- HTTP


class Handler(BaseHTTPRequestHandler):
    server_version = "BaseerTTS/1.0"

    def log_message(self, fmt: str, *args) -> None:  # quieter default logging
        print(f"[tts-proxy] {fmt % args}", flush=True)

    def _json(self, status: int, payload: dict) -> None:
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:  # noqa: N802 (http.server API)
        if self.path.rstrip("/") == "/health":
            self._json(
                200,
                {
                    "ok": True,
                    "hamsa": "configured" if HAMSA_KEY else "missing",
                    "azure": "configured" if AZURE_KEY else "missing",
                },
            )
            return
        self._json(404, {"error": "not_found"})

    def do_POST(self) -> None:  # noqa: N802
        if self.path.rstrip("/") != "/tts":
            self._json(404, {"error": "not_found"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if length <= 0 or length > 64_000:
                self._json(413, {"error": "bad_length"})
                return
            payload = json.loads(self.rfile.read(length).decode("utf-8"))
            if not isinstance(payload, dict):
                raise ValueError("bad_payload")
            text, voice, rate, pitch, pause = parse_request(payload)
        except (ValueError, json.JSONDecodeError) as exc:
            self._json(400, {"error": str(exc)})
            return

        key = cache_key(text, voice, rate, pitch, pause)
        with _lock:
            cached = cache_get(key)
        if cached is not None:
            cached_audio, cached_engine = cached
            self._audio(cached_audio, "HIT", cached_engine)
            return

        started = time.monotonic()
        engine = "hamsa" if HAMSA_KEY else ("edge" if EDGE_ENABLED else "azure")
        audio: bytes | None = None
        hamsa_error: str | None = None
        edge_error: str | None = None

        if HAMSA_KEY:
            try:
                audio = synthesize_hamsa(text, voice)
                # A 44-byte WAV is a RIFF header with no samples: Hamsa answered
                # 200 but produced no speech. Enforced here, not inside the
                # engine call, so it holds whatever implementation is installed.
                if audio is not None and len(audio) <= 44:
                    audio = None
                    hamsa_error = "hamsa_empty_audio"
            except HamsaError as exc:
                hamsa_error = str(exc)
            except (urllib.error.URLError, TimeoutError, OSError) as exc:
                hamsa_error = f"hamsa_unreachable: {exc}"
            except urllib.error.HTTPError as exc:
                hamsa_error = f"hamsa_http_{exc.code}"
            if hamsa_error:
                # The primary engine failing is expected (offline, quota); the
                # fallback chain is the whole reason this proxy exists.
                print(f"[tts-proxy] hamsa failed ({hamsa_error}); falling back", flush=True)

        if audio is None and EDGE_ENABLED and _edge_tts is not None:
            # Free tier: same Microsoft ar-EG voices as Azure, no key, no SLA.
            # Tried before Azure so a missing Azure key (or its per-character
            # bill) never silences the app while a free voice is available.
            try:
                audio = synthesize_edge(text, voice, rate, pitch)
                engine = "edge"
            except EdgeError as exc:
                edge_error = str(exc)
                print(f"[tts-proxy] edge failed ({edge_error}); falling back to azure", flush=True)
            except Exception as exc:  # defensive: a tier must never 500 the request
                edge_error = f"edge_failed: {exc}"
                print(f"[tts-proxy] edge failed ({edge_error}); falling back to azure", flush=True)

        if audio is None:
            engine = "azure"
            try:
                audio = synthesize(build_ssml(text, voice, rate, pitch, pause))
            except AzureError as exc:
                self._json(503, {"error": hamsa_error or edge_error or str(exc)})
                return
            except (urllib.error.URLError, TimeoutError, OSError) as exc:
                self._json(503, {"error": f"azure_unreachable: {exc}"})
                return
            except urllib.error.HTTPError as exc:
                # Azure's own status is preserved: a bad key (401) must not look
                # like a network problem.
                self._json(502, {"error": f"azure_http_{exc.code}"})
                return

        if not audio:
            self._json(502, {"error": "engine_returned_empty_audio"})
            return
        with _lock:
            cache_put(key, audio, engine)
        print(
            f"[tts-proxy] MISS {len(text)} chars -> {len(audio)} bytes "
            f"via {engine} in {(time.monotonic() - started) * 1000:.0f} ms",
            flush=True,
        )
        self._audio(audio, "MISS", engine)

    def _audio(self, audio: bytes, cache: str, engine: str = "azure") -> None:
        self.send_response(200)
        self.send_header("Content-Type", "audio/wav" if engine == "hamsa" else "audio/mpeg")
        self.send_header("Content-Length", str(len(audio)))
        self.send_header("X-Cache", cache)
        self.send_header("X-TTS-Engine", engine)
        self.end_headers()
        self.wfile.write(audio)


def make_server(host: str = HOST, port: int = PORT) -> ThreadingHTTPServer:
    return ThreadingHTTPServer((host, port), Handler)


def main() -> None:  # pragma: no cover - entry point
    if not AZURE_KEY:
        print(
            "[tts-proxy] WARNING: AZURE_SPEECH_KEY is not set; /tts will answer 503",
            flush=True,
        )
    server = make_server()
    print(f"[tts-proxy] listening on http://{HOST}:{PORT}", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":  # pragma: no cover
    main()
