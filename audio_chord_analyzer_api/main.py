import json
import math
import os
import tempfile
from pathlib import Path
from typing import Any

import librosa
import numpy as np
from fastapi import FastAPI, File, Form, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

app = FastAPI(title="MMIM Worship Audio Chord Analyzer")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

NOTE_NAMES = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]


def _template(root: int, intervals: list[int]) -> np.ndarray:
    vec = np.zeros(12, dtype=np.float32)
    for interval in intervals:
        vec[(root + interval) % 12] = 1.0
    norm = np.linalg.norm(vec)
    return vec / norm if norm > 0 else vec


CHORD_TEMPLATES: list[tuple[str, np.ndarray]] = []

for root, note in enumerate(NOTE_NAMES):
    CHORD_TEMPLATES.append((note, _template(root, [0, 4, 7])))       # major
    CHORD_TEMPLATES.append((f"{note}m", _template(root, [0, 3, 7]))) # minor
    CHORD_TEMPLATES.append((f"{note}sus4", _template(root, [0, 5, 7])))
    CHORD_TEMPLATES.append((f"{note}7", _template(root, [0, 4, 7, 10])))


def estimate_chord(chroma_vector: np.ndarray) -> tuple[str | None, float]:
    if chroma_vector.size != 12:
        return None, 0.0

    energy = float(np.sum(chroma_vector))

    if energy < 0.05:
        return None, 0.0

    vec = chroma_vector.astype(np.float32)
    vec = vec / (np.linalg.norm(vec) + 1e-9)

    best_chord = None
    best_score = -1.0

    for chord_name, template in CHORD_TEMPLATES:
        score = float(np.dot(vec, template))

        if score > best_score:
            best_score = score
            best_chord = chord_name

    if best_score < 0.50:
        return None, best_score

    return best_chord, best_score


def estimate_section(bar_number: int) -> str:
    # Audio-only section detection is approximate.
    # This gives useful labels while keeping the feature simple.
    if bar_number <= 4:
        return "Intro"
    if bar_number <= 12:
        return "Verse"
    if bar_number <= 16:
        return "Pre-Chorus"
    if bar_number <= 24:
        return "Chorus"
    if bar_number <= 32:
        return "Verse 2"
    if bar_number <= 40:
        return "Chorus"
    if bar_number <= 48:
        return "Bridge"
    return "Outro"


def analyze_audio_file(
    path: str,
    fallback_bpm: int,
    beats_per_bar: int,
) -> dict[str, Any]:
    y, sr = librosa.load(path, sr=22050, mono=True)
    duration = float(librosa.get_duration(y=y, sr=sr))

    hop_length = 512

    tempo, beat_frames = librosa.beat.beat_track(
        y=y,
        sr=sr,
        hop_length=hop_length,
    )

    if isinstance(tempo, np.ndarray):
        tempo_value = float(tempo[0]) if tempo.size else float(fallback_bpm)
    else:
        tempo_value = float(tempo)

    if math.isnan(tempo_value) or tempo_value <= 0:
        tempo_value = float(fallback_bpm)

    if tempo_value < 40 or tempo_value > 220:
        tempo_value = float(fallback_bpm)

    beat_times = librosa.frames_to_time(
        beat_frames,
        sr=sr,
        hop_length=hop_length,
    )

    if len(beat_times) < 4:
        seconds_per_beat = 60.0 / max(float(fallback_bpm), 1.0)
        beat_times = np.arange(0, duration, seconds_per_beat)

    chroma = librosa.feature.chroma_cqt(
        y=y,
        sr=sr,
        hop_length=hop_length,
    )

    markers: list[dict[str, Any]] = []
    last_chord = None
    last_time_ms = -999999

    for index in range(len(beat_times) - 1):
        start_time = float(beat_times[index])
        end_time = float(beat_times[index + 1])

        start_frame = librosa.time_to_frames(
            start_time,
            sr=sr,
            hop_length=hop_length,
        )
        end_frame = librosa.time_to_frames(
            end_time,
            sr=sr,
            hop_length=hop_length,
        )

        if end_frame <= start_frame:
            continue

        chroma_slice = chroma[:, start_frame:end_frame]

        if chroma_slice.size == 0:
            continue

        chroma_vector = np.mean(chroma_slice, axis=1)
        chord, confidence = estimate_chord(chroma_vector)

        if chord is None:
            continue

        time_ms = int(start_time * 1000)

        # Avoid too many duplicated chord blocks.
        if chord == last_chord and (time_ms - last_time_ms) < 2500:
            continue

        beat_number = index + 1
        bar_number = int(index / max(beats_per_bar, 1)) + 1
        section = estimate_section(bar_number)

        markers.append(
            {
                "id": f"audio_{index}_{time_ms}",
                "timeMs": time_ms,
                "chord": chord,
                "note": section if beat_number % max(beats_per_bar, 1) == 1 else "",
                "confidence": round(confidence, 3),
                "bar": bar_number,
                "beat": ((beat_number - 1) % max(beats_per_bar, 1)) + 1,
            }
        )

        last_chord = chord
        last_time_ms = time_ms

    return {
        "durationMs": int(duration * 1000),
        "detectedBpm": round(tempo_value),
        "beatsPerBar": beats_per_bar,
        "markers": markers,
    }


@app.get("/")
def health_check() -> dict[str, str]:
    return {"status": "MMIM Worship Audio Chord Analyzer is running"}


@app.post("/analyze-chords")
async def analyze_chords(
    file: UploadFile = File(...),
    songUid: str = Form(""),
    bpm: int = Form(72),
    beatsPerBar: int = Form(4),
):
    suffix = Path(file.filename or "audio.mp3").suffix or ".mp3"

    with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as temp:
        temp_path = temp.name
        temp.write(await file.read())

    try:
        result = analyze_audio_file(
            temp_path,
            fallback_bpm=bpm,
            beats_per_bar=beatsPerBar,
        )

        result["songUid"] = songUid

        return JSONResponse(result)
    except Exception as error:
        return JSONResponse(
            status_code=500,
            content={
                "error": str(error),
                "markers": [],
            },
        )
    finally:
        try:
            os.remove(temp_path)
        except OSError:
            pass