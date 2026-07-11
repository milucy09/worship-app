from __future__ import annotations

import math
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Optional

import numpy as np

NOTE_NAMES_SHARP = [
    "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B",
]

FLAT_TO_SHARP = {
    "Cb": "B", "Db": "C#", "Eb": "D#", "Fb": "E", "Gb": "F#", "Ab": "G#", "Bb": "A#",
    "E#": "F", "B#": "C",
}

COMMON_MAJOR_PROGRESSIONS = [
    [0, 7, 9, 5],   # I V vi IV
    [0, 5, 7, 0],   # I IV V I
    [9, 5, 0, 7],   # vi IV I V
    [0, 7, 5, 0],   # I V IV I
]

COMMON_MINOR_PROGRESSIONS = [
    [0, 8, 3, 10],  # i VI III VII
    [0, 3, 10, 8],  # i III VII VI
    [0, 8, 10, 0],  # i VI VII i
]

_MAJOR_PROFILE = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88], dtype=np.float64)
_MINOR_PROFILE = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17], dtype=np.float64)


@dataclass(frozen=True)
class ChordEvent:
    start: float
    chord: str
    confidence: int
    source: str


def analyze_audio_file(
    audio_path: Path,
    song_uid: str,
    key_hint: str,
    bpm_hint: Optional[float],
    beats_per_bar: int,
    worship_clean_mode: bool,
    high_confidence: int,
    force_bpm_detection: bool = True,
) -> dict[str, Any]:
    """Phase 4H Render-safe analyzer.

    This still avoids heavy librosa/numba, but it now detects BPM/key from audio
    with NumPy before creating the timeline. It is designed to return a useful
    editable draft instead of HTTP 500/502 on Render.
    """

    hint_bpm = _valid_bpm(bpm_hint)
    fallback_bpm = hint_bpm or 72.0
    input_beats_per_bar = max(1, min(12, int(beats_per_bar or 4)))
    key_hint_clean = _normalize_key(key_hint)

    audio, sample_rate, duration_ms, decode_note = _load_audio_light(audio_path)

    if audio is None or sample_rate <= 0:
        return build_fallback_result(
            song_uid=song_uid,
            key_hint=key_hint_clean,
            bpm_hint=fallback_bpm,
            beats_per_bar=input_beats_per_bar,
            worship_clean_mode=worship_clean_mode,
            high_confidence=high_confidence,
            duration_ms=duration_ms,
            warning=decode_note,
        )

    duration_sec = max(1.0, duration_ms / 1000.0)

    detected_bpm, tempo_confidence, tempo_note = _estimate_bpm_numpy(
        audio=audio,
        sample_rate=sample_rate,
        bpm_hint=hint_bpm,
    )

    if detected_bpm is not None and (force_bpm_detection or hint_bpm is None):
        bpm = detected_bpm
    elif detected_bpm is not None and hint_bpm is not None:
        # Prefer audio when it is clearly different and has enough confidence.
        bpm_gap = abs(detected_bpm - hint_bpm)
        bpm = detected_bpm if tempo_confidence >= 0.38 and bpm_gap >= 5.0 else hint_bpm
    else:
        bpm = fallback_bpm

    global_chroma = _extract_chroma(
        audio=audio,
        sample_rate=sample_rate,
        start_sec=0.0,
        end_sec=duration_sec,
        max_seconds=90.0,
    )
    detected_key, key_confidence = _estimate_key_from_chroma(global_chroma, key_hint_clean)
    key = detected_key if key_confidence >= 52 else key_hint_clean

    detected_beats_per_bar, meter_confidence = _estimate_meter_numpy(
        audio=audio,
        sample_rate=sample_rate,
        bpm=bpm,
        fallback=input_beats_per_bar,
    )
    beats_per_bar = detected_beats_per_bar

    first_beat_sec, timing_confidence = _estimate_timing_sync_numpy(
        audio=audio,
        sample_rate=sample_rate,
        bpm=bpm,
        beats_per_bar=beats_per_bar,
    )
    beat_duration_sec = 60.0 / max(1.0, bpm)
    bar_duration_sec = beat_duration_sec * max(1, beats_per_bar)

    events = _analyze_bar_chords_numpy(
        audio=audio,
        sample_rate=sample_rate,
        duration_sec=duration_sec,
        key_hint=key,
        bpm=bpm,
        beats_per_bar=beats_per_bar,
        worship_clean_mode=worship_clean_mode,
        high_confidence=high_confidence,
        grid_start_sec=first_beat_sec,
    )

    if not events:
        events = _build_progression_events(
            key_hint=key,
            duration_sec=duration_sec,
            bpm=bpm,
            beats_per_bar=beats_per_bar,
            source="Server Phase4H Fallback",
            confidence=64,
            grid_start_sec=first_beat_sec,
        )

    events = _smooth_low_confidence(events, key_hint=key)
    markers = _events_to_markers(
        events=_merge_repeated_events(events),
        song_uid=song_uid,
        bpm=bpm,
        high_confidence=high_confidence,
    )
    bars = _estimate_bars(duration_sec, bpm, beats_per_bar)

    return {
        "ok": True,
        "mode": "server_v4h_accuracy_tuned",
        "engine": "phase4h_numpy_fft_bpm_key_chroma",
        "durationMs": duration_ms,
        "analyzedDurationMs": duration_ms,
        "detectedBpm": round(bpm, 2),
        "timelineBpm": round(bpm, 2),
        "rawBpm": round(detected_bpm or fallback_bpm, 2),
        "bpmCandidates": [round(value, 2) for value in _bpm_family(bpm)],
        "estimatedBars": bars,
        "detectedKey": key,
        "keyConfidence": int(round(key_confidence)),
        "beatConfidence": int(round(max(50.0, min(96.0, tempo_confidence * 100.0)))),
        "beatsPerBar": beats_per_bar,
        "detectedBeatsPerBar": beats_per_bar,
        "detectedTimeSignature": f"{beats_per_bar}/4",
        "firstBeatMs": int(round(first_beat_sec * 1000.0)),
        "gridStartMs": int(round(first_beat_sec * 1000.0)),
        "beatMs": round(beat_duration_sec * 1000.0, 2),
        "barMs": round(bar_duration_sec * 1000.0, 2),
        "timingConfidence": int(round(timing_confidence * 100.0)),
        "meterConfidence": int(round(meter_confidence * 100.0)),
        "highConfidence": high_confidence,
        "markers": markers,
        "notes": [
            "Phase 4H analyzer used.",
            decode_note,
            tempo_note,
            "BPM/key/meter are detected from the audio before chord alignment.",
            "This is still a draft timeline. Verify/correct chords in the app.",
        ],
    }


