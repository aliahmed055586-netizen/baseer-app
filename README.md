# Baseer (بصير)

Clean-room Flutter reimplementation of ScribeMe for blind/low-vision
Egyptian-Arabic users, plus a Python TTS proxy.

## Layout

- `scribe_me_app/` — Flutter app (luxury blue theme, light mode primary,
  Gemini/NVIDIA/Groq vision, Egyptian Arabic voice guidance, phone control
  by voice: accessibility automation, wake word "يا بصير", floating bubble,
  notification reading, voice open)
- `tts_proxy/` — stdlib HTTP proxy: Hamsa primary, Edge TTS (free Microsoft
  ar-EG voices) middle tier, Azure Speech fallback, caching,
  Egyptian voices (Mariam/Samir)

## Running the TTS proxy

1. `cd tts_proxy`
2. `cp .env.example .env` and fill in `HAMSA_API_KEY` (get one at tryhamsa.com).
   Azure fields are optional (fallback only).
3. `python server.py` — serves `POST /tts` and `GET /health` on port 8765.
   Optional free Edge tier: `pip install edge-tts` (same Microsoft ar-EG
   voices as Azure, no key); disable with `EDGE_TTS_ENABLED=0`.
4. Tests: `python -m unittest test_server` (20 tests).

## Running the app

1. `cd scribe_me_app && flutter pub get`
2. Point the app at the proxy and vision engine via dart-defines:

```
flutter run \
  --dart-define=TTS_PROXY_URL=http://<your-lan-ip>:8765 \
  --dart-define=VISION_API_KEY=<NVIDIA nvapi key> \
  --dart-define=VISION_BASE_URL=https://integrate.api.nvidia.com/v1 \
  --dart-define=VISION_MODEL=nvidia/nemotron-3.5-super-vl-120b-a12b \
  --dart-define=GROQ_API_KEY=<Groq gsk_… key>
```

Optional keys: `GEMINI_API_KEY`, `GROQ_API_KEY` (fast live vision + voice
routing). Phone control (Settings → "التحكم في التليفون والفتح بالصوت"):
enable the Baseer accessibility service, the "يا بصير" wake word and the
floating bubble from there — each tile opens the exact system screen.
Full hands-free voice open works when the phone has no screen-lock
credential (Settings shows the current lock state); with a PIN/biometric
lock Android requires the user to unlock first, after which Live Assist
starts automatically.

Keys are never committed: pass them at build time (dart-define) or in
`tts_proxy/.env` (server-side only).

## Tests & CI

GitHub Actions (`.github/workflows/build.yml`) runs on every push:

- `flutter analyze` — clean
- `flutter test` — **255 passed, 9 skipped** (verified in CI)
- `flutter build apk --debug` — APK uploaded as a workflow artifact
- TTS proxy: `python -m unittest test_server` — **20 tests**

Latest verified run: https://github.com/aliahmed055586-netizen/baseer-app/actions
(run 50482289710, all green).

### Cutting a release

Push a `v*` tag and the workflow's release job builds the APK and attaches
it to a GitHub Release automatically:

```
git tag v1.0.0 && git push origin v1.0.0
```
