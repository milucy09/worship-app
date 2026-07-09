# Phase 4A - Online Analyzer V2

This update starts the Yamaha-style online analyzer upgrade.

## What this adds

- Detect BPM / timeline BPM from MP3/audio
- Estimate total bars from detected BPM
- Estimate key
- Use Chordino / NNLS Chroma if installed
- Use Essentia for BPM/key/beat if installed
- Use librosa fallback if optional tools are not installed
- Return confidence notes per chord marker
- Keep the same Flutter response shape: `durationMs` and `markers`

## Files

Copy these files to your project:

```text
audio_chord_analyzer_api/main.py
audio_chord_analyzer_api/services/audio_analyzer_v2.py
audio_chord_analyzer_api/requirements-core.txt
audio_chord_analyzer_api/requirements-optional.txt
lib/core/audio_chord_analysis_service.dart
```

## Start with core install

```bash
cd /f/PROJECTS/Flutter/worship_team_chords/audio_chord_analyzer_api

python -m venv .venv
source .venv/Scripts/activate

python -m pip install --upgrade pip
pip install -r requirements-core.txt

python -m uvicorn main:app --host 0.0.0.0 --port 8000
```

Test:

```text
http://127.0.0.1:8000/health
```

## Optional install

Install optional dependencies only after the core analyzer works:

```bash
pip install -r requirements-optional.txt
```

Notes:

- `chord-extractor` wraps Chordino / NNLS Chroma and may require Vamp plugin setup.
- `essentia` installation depends on OS and Python version.
- The analyzer still works without these optional packages because it has a librosa fallback.

## Run Flutter with server URL

Windows:

```bash
cd /f/PROJECTS/Flutter/worship_team_chords
flutter run -d windows --dart-define=AUDIO_ANALYZER_URL=http://127.0.0.1:8000
```

Android phone on same WiFi:

```bash
cd /f/PROJECTS/Flutter/worship_team_chords
flutter run --dart-define=AUDIO_ANALYZER_URL=http://YOUR_LAPTOP_IP:8000
```