def build_fallback_result(
    song_uid: str,
    key_hint: str,
    bpm_hint: Optional[float],
    beats_per_bar: int,
    worship_clean_mode: bool,
    high_confidence: int,
    duration_ms: int = 0,
    warning: str = "Safe fallback timeline returned.",
) -> dict[str, Any]:
    bpm = _valid_bpm(bpm_hint) or 72.0
    beats_per_bar = max(1, min(12, int(beats_per_bar or 4)))

    if duration_ms <= 0:
        duration_sec = (80 * beats_per_bar * 60.0) / max(1.0, bpm)
        duration_ms = int(round(duration_sec * 1000.0))
    else:
        duration_sec = duration_ms / 1000.0

    key = _normalize_key(key_hint)
    events = _build_progression_events(
        key_hint=key,
        duration_sec=duration_sec,
        bpm=bpm,
        beats_per_bar=beats_per_bar,
        source="Server Safe Fallback",
        confidence=62,
    )

    markers = _events_to_markers(
        events=events,
        song_uid=song_uid,
        bpm=bpm,
        high_confidence=high_confidence,
    )

    return {
        "ok": True,
        "mode": "server_v4h_safe_fallback",
        "engine": "safe_worship_progression_fallback",
        "durationMs": duration_ms,
        "analyzedDurationMs": duration_ms,
        "detectedBpm": round(bpm, 2),
        "timelineBpm": round(bpm, 2),
        "rawBpm": round(bpm, 2),
        "bpmCandidates": [round(bpm, 2)],
        "estimatedBars": _estimate_bars(duration_sec, bpm, beats_per_bar),
        "detectedKey": key,
        "keyConfidence": 45,
        "beatConfidence": 50,
        "beatsPerBar": beats_per_bar,
        "detectedBeatsPerBar": beats_per_bar,
        "detectedTimeSignature": f"{beats_per_bar}/4",
        "firstBeatMs": 0,
        "gridStartMs": 0,
        "beatMs": round((60.0 / max(1.0, bpm)) * 1000.0, 2),
        "barMs": round((60.0 / max(1.0, bpm)) * beats_per_bar * 1000.0, 2),
        "timingConfidence": 45,
        "meterConfidence": 50,
        "highConfidence": high_confidence,
        "markers": markers,
        "notes": [
            warning,
            "Server returned a safe draft progression instead of HTTP 500.",
            "Verify/correct chords in the app to train learning memory.",
        ],
    }


