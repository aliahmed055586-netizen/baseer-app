# Baseer (بصير)

Clean-room Flutter reimplementation of ScribeMe for blind/low-vision
Egyptian-Arabic users, plus a Python TTS proxy.

## Layout

- `scribe_me_app/` — Flutter app (luxury blue theme, light mode primary,
  NVIDIA NIM vision, Egyptian Arabic voice guidance)
- `tts_proxy/` — FastAPI-style stdlib HTTP proxy: Hamsa primary,
  Azure Speech fallback, caching, Egyptian voices (Mariam/Samir)

## Running the TTS proxy

1. `cd tts_proxy`
2. `cp .env.example .env` and fill in `HAMSA_API_KEY` (get one at tryhamsa.com).
   Azure fields are optional (fallback only).
3. `python server.py` — serves `POST /tts` and `GET /health` on port 8765.
4. Tests: `python -m unittest test_server` (15 tests).

## Running the app

1. `cd scribe_me_app && flutter pub get`
2. Point the app at the proxy and vision engine via dart-defines:

```
flutter run \
  --dart-define=TTS_PROXY_URL=http://<your-lan-ip>:8765 \
  --dart-define=VISION_API_KEY=<NVIDIA nvapi key> \
  --dart-define=VISION_BASE_URL=https://integrate.api.nvidia.com/v1 \
  --dart-define=VISION_MODEL=nvidia/nemotron-3.5-super-vl-120b-a12b
```

Keys are never committed: pass them at build time (dart-define) or in
`tts_proxy/.env` (server-side only).

## Tests

- Flutter: `flutter test` (214 passed, 9 skipped)
- Proxy: `python -m unittest test_server` in `tts_proxy/`
