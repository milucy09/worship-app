import math
import os
import tempfile
from collections import Counter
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


def build_chord_templates(mode: str) -> list[dict[str, Any]]:
    mode = mode.lower().strip()
    templates: list[dict[str, Any]] = []

    for root, note in enumerate(NOTE_NAMES):
        templates.append(
            {
                "name": note,
                "quality": "major",
                "complexity": 0.00,
                "template": _template(root, [0, 4, 7]),
            }
        )

        templates.append(
            {
                "name": f"{note}m",
                "quality": "minor",
                "complexity": 0.00,
                "template": _template(root, [0, 3, 7]),
            }
        )

        if mode in {"worship", "advanced"}:
            templates.append(
                {
                    "name": f"{note}sus4",
                    "quality": "sus4",
                    "complexity": 0.10,
                    "template": _template(root, [0, 5, 7]),
                }
            )

            templates.append(
                {
                    "name": f"{note}sus2",
                    "quality": "sus2",
                    "complexity": 0.11,
                    "template": _template(root, [0, 2, 7]),
                }
            )

            templates.append(
                {
                    "name": f"{note}add9",
                    "quality": "add9",
                    "complexity": 0.12,
                    "template": _template(root, [0, 4, 7, 14]),
                }
            )

        if mode == "advanced":
            templates.append(
                {
                    "name": f"{note}7",
                    "quality": "7",
                    "complexity": 0.14,
                    "template": _template(root, [0, 4, 7, 10]),
                }
            )

            templates.append(
                {
                    "name": f"{note}maj7",
                    "quality": "maj7",
                    "complexity": 0.15,
                    "template": _template(root, [0, 4, 7, 11]),
                }
            )

            templates.append(
                {
                    "name": f"{note}m7",
                    "quality": "m7",
                    "complexity": 0.15,
                    "template": _template(root, [0, 3, 7, 10]),
                }
            )

    return templates


def estimate_chord(
    chroma_vector: np.ndarray,
    mode: str,
) -> tuple[str | None, float]:
    if chroma_vector.size != 12:
        return None, 0.0

    energy = float(np.sum(chroma_vector))

    if energy < 0.08:
        return None, 0.0

    vec = chroma_vector.astype(np.float32)
    vec = vec / (np.linalg.norm(vec) + 1e-9)

    templates = build_chord_templates(mode)

    best_name: str | None = None
    best_raw_score = -1.0
    best_adjusted_score = -999.0

    best_simple_name: str | None = None
    best_simple_score = -1.0

    for item in templates:
        raw_score = float(np.dot(vec, item["template"]))
        adjusted_score = raw_score - float(item["complexity"])

        if item["quality"] in {"major", "minor"} and raw_score > best_simple_score:
            best_simple_score = raw_score
            best_simple_name = str(item["name"])

        if adjusted_score > best_adjusted_score:
            best_adjusted_score = adjusted_score
            best_raw_score = raw_score
            best_name = str(item["name"])

    if best_name is None:
        return None, 0.0

    # Worship mode should prefer clean major/minor unless sus/add9 is clearly stronger.
    if mode.lower().strip() == "worship" and best_simple_name is not None:
        improvement = best_raw_score - best_simple_score

        if improvement < 0.10:
            best_name = best_simple_name
            best_raw_score = best_simple_score

    # Simple mode only accepts stronger confidence.
    threshold = 0.57 if mode.lower().strip() == "simple" else 0.54

    if best_raw_score < threshold:
        return None, best_raw_score

    return best_name, best_raw_score


def normalize_chord_name(chord: str) -> str:
    chord = chord.strip()

    replacements = {
        "D#": "Eb",
        "Gb": "F#",
        "G#": "Ab",
        "A#": "Bb",
    }

    for old, new in replacements.items():
        if chord.startswith(old):
            return new + chord[len(old):]

    return chord


def estimate_section(bar_number: int) -> str:
    # Audio-only cannot guarantee exact song sections.
    # These are draft labels only and will not be used as verified copy sections.
    if bar_number <= 4:
        return "Draft Intro"
    if bar_number <= 12:
        return "Draft Verse"
    if bar_number <= 16:
        return "Draft Pre-Chorus"
    if bar_number <= 24:
        return "Draft Chorus"
    if bar_number <= 32:
        return "Draft Verse 2"
    if bar_number <= 40:
        return "Draft Chorus"
    if bar_number <= 48:
        return "Draft Bridge"
    if bar_number <= 56:
        return "Draft Final Chorus"

    return "Draft Outro"


def smooth_chords(chords: list[str | None]) -> list[str | None]:
    if not chords:
        return chords

    smoothed = chords[:]

    # Remove spike: A B A -> A A A
    for index in range(1, len(smoothed) - 1):
        previous_chord = smoothed[index - 1]
        current_chord = smoothed[index]
        next_chord = smoothed[index + 1]

        if previous_chord is not None and previous_chord == next_chord:
            if current_chord != previous_chord:
                smoothed[index] = previous_chord

    final = smoothed[:]

    # 5-beat majority smoothing.
    for index in range(len(smoothed)):
        left = max(0, index - 2)
        right = min(len(smoothed), index + 3)

        window = [item for item in smoothed[left:right] if item is not None]

        if not window:
            continue

        winner, count = Counter(window).most_common(1)[0]

        if count >= 3:
            final[index] = winner

    return final