def _load_audio_light(audio_path: Path) -> tuple[Optional[np.ndarray], int, int, str]:
    try:
        import soundfile as sf
    except Exception as error:
        return None, 0, 0, f"soundfile is not available: {error}"

    max_seconds = float(os.environ.get("ANALYZER_MAX_SECONDS", "420"))
    target_rate = int(os.environ.get("ANALYZER_TARGET_RATE", "11025"))

    try:
        info = sf.info(str(audio_path))
        source_rate = int(info.samplerate or target_rate)
        source_frames = int(info.frames or 0)
        source_duration = source_frames / float(source_rate) if source_rate > 0 else 0.0

        read_frames = source_frames
        if max_seconds > 0 and source_rate > 0:
            read_frames = min(source_frames, int(max_seconds * source_rate))

        data, sr = sf.read(
            str(audio_path),
            frames=read_frames if read_frames > 0 else -1,
            dtype="float32",
            always_2d=True,
        )

        if data.size == 0:
            return None, 0, int(round(source_duration * 1000.0)), "Audio decoded but no samples were found."

        mono = np.mean(data, axis=1).astype(np.float32)
        mono = np.nan_to_num(mono, nan=0.0, posinf=0.0, neginf=0.0)

        peak = float(np.max(np.abs(mono))) if mono.size else 0.0
        if peak > 0:
            mono = mono / peak

        if sr > target_rate and target_rate > 0:
            step = max(1, int(round(sr / target_rate)))
            # Average-pool downsample so transients survive better than plain slicing.
            usable = (len(mono) // step) * step
            if usable > step:
                mono = mono[:usable].reshape(-1, step).mean(axis=1).astype(np.float32)
                sr = int(round(sr / step))
            else:
                mono = mono[::step]
                sr = int(round(sr / step))

        duration_sec = source_duration if source_duration > 0 else len(mono) / float(sr)
        duration_ms = int(round(duration_sec * 1000.0))

        return mono.astype(np.float32), int(sr), duration_ms, "Audio decoded with soundfile + NumPy."

    except Exception as error:
        return None, 0, 0, f"Audio decode failed, fallback used: {error}"


def _estimate_bpm_numpy(
    audio: np.ndarray,
    sample_rate: int,
    bpm_hint: Optional[float],
) -> tuple[Optional[float], float, str]:
    if audio.size < sample_rate * 8:
        return bpm_hint, 0.50 if bpm_hint else 0.0, "Audio too short for confident BPM detection."

    hop = max(128, int(sample_rate * 0.046))  # around 46ms
    frame = hop * 2
    if audio.size < frame * 4:
        return bpm_hint, 0.50 if bpm_hint else 0.0, "Not enough samples for BPM detection."

    max_samples = min(audio.size, int(sample_rate * 150))
    y = audio[:max_samples]

    rms = []
    for start in range(0, len(y) - frame, hop):
        seg = y[start:start + frame]
        rms.append(float(np.sqrt(np.mean(seg * seg)) + 1e-9))

    env = np.asarray(rms, dtype=np.float64)
    if env.size < 16:
        return bpm_hint, 0.50 if bpm_hint else 0.0, "BPM envelope too small."

    env = np.log1p(env * 12.0)
    env = env - np.median(env)
    novelty = np.maximum(0.0, np.diff(env, prepend=env[0]))
    if float(np.max(novelty)) <= 1e-9:
        return bpm_hint, 0.50 if bpm_hint else 0.0, "BPM novelty was flat."

    novelty = novelty / max(1e-9, float(np.max(novelty)))
    novelty = _moving_average(novelty, 5)

    frame_rate = sample_rate / float(hop)
    min_bpm = float(os.environ.get("ANALYZER_MIN_BPM", "50"))
    max_bpm = float(os.environ.get("ANALYZER_MAX_BPM", "180"))

    candidates: list[tuple[float, float]] = []
    for bpm_x10 in range(int(min_bpm * 10), int(max_bpm * 10) + 1):
        bpm = bpm_x10 / 10.0
        lag = int(round((60.0 / bpm) * frame_rate))
        if lag < 2 or lag >= novelty.size - 4:
            continue
        score = float(np.dot(novelty[:-lag], novelty[lag:])) / float(novelty.size - lag)

        # Gentle preference for the same tempo family as the song hint without locking to it.
        if bpm_hint:
            family_gap = min(abs(bpm - f) for f in _bpm_family(bpm_hint) if 45 <= f <= 220)
            score *= 1.0 + max(0.0, 0.10 - family_gap / 400.0)

        candidates.append((score, bpm))

    if not candidates:
        return bpm_hint, 0.50 if bpm_hint else 0.0, "No BPM candidates found."

    candidates.sort(reverse=True, key=lambda item: item[0])
    best_score, best_bpm = candidates[0]
    second_score = candidates[1][0] if len(candidates) > 1 else best_score * 0.7
    score_gap = max(0.0, best_score - second_score)
    score_norm = best_score / max(1e-9, float(np.mean([c[0] for c in candidates[:20]]) or best_score))
    confidence = max(0.35, min(0.96, 0.48 + score_gap * 18.0 + (score_norm - 1.0) * 0.20))

    best_bpm = _normalize_detected_bpm(best_bpm)
    return best_bpm, confidence, f"Detected BPM {best_bpm:.1f} with {int(confidence * 100)}% tempo confidence."


def _normalize_detected_bpm(bpm: float) -> float:
    value = float(bpm)
    while value < 58.0:
        value *= 2.0
    while value > 176.0:
        value /= 2.0
    return max(35.0, min(240.0, value))


def _bpm_family(bpm: float) -> list[float]:
    return [bpm / 2.0, bpm, bpm * 2.0]


def _moving_average(values: np.ndarray, window: int) -> np.ndarray:
    if window <= 1 or values.size < window:
        return values
    kernel = np.ones(window, dtype=np.float64) / float(window)
    return np.convolve(values, kernel, mode="same")


def _estimate_meter_numpy(
    audio: np.ndarray,
    sample_rate: int,
    bpm: float,
    fallback: int,
) -> tuple[int, float]:
    fallback = fallback if fallback in {3, 4, 6} else 4
    if audio.size < sample_rate * 12 or bpm <= 0:
        return fallback, 0.50

    hop = max(128, int(sample_rate * 0.05))
    frame = hop * 2
    max_samples = min(audio.size, int(sample_rate * 150))
    y = audio[:max_samples]

    env = []
    for start in range(0, len(y) - frame, hop):
        seg = y[start:start + frame]
        env.append(float(np.sqrt(np.mean(seg * seg)) + 1e-9))
    envelope = np.asarray(env, dtype=np.float64)
    if envelope.size < 16:
        return fallback, 0.50
    envelope = _moving_average(envelope / max(1e-9, float(np.max(envelope))), 3)

    frame_rate = sample_rate / float(hop)
    beat_frames = max(1, int(round((60.0 / bpm) * frame_rate)))
    if beat_frames <= 1:
        return fallback, 0.50

    meter_scores: dict[int, float] = {}
    for meter in (3, 4, 6):
        bar_frames = beat_frames * meter
        if bar_frames >= envelope.size:
            continue
        downbeats = []
        weakbeats = []
        for start in range(0, envelope.size - bar_frames, bar_frames):
            downbeats.append(float(np.max(envelope[start:start + max(1, beat_frames // 2)])))
            for beat in range(1, meter):
                pos = start + beat * beat_frames
                weakbeats.append(float(np.max(envelope[pos:pos + max(1, beat_frames // 2)])))
        if not downbeats or not weakbeats:
            continue
        meter_scores[meter] = float(np.mean(downbeats)) / max(1e-6, float(np.mean(weakbeats)))

    if not meter_scores:
        return fallback, 0.50

    chosen = max(meter_scores, key=meter_scores.get)
    best = meter_scores[chosen]
    other = max([v for k, v in meter_scores.items() if k != chosen] or [1.0])

    # Worship songs are most often 4/4. Only switch to 3/4 or 6/8 if clear.
    if chosen != fallback and best < other * 1.08:
        return fallback, 0.55

    confidence = max(0.50, min(0.90, 0.55 + (best - other) * 0.18))
    return int(chosen), confidence



def _estimate_timing_sync_numpy(
    audio: np.ndarray,
    sample_rate: int,
    bpm: float,
    beats_per_bar: int,
) -> tuple[float, float]:
    """Return first beat/downbeat offset in seconds and confidence 0..1.

    This is a lightweight Chordify-style timing map helper. It does not copy
    Chordify. It uses a simple RMS/onset envelope and the detected BPM to find
    the first strong beat near the start of the song, then Flutter snaps chord
    blocks to this grid.
    """
    if audio.size == 0 or sample_rate <= 0 or bpm <= 0:
        return 0.0, 0.45

    y = np.asarray(audio, dtype=np.float64)
    if y.size < sample_rate:
        return 0.0, 0.45

    hop = max(256, int(sample_rate * 0.025))
    frame = max(hop * 2, int(sample_rate * 0.070))
    limit = min(y.size, int(sample_rate * 12.0))
    env: list[float] = []
    times: list[float] = []

    previous = 0.0
    for start in range(0, max(1, limit - frame), hop):
        seg = y[start:start + frame]
        energy = float(np.sqrt(np.mean(seg * seg)) + 1e-9)
        onset = max(0.0, energy - previous)
        previous = energy
        env.append(onset)
        times.append(start / float(sample_rate))

    if len(env) < 8:
        return 0.0, 0.45

    arr = np.asarray(env, dtype=np.float64)
    arr = _moving_average(arr, 3)
    max_env = float(np.max(arr))
    if max_env <= 1e-9:
        return 0.0, 0.45
    arr = arr / max_env

    beat_sec = 60.0 / max(1.0, bpm)
    search_until = min(len(arr), int((8.0 * sample_rate) / hop))
    threshold = max(0.28, float(np.percentile(arr[:search_until], 78)))

    best_index = 0
    best_score = -1.0
    for index in range(search_until):
        value = float(arr[index])
        if value < threshold:
            continue
        time = times[index]
        early_bonus = max(0.0, 1.0 - time / 8.0) * 0.18
        score = value + early_bonus
        if score > best_score:
            best_score = score
            best_index = index

    first_peak_sec = times[best_index] if best_score >= 0 else 0.0

    # Keep the grid start close to the song start. If the first clear hit is not
    # beat 1, fold it back into the tempo period so Flutter can still highlight
    # the correct beat grid from the beginning.
    if first_peak_sec > beat_sec * 1.35:
        first_peak_sec = first_peak_sec % beat_sec

    first_peak_sec = max(0.0, min(12.0, first_peak_sec))
    confidence = max(0.45, min(0.95, 0.52 + max(0.0, best_score) * 0.32))
    return first_peak_sec, confidence


def _analyze_bar_chords_numpy(
    audio: np.ndarray,
    sample_rate: int,
    duration_sec: float,
    key_hint: str,
    bpm: float,
    beats_per_bar: int,
    worship_clean_mode: bool,
    high_confidence: int,
    grid_start_sec: float = 0.0,
) -> list[ChordEvent]:
    bar_duration = (60.0 / max(1.0, bpm)) * beats_per_bar
    grid_start_sec = max(0.0, min(max(0.0, duration_sec - 0.25), float(grid_start_sec or 0.0)))
    total_bars = min(240, max(1, int(math.ceil((duration_sec - grid_start_sec) / bar_duration)) + 1))

    events: list[ChordEvent] = []
    previous_chord = ""

    for bar_index in range(total_bars):
        start = grid_start_sec + bar_index * bar_duration
        if start >= duration_sec:
            break
        end = min(duration_sec, start + bar_duration)
        chord, confidence = _estimate_chord_for_range(
            audio=audio,
            sample_rate=sample_rate,
            start_sec=start,
            end_sec=end,
            key_hint=key_hint,
            worship_clean_mode=worship_clean_mode,
            previous_chord=previous_chord,
        )

        if not chord or chord == "N":
            chord = _progression_chord_for_bar(key_hint, bar_index)
            confidence = 58

        confidence = _key_confidence_boost(chord, key_hint, confidence, high_confidence)
        previous_chord = chord

        events.append(
            ChordEvent(
                start=start,
                chord=chord,
                confidence=confidence,
                source="Server Phase4H Draft",
            )
        )

    return events


def _estimate_chord_for_range(
    audio: np.ndarray,
    sample_rate: int,
    start_sec: float,
    end_sec: float,
    key_hint: str,
    worship_clean_mode: bool,
    previous_chord: str,
) -> tuple[str, int]:
    chroma = _extract_chroma(
        audio=audio,
        sample_rate=sample_rate,
        start_sec=start_sec,
        end_sec=end_sec,
        max_seconds=6.0,
    )

    if float(np.sum(chroma)) <= 1e-9:
        return "N", 35

    candidates: list[tuple[float, str]] = []
    for root in range(12):
        root_name = NOTE_NAMES_SHARP[root]
        candidates.append((_chord_score(chroma, root, [0, 4, 7], key_hint, previous_chord, root_name), root_name))
        candidates.append((_chord_score(chroma, root, [0, 3, 7], key_hint, previous_chord, f"{root_name}m"), f"{root_name}m"))
        candidates.append((_chord_score(chroma, root, [0, 4, 7, 10], key_hint, previous_chord, f"{root_name}7") - 0.03, f"{root_name}7"))
        candidates.append((_chord_score(chroma, root, [0, 3, 7, 10], key_hint, previous_chord, f"{root_name}m7") - 0.03, f"{root_name}m7"))
        candidates.append((_chord_score(chroma, root, [0, 5, 7], key_hint, previous_chord, f"{root_name}sus4") - 0.06, f"{root_name}sus4"))
        candidates.append((_chord_score(chroma, root, [0, 2, 7], key_hint, previous_chord, f"{root_name}sus2") - 0.06, f"{root_name}sus2"))

    candidates.sort(key=lambda item: item[0], reverse=True)
    best_score, chord = candidates[0]
    second_score = candidates[1][0] if len(candidates) > 1 else best_score - 0.1
    margin = max(0.0, best_score - second_score)
    confidence = int(max(46, min(94, 54 + margin * 115 + best_score * 8)))

    chord = _worship_clean_chord(chord) if worship_clean_mode else _normalize_chord_label(chord)
    return chord, confidence


def _extract_chroma(
    audio: np.ndarray,
    sample_rate: int,
    start_sec: float,
    end_sec: float,
    max_seconds: float,
) -> np.ndarray:
    start_i = max(0, int(start_sec * sample_rate))
    end_i = min(len(audio), int(end_sec * sample_rate))
    if end_i <= start_i:
        return np.zeros(12, dtype=np.float64)

    segment = audio[start_i:end_i].astype(np.float32)
    if segment.size < 1024:
        return np.zeros(12, dtype=np.float64)

    max_len = min(segment.size, int(sample_rate * max_seconds))
    if max_len < segment.size:
        # Use the middle of the range to avoid transition noise at bar boundaries.
        offset = max(0, (segment.size - max_len) // 2)
        segment = segment[offset:offset + max_len]

    energy = float(np.sqrt(np.mean(segment * segment)))
    if energy < 0.004:
        return np.zeros(12, dtype=np.float64)

    # Analyze several small windows and sum chroma. This is more stable than one long FFT.
    win = min(max(2048, _next_power_of_two(sample_rate // 2)), 8192)
    hop = max(512, win // 2)
    if segment.size < win:
        win = _next_power_of_two(segment.size)
        hop = max(256, win // 2)

    chroma = np.zeros(12, dtype=np.float64)
    for start in range(0, max(1, segment.size - win + 1), hop):
        frame = segment[start:start + win]
        if frame.size < 1024:
            continue
        window = np.hanning(frame.size).astype(np.float32)
        spectrum = np.abs(np.fft.rfft(frame * window))
        freqs = np.fft.rfftfreq(frame.size, d=1.0 / sample_rate)
        chroma += _spectrum_to_chroma(freqs, spectrum)

    if float(np.sum(chroma)) <= 1e-9:
        return chroma

    chroma = np.sqrt(chroma)
    chroma = chroma / max(1e-9, float(np.max(chroma)))
    return chroma


def _next_power_of_two(value: int) -> int:
    value = max(1, int(value))
    return 1 << (value - 1).bit_length()


def _spectrum_to_chroma(freqs: np.ndarray, spectrum: np.ndarray) -> np.ndarray:
    chroma = np.zeros(12, dtype=np.float64)
    mask = (freqs >= 70.0) & (freqs <= 1800.0)
    for freq, magnitude in zip(freqs[mask], spectrum[mask]):
        if magnitude <= 0:
            continue
        midi = int(round(69 + 12 * math.log2(float(freq) / 440.0)))
        # Log compression reduces over-dominant bass/drums.
        weight = math.log1p(float(magnitude))
        if freq < 130.0:
            weight *= 0.72
        elif freq > 900.0:
            weight *= 0.82
        chroma[midi % 12] += weight
    return chroma


def _estimate_key_from_chroma(chroma: np.ndarray, key_hint: str) -> tuple[str, float]:
    if float(np.sum(chroma)) <= 1e-9:
        return _normalize_key(key_hint), 45.0

    chroma_norm = chroma / max(1e-9, float(np.linalg.norm(chroma)))
    major = _MAJOR_PROFILE / float(np.linalg.norm(_MAJOR_PROFILE))
    minor = _MINOR_PROFILE / float(np.linalg.norm(_MINOR_PROFILE))

    candidates: list[tuple[float, str]] = []
    for root in range(12):
        candidates.append((float(np.dot(chroma_norm, np.roll(major, root))), NOTE_NAMES_SHARP[root]))
        candidates.append((float(np.dot(chroma_norm, np.roll(minor, root))), f"{NOTE_NAMES_SHARP[root]}m"))

    hint = _normalize_key(key_hint)
    candidates = [(score + (0.025 if key == hint else 0.0), key) for score, key in candidates]
    candidates.sort(key=lambda item: item[0], reverse=True)
    best_score, key = candidates[0]
    second_score = candidates[1][0] if len(candidates) > 1 else best_score - 0.05
    margin = max(0.0, best_score - second_score)
    confidence = max(45.0, min(94.0, 50.0 + margin * 210.0 + best_score * 10.0))
    return key, confidence


def _chord_score(
    chroma: np.ndarray,
    root: int,
    intervals: list[int],
    key_hint: str,
    previous_chord: str,
    chord_label: str,
) -> float:
    template = np.zeros(12, dtype=np.float64)
    weights = [1.00, 0.82, 0.76, 0.52]
    for i, interval in enumerate(intervals):
        template[(root + interval) % 12] = weights[min(i, len(weights) - 1)]

    chord_tones = set((root + interval) % 12 for interval in intervals)
    non_chord_energy = float(sum(chroma[index] for index in range(12) if index not in chord_tones)) / 12.0

    template = template / max(1e-9, float(np.linalg.norm(template)))
    chroma_norm = chroma / max(1e-9, float(np.linalg.norm(chroma)))
    score = float(np.dot(chroma_norm, template)) - non_chord_energy * 0.20

    score += _diatonic_boost(chord_label, key_hint)
    if previous_chord and _same_basic_chord(previous_chord, chord_label):
        score += 0.025
    return score


def _diatonic_boost(chord: str, key_hint: str) -> float:
    key_root = _note_index(_key_root(key_hint))
    chord_root = _note_index(_root_from_chord(chord))
    if key_root is None or chord_root is None:
        return 0.0
    degree = (chord_root - key_root) % 12
    if degree in {0, 5, 7}:
        return 0.075
    if degree in {2, 4, 9}:
        return 0.045
    if degree in {10, 11}:
        return 0.018
    return -0.035


def _same_basic_chord(first: str, second: str) -> bool:
    return _normalize_chord_basic(first) == _normalize_chord_basic(second)


def _normalize_chord_basic(chord: str) -> str:
    normalized = _normalize_chord_label(chord)
    root = _root_from_chord(normalized)
    suffix = normalized[len(root):].lower()
    return f"{root}m" if suffix.startswith("m") and not suffix.startswith("maj") else root


def _build_progression_events(key_hint: str, duration_sec: float, bpm: float, beats_per_bar: int, source: str, confidence: int, grid_start_sec: float = 0.0) -> list[ChordEvent]:
    bar_duration = (60.0 / max(1.0, bpm)) * max(1, beats_per_bar)
    grid_start_sec = max(0.0, min(max(0.0, duration_sec - 0.25), float(grid_start_sec or 0.0)))
    total_bars = min(240, max(1, int(math.ceil((duration_sec - grid_start_sec) / bar_duration)) + 1))
    events: list[ChordEvent] = []
    for bar_index in range(total_bars):
        start = grid_start_sec + bar_index * bar_duration
        if start >= duration_sec:
            break
        events.append(
            ChordEvent(
                start=start,
                chord=_progression_chord_for_bar(key_hint, bar_index),
                confidence=confidence,
                source=source,
            )
        )
    return events


def _progression_chord_for_bar(key_hint: str, bar_index: int) -> str:
    key = _normalize_key(key_hint)
    root = _key_root(key)
    root_index = _note_index(root) or 0
    minor = key.lower().endswith("m")

    progression = COMMON_MINOR_PROGRESSIONS[bar_index // 16 % len(COMMON_MINOR_PROGRESSIONS)] if minor else COMMON_MAJOR_PROGRESSIONS[bar_index // 16 % len(COMMON_MAJOR_PROGRESSIONS)]
    degree = progression[bar_index % len(progression)]
    chord_root = _note_name(root_index + degree)

    if minor:
        return f"{chord_root}m" if degree == 0 else chord_root
    if degree in {2, 4, 9}:
        return f"{chord_root}m"
    return chord_root


def _smooth_low_confidence(events: list[ChordEvent], key_hint: str) -> list[ChordEvent]:
    if len(events) < 5:
        return events

    output = list(events)
    for index in range(1, len(events) - 1):
        previous = output[index - 1]
        current = output[index]
        next_event = events[index + 1]

        if previous.chord == next_event.chord and current.chord != previous.chord and current.confidence < 76:
            output[index] = ChordEvent(start=current.start, chord=previous.chord, confidence=max(current.confidence, 72), source=current.source)
            continue

        if current.confidence < 62 and _diatonic_boost(current.chord, key_hint) < 0 and previous.chord:
            output[index] = ChordEvent(start=current.start, chord=previous.chord, confidence=65, source=current.source)

    return output


def _merge_repeated_events(events: list[ChordEvent]) -> list[ChordEvent]:
    output: list[ChordEvent] = []
    for event in sorted(events, key=lambda item: item.start):
        if not event.chord or event.chord.upper() == "N":
            continue
        if output and output[-1].chord == event.chord:
            previous = output[-1]
            output[-1] = ChordEvent(start=previous.start, chord=previous.chord, confidence=max(previous.confidence, event.confidence), source=previous.source)
            continue
        output.append(event)
    return output


def _events_to_markers(events: list[ChordEvent], song_uid: str, bpm: float, high_confidence: int) -> list[dict[str, Any]]:
    markers: list[dict[str, Any]] = []
    for index, event in enumerate(events):
        confidence = max(1, min(99, int(event.confidence)))
        if index + 1 < len(events):
            duration_ms = max(1, int(round((events[index + 1].start - event.start) * 1000)))
        else:
            duration_ms = max(1, int(round((60.0 / max(1.0, bpm)) * 1000)))
        if confidence >= high_confidence:
            status = "High Confidence"
        elif confidence >= 70:
            status = "Draft"
        else:
            status = "Needs Review"
        markers.append({
            "id": f"server_4h_{_safe_id(song_uid)}_{index}_{int(event.start * 1000)}",
            "timeMs": int(round(event.start * 1000)),
            "chord": event.chord,
            "note": f"{status} • {confidence}% • {event.source} • BPM {bpm:.1f}",
            "durationMs": duration_ms,
            "confidence": confidence,
            "source": event.source,
        })
    if not markers:
        markers.append({"id": f"server_4h_{_safe_id(song_uid)}_0_0", "timeMs": 0, "chord": _normalize_key("C"), "note": "Safe fallback marker", "confidence": 50, "source": "Server Safe Fallback"})
    return markers


def _key_confidence_boost(chord: str, key_hint: str, confidence: int, high_confidence: int) -> int:
    key_root = _note_index(_key_root(key_hint))
    chord_root = _note_index(_root_from_chord(chord))
    if key_root is None or chord_root is None:
        return confidence
    degree = (chord_root - key_root) % 12
    if degree in {0, 5, 7}:
        confidence = max(confidence, min(88, high_confidence - 2))
    elif degree in {2, 4, 9}:
        confidence = max(confidence, 74)
    return min(98, confidence)


def _estimate_bars(duration_sec: float, bpm: float, beats_per_bar: int) -> int:
    if bpm <= 0 or beats_per_bar <= 0:
        return 0
    return int(math.ceil((duration_sec / 60.0 * bpm) / beats_per_bar))


def _valid_bpm(value: Optional[float]) -> Optional[float]:
    if value is None:
        return None
    try:
        bpm = float(value)
    except Exception:
        return None
    if not math.isfinite(bpm):
        return None
    if 35.0 <= bpm <= 240.0:
        return bpm
    return None


def _normalize_key(value: str) -> str:
    clean = (value or "").strip().replace("♯", "#").replace("♭", "b")
    if not clean:
        return "C"
    minor = clean.lower().endswith("m")
    root = clean[:-1] if minor else clean
    root = _normalize_note_name(root)
    return f"{root}m" if minor else root


def _normalize_note_name(value: str) -> str:
    clean = (value or "").strip().replace("♯", "#").replace("♭", "b")
    if not clean:
        return "C"
    root = clean[0].upper() + clean[1:]
    return FLAT_TO_SHARP.get(root, root)


def _normalize_chord_label(value: str) -> str:
    clean = (value or "").strip().replace("♯", "#").replace("♭", "b")
    if not clean or clean.upper() in {"N", "NO CHORD", "NONE"}:
        return "N"
    if "/" in clean:
        main, bass = clean.split("/", 1)
        main = _normalize_chord_label(main)
        bass = _normalize_note_name(bass)
        return f"{main}/{bass}" if main != "N" else "N"
    match = _chord_match(clean)
    if not match:
        return clean
    root, suffix = match
    lower = suffix.lower().replace(" ", "")
    if lower in {"min", "minor"}:
        suffix = "m"
    elif lower in {"maj", "major"}:
        suffix = ""
    elif lower in {"min7", "minor7"}:
        suffix = "m7"
    return f"{root}{suffix}"


def _worship_clean_chord(chord: str) -> str:
    normalized = _normalize_chord_label(chord)
    if normalized == "N":
        return normalized
    slash = ""
    main = normalized
    if "/" in normalized:
        main, bass = normalized.split("/", 1)
        slash = f"/{_normalize_note_name(bass)}"
    match = _chord_match(main)
    if not match:
        return normalized
    root, suffix = match
    lower = suffix.lower().replace(" ", "")
    if lower in {"add9", "add2", "sus", "sus2", "sus4", "maj9"}:
        return f"{root}{slash}"
    if lower in {"m7", "min7", "minor7", "m9", "m11"}:
        return f"{root}m{slash}"
    if lower in {"7", "9", "11", "13"}:
        return f"{root}{slash}"
    return f"{root}{suffix}{slash}"


def _chord_match(value: str) -> Optional[tuple[str, str]]:
    import re
    match = re.match(r"^([A-Ga-g](?:#|b)?)(.*)$", (value or "").strip())
    if not match:
        return None
    return _normalize_note_name(match.group(1)), match.group(2) or ""


def _root_from_chord(chord: str) -> str:
    match = _chord_match((chord or "").split("/")[0])
    return match[0] if match else "C"


def _key_root(key: str) -> str:
    clean = _normalize_key(key)
    return clean[:-1] if clean.endswith("m") and len(clean) > 1 else clean


def _note_index(note: str) -> Optional[int]:
    clean = _normalize_note_name(note)
    try:
        return NOTE_NAMES_SHARP.index(clean)
    except ValueError:
        return None


def _note_name(index: int) -> str:
    return NOTE_NAMES_SHARP[index % 12]


def _safe_id(value: str) -> str:
    import re
    clean = re.sub(r"[^a-zA-Z0-9_#-]+", "_", value or "song")
    return clean.strip("_") or "song"
