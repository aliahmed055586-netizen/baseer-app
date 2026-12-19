"""Tests for the Baseer TTS proxy without touching Azure.

The proxy's Azure call is replaced with a fake via dependency injection of
`synthesize`; caching, SSML, validation, and HTTP behaviour are all exercised
with a real HTTP client against an in-thread server.
"""

import json
import threading
import unittest
import urllib.error
import urllib.request
from pathlib import Path

import server as proxy


class FakeAzure:
    """Stands in for Azure: records the SSML, returns a real MP3 header."""

    def __init__(self) -> None:
        self.calls = []

    def synthesize(self, ssml: str) -> bytes:
        if ssml.startswith("<speak"):
            marker = b"\x1f\x1e"  # MP3 sync word
        self.calls.append(ssml)
        return b"\xff\xfb" + b"0" * 64


class ProxyTest(unittest.TestCase):
    def setUp(self) -> None:
        self.fake = FakeAzure()
        proxy.synthesize = self.fake.synthesize  # inject
        proxy.AZURE_KEY = "test-key"
        # Hamsa is the primary engine; keep it off by default so the Azure-path
        # tests below stay deterministic. Hamsa tests switch it on themselves.
        self.old_hamsa_key = proxy.HAMSA_KEY
        proxy.HAMSA_KEY = ""
        # Edge stays off unless a test switches it on: otherwise a machine with
        # `edge-tts` installed would make the Azure-path tests below reach the
        # real Microsoft endpoint instead of the fake.
        self.old_edge_enabled = proxy.EDGE_ENABLED
        self.old_edge_tts = proxy._edge_tts
        self.old_synthesize_edge = proxy.synthesize_edge
        proxy.EDGE_ENABLED = False
        proxy.CACHE_DIR = Path(__file__).parent / "test_cache"
        self.old_region = proxy.AZURE_REGION
        proxy.AZURE_REGION = "westeurope"
        self.server = proxy.make_server("127.0.0.1", 0)
        self.port = self.server.server_address[1]
        self.thread = threading.Thread(
            target=self.server.serve_forever, daemon=True
        )
        self.thread.start()
        self.base = f"http://127.0.0.1:{self.port}"

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        proxy.AZURE_REGION = self.old_region
        proxy.HAMSA_KEY = self.old_hamsa_key
        proxy.EDGE_ENABLED = self.old_edge_enabled
        proxy._edge_tts = self.old_edge_tts
        proxy.synthesize_edge = self.old_synthesize_edge
        for f in (proxy.CACHE_DIR).glob("*.*"):
            f.unlink(missing_ok=True)

    def post(self, body: dict, path: str = "/tts"):
        data = json.dumps(body).encode("utf-8")
        req = urllib.request.Request(
            self.base + path,
            data=data,
            headers={"Content-Type": "application/json"},
        )
        try:
            resp = urllib.request.urlopen(req, timeout=5)
            return resp.status, resp.read(), resp.headers
        except urllib.error.HTTPError as exc:
            return exc.code, exc.read(), exc.headers

    def get(self, path: str = "/health"):
        req = urllib.request.Request(self.base + path)
        try:
            resp = urllib.request.urlopen(req, timeout=5)
            return resp.status, resp.read(), resp.headers
        except urllib.error.HTTPError as exc:
            return exc.code, exc.read(), exc.headers

    def test_health(self):
        status, body, _ = self.get("/health")
        self.assertEqual(status, 200)
        self.assertTrue(json.loads(body)["ok"])

    def test_tts_returns_mp3_and_caches(self):
        s1, body1, h1 = self.post(
            {"text": "اهلا بيك", "voice": "ar-EG-ShakirNeural"}
        )
        self.assertEqual(s1, 200)
        self.assertEqual(h1.get("Content-Type"), "audio/mpeg")
        self.assertEqual(h1.get("X-Cache"), "MISS")
        self.assertGreater(len(body1), 0)
        self.assertEqual(len(self.fake.calls), 1)
        # Second identical request hits the cache, no Azure call.
        s2, body2, h2 = self.post(
            {"text": "اهلا بيك", "voice": "ar-EG-ShakirNeural"}
        )
        self.assertEqual(s2, 200)
        self.assertEqual(h2.get("X-Cache"), "HIT")
        self.assertEqual(body2, body1)
        self.assertEqual(len(self.fake.calls), 1)

    def test_tts_honours_voice_settings_in_ssml(self):
        self.post(
            {
                "text": "مرحبا",
                "voice": "ar-EG-SalmaNeural",
                "rate": "-12%",
                "pitch": "0%",
            }
        )
        ssml = self.fake.calls[0]
        self.assertIn("ar-EG-SalmaNeural", ssml)
        self.assertIn("rate='-12%'", ssml)
        self.assertIn("pitch='0%'", ssml)
        self.assertIn("xml:lang='ar-EG'", ssml)

    def test_ssml_escapes_text(self):
        ssml = proxy.build_ssml("3 < 5 & ok", "ar-EG-ShakirNeural")
        self.assertIn("3 &lt; 5 &amp; ok", ssml)

    def test_rejects_disallowed_voice(self):
        s, body, _ = self.post({"text": "hi", "voice": "en-US-JennyNeural"})
        self.assertEqual(s, 400)
        self.assertIn(b"voice_not_allowed", body)

    def test_rejects_too_long(self):
        s, body, _ = self.post({"text": "x" * 700})
        self.assertEqual(s, 400)
        self.assertIn(b"text_too_long", body)

    def test_azure_error_is_503(self):
        proxy.synthesize = lambda ssml: (_ for _ in ()).throw(proxy.AzureError("azure_not_configured"))
        s, body, _ = self.post({"text": "مرحبا"})
        self.assertEqual(s, 503)

    def test_health_reports_missing_key(self):
        proxy.AZURE_KEY = ""
        status, body, _ = self.get("/health")
        self.assertEqual(status, 200)
        self.assertEqual(json.loads(body)["azure"], "missing")

    # ---------------------------------------------------------------- Hamsa

    def _use_hamsa(self, audio: bytes = b"RIFF" + b"\x00" * 80):
        """Switches the proxy to Hamsa with a fake engine."""
        proxy.HAMSA_KEY = "test-hamsa-key"
        calls = []

        def fake_hamsa(text: str, voice: str) -> bytes:
            calls.append((text, voice))
            return audio

        proxy.synthesize_hamsa = fake_hamsa
        return calls

    def test_hamsa_is_primary_and_reports_its_engine(self):
        calls = self._use_hamsa()
        s, body, h = self.post({"text": "اهلا بيك", "voice": "ar-EG-ShakirNeural"})
        self.assertEqual(s, 200)
        self.assertEqual(h.get("X-TTS-Engine"), "hamsa")
        self.assertEqual(h.get("Content-Type"), "audio/wav")
        self.assertEqual(len(body), 84)
        self.assertEqual(calls, [("اهلا بيك", "ar-EG-ShakirNeural")])
        # Azure was never asked.
        self.assertEqual(self.fake.calls, [])

    def test_hamsa_result_is_cached(self):
        self._use_hamsa()
        _, body1, h1 = self.post({"text": "اهلا", "voice": "ar-EG-SalmaNeural"})
        _, body2, h2 = self.post({"text": "اهلا", "voice": "ar-EG-SalmaNeural"})
        self.assertEqual(h1.get("X-Cache"), "MISS")
        self.assertEqual(h2.get("X-Cache"), "HIT")
        self.assertEqual(body1, body2)

    def test_cache_hit_keeps_the_engine_it_was_made_by(self):
        # Regression: a cached Hamsa WAV was served as audio/mpeg labelled
        # "azure", because the cache kept bytes but not the engine.
        self._use_hamsa()
        self.post({"text": "اهلا بيك", "voice": "ar-EG-ShakirNeural"})
        _, _, h = self.post({"text": "اهلا بيك", "voice": "ar-EG-ShakirNeural"})
        self.assertEqual(h.get("X-Cache"), "HIT")
        self.assertEqual(h.get("X-TTS-Engine"), "hamsa")
        self.assertEqual(h.get("Content-Type"), "audio/wav")

    def test_hamsa_empty_audio_falls_back_to_azure(self):
        # A 44-byte WAV is a header with no samples: Hamsa answered but said
        # nothing, which must not silence the app.
        self._use_hamsa(audio=b"RIFF" + b"\x00" * 36)
        s, _, h = self.post({"text": "اهلا بيك"})
        self.assertEqual(s, 200)
        self.assertEqual(h.get("X-TTS-Engine"), "azure")
        self.assertEqual(len(self.fake.calls), 1)

    def test_hamsa_http_error_falls_back_to_azure(self):
        proxy.HAMSA_KEY = "test-hamsa-key"

        def boom(text: str, voice: str) -> bytes:
            raise urllib.error.HTTPError(proxy.HAMSA_URL, 403, "Forbidden", {}, None)

        proxy.synthesize_hamsa = boom
        s, _, h = self.post({"text": "اهلا بيك"})
        self.assertEqual(s, 200)
        self.assertEqual(h.get("X-TTS-Engine"), "azure")

    def test_both_engines_failing_is_503(self):
        proxy.HAMSA_KEY = "test-hamsa-key"

        def boom(text: str, voice: str) -> bytes:
            raise proxy.HamsaError("hamsa_not_configured")

        proxy.synthesize_hamsa = boom
        proxy.synthesize = lambda ssml: (_ for _ in ()).throw(proxy.AzureError("azure_not_configured"))
        s, body, _ = self.post({"text": "اهلا بيك"})
        self.assertEqual(s, 503)
        self.assertIn(b"hamsa_not_configured", body)

    def test_health_reports_both_engines(self):
        proxy.HAMSA_KEY = "test-hamsa-key"
        status, body, _ = self.get("/health")
        payload = json.loads(body)
        self.assertEqual(status, 200)
        self.assertEqual(payload["hamsa"], "configured")
        self.assertEqual(payload["azure"], "configured")

    # ------------------------------------------------------------------ Edge

    def _use_edge(self, fail: bool = False):
        """Switches the free Edge tier on with a fake engine."""
        proxy.EDGE_ENABLED = True
        proxy._edge_tts = object()  # any non-None stand-in for the package
        calls = []

        def fake_edge(text: str, voice: str, rate: str = "0%", pitch: str = "0%") -> bytes:
            calls.append((text, voice, rate, pitch))
            if fail:
                raise proxy.EdgeError("edge_failed: blocked")
            return b"\xff\xfb" + b"e" * 64

        proxy.synthesize_edge = fake_edge
        return calls

    def test_edge_serves_when_hamsa_missing_and_azure_never_asked(self):
        calls = self._use_edge()
        s, body, h = self.post({"text": "اهلا بيك", "voice": "ar-EG-SalmaNeural"})
        self.assertEqual(s, 200)
        self.assertEqual(h.get("X-TTS-Engine"), "edge")
        self.assertEqual(h.get("Content-Type"), "audio/mpeg")
        self.assertEqual(calls, [("اهلا بيك", "ar-EG-SalmaNeural", "0%", "0%")])
        self.assertEqual(self.fake.calls, [])

    def test_edge_is_cached_as_edge_not_azure(self):
        self._use_edge()
        self.post({"text": "اهلا بيك"})
        _, _, h = self.post({"text": "اهلا بيك"})
        self.assertEqual(h.get("X-Cache"), "HIT")
        self.assertEqual(h.get("X-TTS-Engine"), "edge")

    def test_edge_failure_falls_back_to_azure(self):
        self._use_edge(fail=True)
        s, _, h = self.post({"text": "اهلا بيك"})
        self.assertEqual(s, 200)
        self.assertEqual(h.get("X-TTS-Engine"), "azure")
        self.assertEqual(len(self.fake.calls), 1)

    def test_hamsa_failure_falls_back_to_edge_before_azure(self):
        def boom(text: str, voice: str) -> bytes:
            raise proxy.HamsaError("hamsa_down")

        proxy.HAMSA_KEY = "test-hamsa-key"
        proxy.synthesize_hamsa = boom
        self._use_edge()
        s, _, h = self.post({"text": "اهلا بيك"})
        self.assertEqual(s, 200)
        self.assertEqual(h.get("X-TTS-Engine"), "edge")
        self.assertEqual(self.fake.calls, [])

    def test_edge_rate_and_pitch_translation(self):
        self.assertEqual(proxy._edge_rate("-12%"), "-12%")
        self.assertEqual(proxy._edge_rate("0%"), "+0%")
        self.assertEqual(proxy._edge_rate("12%"), "+12%")
        self.assertEqual(proxy._edge_pitch("0%"), "+0Hz")
        self.assertEqual(proxy._edge_pitch("-10%"), "-20Hz")
        self.assertEqual(proxy._edge_pitch("junk"), "+0Hz")


if __name__ == "__main__":
    unittest.main()