def analyze_audio_file(
    path: str,
    fallback_bpm: int,
    beats_per_bar: int,
    mode: str,
) -> dict[str, Any]:
    y, sr = librosa.load(path, sr=22050, mono=True)
    duration = float(librosa.get_duration(y=y, sr=sr))

    if y.size == 0 or duration <= 0:
        return {
            "durationMs": 0,
            "detectedBpm": fallback_bpm,
            "beatsPerBar": beats_per_bar,
            "mode": mode,
            "markers": [],
        }

    harmonic, _ = librosa.effects.hpss(y)

    hop_length = 512

    tempo, beat_frames = librosa.beat.beat_track(
        y=y,
        sr=sr,
        hop_length=hop_length,
        trim=False,
    )

    if isinstance(tempo, np.ndarray):
        tempo_value = float(tempo[0]) if tempo.size else float(fallback_bpm)
    else:
        tempo_value = float(tempo)

    if math.isnan(tempo_value) or tempo_value <= 0:
        tempo_value = float(fallback_bpm)

    if tempo_value < 45 or tempo_value > 180:
        tempo_value = float(fallback_bpm)

    beat_times = librosa.frames_to_time(
        beat_frames,
        sr=sr,
        hop_length=hop_length,
    )

    # Worship songs are often detected double-time.
    # Example: real 76 BPM may be detected as 152 BPM.
    # If tempo is too fast, halve the tempo and use every 2nd beat.
    if tempo_value > 135 and len(beat_times) >= 16:
        tempo_value = tempo_value / 2.0
        beat_times = beat_times[::2]

    if len(beat_times) < 8:
        seconds_per_beat = 60.0 / max(float(fallback_bpm), 1.0)
        beat_times = np.arange(0, duration, seconds_per_beat)

    if len(beat_times) < 2:
        return {
            "durationMs": int(duration * 1000),
            "detectedBpm": round(tempo_value),
            "beatsPerBar": beats_per_bar,
            "mode": mode,
            "markers": [],
        }

    chroma = librosa.feature.chroma_cqt(
        y=harmonic,
        sr=sr,
        hop_length=hop_length,
        bins_per_octave=36,
        n_chroma=12,
    )

    beat_chords: list[str | None] = []
    beat_confidences: list[float] = []

    for index in range(len(beat_times) - 1):
        start_time = float(beat_times[index])
        end_time = float(beat_times[index + 1])

        window_start = max(0.0, start_time - 0.08)
        window_end = min(duration, end_time + 0.08)

        start_frame = librosa.time_to_frames(
            window_start,
            sr=sr,
            hop_length=hop_length,
        )
        end_frame = librosa.time_to_frames(
            window_end,
            sr=sr,
            hop_length=hop_length,
        )

        if end_frame <= start_frame:
            beat_chords.append(None)
            beat_confidences.append(0.0)
            continue

        chroma_slice = chroma[:, start_frame:end_frame]

        if chroma_slice.size == 0:
            beat_chords.append(None)
            beat_confidences.append(0.0)
            continue

        chroma_vector = np.mean(chroma_slice, axis=1)
        chord, confidence = estimate_chord(chroma_vector, mode)

        if chord is not None:
            chord = normalize_chord_name(chord)

        beat_chords.append(chord)
        beat_confidences.append(confidence)

    beat_chords = smooth_chords(beat_chords)

    markers: list[dict[str, Any]] = []

    last_chord: str | None = None
    last_marker_beat_index = -999

    min_hold_beats = 2 if mode == "advanced" else 4

    for index, chord in enumerate(beat_chords):
        if chord is None:
            continue

        if chord == last_chord:
            continue

        if index - last_marker_beat_index < min_hold_beats:
            continue

        start_time = float(beat_times[index])
        time_ms = int(start_time * 1000)

        beat_number = index + 1
        bar_number = int(index / max(beats_per_bar, 1)) + 1
        beat_in_bar = ((beat_number - 1) % max(beats_per_bar, 1)) + 1

        markers.append(
            {
                "id": f"audio_{index}_{time_ms}",
                "timeMs": time_ms,
                "chord": chord,
                "note": estimate_section(bar_number) if beat_in_bar == 1 else "",
                "confidence": round(float(beat_confidences[index]), 3),
                "bar": bar_number,
                "beat": beat_in_bar,
            }
        )

        last_chord = chord
        last_marker_beat_index = index

    return {
        "durationMs": int(duration * 1000),
        "detectedBpm": round(tempo_value),
        "beatsPerBar": beats_per_bar,
        "mode": mode,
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
    mode: str = Form("worship"),
):
    suffix = Path(file.filename or "audio.mp3").suffix or ".mp3"

    with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as temp:
        temp_path = temp.name
        temp.write(await file.read())

    try:
        safe_bpm = bpm if 40 <= bpm <= 220 else 72
        safe_beats_per_bar = beatsPerBar if 2 <= beatsPerBar <= 12 else 4
        safe_mode = mode.lower().strip()

        if safe_mode not in {"simple", "worship", "advanced"}:
            safe_mode = "worship"

        result = analyze_audio_file(
            temp_path,
            fallback_bpm=safe_bpm,
            beats_per_bar=safe_beats_per_bar,
            mode=safe_mode,
        )

        result["songUid"] = songUid

        print(
            f"Analyzed songUid={songUid or '-'} | "
            f"mode={safe_mode} | "
            f"durationMs={result.get('durationMs')} | "
            f"detectedBpm={result.get('detectedBpm')} | "
            f"markers={len(result.get('markers', []))}"
        )

        return JSONResponse(result)

    except Exception as error:
        print(f"Analyzer error: {error}")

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