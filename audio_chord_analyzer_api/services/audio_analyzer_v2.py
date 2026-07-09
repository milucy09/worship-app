from __future__ import annotations

import math
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable, Optional

import numpy as np

NOTE_NAMES_SHARP = [
    "C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B",
]

FLAT_TO_SHARP = {
    "Cb": "B", "Db": "C#", "Eb": "D#", "Fb": "E", "Gb": "F#", "Ab": "G#", "Bb": "A#",
    "E#": "F", "B#": "C",
}

DIATONIC_MAJOR = {
    0: ("", 98),     # I
    2: ("m", 86),    # ii
    4: ("m", 86),    # iii
    5: ("", 94),     # IV
    7: ("", 96),     # V
    9: ("m", 92),    # vi
    11: ("dim", 45), # vii dim, low trust for worship display
}

COMMON_WORSHIP_BORROWED = {
    2: ("", 78),   # V/V, e.g. F# in key E
    10: ("", 54),  # bVII
    3: ("", 50),   # chromatic approach / borrowed color
}

@dataclass(frozen=True)
class ChordEvent:
    start: float
    chord: str
    confidence: int
    source: str = "server"

@dataclass(frozen=True)
class BeatGrid:
    detected_bpm: float
    timeline_bpm: float
    raw_bpm: float
    bars: int
    beats: list[float]
    beat_confidence: int
    key: str
    key_confidence: int
    bpm_candidates: list[float]


def analyze_audio_file(
    audio_path: Path,
    song_uid: str,
    key_hint: str,
    bpm_hint: Optional[float],
    beats_per_bar: int,
    worship_clean_mode: bool,
    high_confidence: int,
) -> dict[str, Any]:
    y, sr = _load_audio(audio_path)
    duration_ms = int(round(len(y) / sr * 1000.0))

    grid = _detect_grid_and_key(
        y=y,
        sr=sr,
        key_hint=key_hint,
        bpm_hint=bpm_hint,
        beats_per_bar=beats_per_bar,
    )

    chordino_events = _try_chordino(audio_path)
    if chordino_events:
        events = _postprocess_chordino_events(
            events=chordino_events,
            grid=grid,
            key_hint=grid.key,
            worship_clean_mode=worship_clean_mode,
            high_confidence=high_confidence,
        )
        analyzer_engine = "chordino_nnls_chroma"
    else:
        events = _fallback_chords_from_librosa(
            y=y,
            sr=sr,
            grid=grid,
            key_hint=grid.key,
            worship_clean_mode=worship_clean_mode,
            high_confidence=high_confidence,
        )
        analyzer_engine = "librosa_chroma_fallback"

    markers = _events_to_markers(
        events=events,
        song_uid=song_uid,
        grid=grid,
        high_confidence=high_confidence,
    )

    return {
        "ok": True,
        "mode": "server_v2",
        "engine": analyzer_engine,
        "durationMs": duration_ms,
        "detectedBpm": round(grid.detected_bpm, 2),
        "timelineBpm": round(grid.timeline_bpm, 2),
        "rawBpm": round(grid.raw_bpm, 2),
        "bpmCandidates": [round(item, 2) for item in grid.bpm_candidates],
        "estimatedBars": grid.bars,
        "detectedKey": grid.key,
        "keyConfidence": grid.key_confidence,
        "beatConfidence": grid.beat_confidence,
        "beatsPerBar": beats_per_bar,
        "highConfidence": high_confidence,
        "markers": markers,
        "notes": [
            "Chordino/NNLS Chroma used when installed; otherwise librosa fallback is used.",
            "BPM/grid is detected before chord-to-bar alignment.",
            "High confidence is a draft label. User verification should still save as Verified 99%.",
        ],
    }


def _load_audio(audio_path: Path) -> tuple[np.ndarray, int]:
    try:
        import librosa
    except Exception as error:
        raise RuntimeError("Missing librosa. Run: pip install -r requirements-core.txt") from error

    y, sr = librosa.load(str(audio_path), sr=22050, mono=True)
    if y.size == 0:
        raise RuntimeError("Audio file loaded but contains no samples.")
    y = librosa.util.normalize(y)
    return y.astype(np.float32), int(sr)


def _detect_grid_and_key(
    y: np.ndarray,
    sr: int,
    key_hint: str,
    bpm_hint: Optional[float],
    beats_per_bar: int,
) -> BeatGrid:
    essentia_result = _try_essentia_grid_and_key(y, sr, key_hint, beats_per_bar)
    if essentia_result is not None:
        return essentia_result

    import librosa

    tempo_raw, beat_frames = librosa.beat.beat_track(y=y, sr=sr, units="frames", trim=False)
    raw_bpm = float(np.asarray(tempo_raw).reshape(-1)[0]) if np.size(tempo_raw) else 0.0
    if not math.isfinite(raw_bpm) or raw_bpm <= 0:
        raw_bpm = float(bpm_hint or 72.0)

    beat_times = librosa.frames_to_time(beat_frames, sr=sr).astype(float).tolist()
    if len(beat_times) < 4:
        beat_times = _synthetic_beats(duration_sec=len(y) / sr, bpm=raw_bpm)

    timeline_bpm, candidates = _choose_timeline_bpm(
        raw_bpm=raw_bpm,
        duration_sec=len(y) / sr,
        beats_per_bar=beats_per_bar,
        bpm_hint=bpm_hint,
    )

    if abs(timeline_bpm - raw_bpm) > 1.0:
        beat_times = _synthetic_beats(duration_sec=len(y) / sr, bpm=timeline_bpm)

    bars = _estimate_bars(duration_sec=len(y) / sr, bpm=timeline_bpm, beats_per_bar=beats_per_bar)
    key, key_confidence = _estimate_key_from_chroma(y, sr, key_hint)
    beat_confidence = min(98, max(45, int(55 + min(len(beat_times), 120) * 0.25)))

    return BeatGrid(
        detected_bpm=timeline_bpm,
        timeline_bpm=timeline_bpm,
        raw_bpm=raw_bpm,
        bars=bars,
        beats=beat_times,
        beat_confidence=beat_confidence,
        key=key,
        key_confidence=key_confidence,
        bpm_candidates=candidates,
    )


def _try_essentia_grid_and_key(
    y: np.ndarray,
    sr: int,
    key_hint: str,
    beats_per_bar: int,
) -> Optional[BeatGrid]:
    try:
        import essentia.standard as es
    except Exception:
        return None

    try:
        audio = y.astype(np.float32)
        rhythm = es.RhythmExtractor2013(method="multifeature")
        bpm, beats, beats_confidence, _, _ = rhythm(audio)

        key_extractor = es.KeyExtractor(profileType="edma")
        key, scale, key_strength = key_extractor(audio)

        raw_bpm = float(bpm)
        timeline_bpm, candidates = _choose_timeline_bpm(
            raw_bpm=raw_bpm,
            duration_sec=len(y) / sr,
            beats_per_bar=beats_per_bar,
            bpm_hint=None,
        )

        if abs(timeline_bpm - raw_bpm) > 1.0:
            beat_times = _synthetic_beats(duration_sec=len(y) / sr, bpm=timeline_bpm)
        else:
            beat_times = [float(item) for item in beats]

        normalized_key = _normalize_note_name(str(key or key_hint))
        if str(scale).lower().startswith("minor"):
            normalized_key = f"{normalized_key}m"

        return BeatGrid(
            detected_bpm=timeline_bpm,
            timeline_bpm=timeline_bpm,
            raw_bpm=raw_bpm,
            bars=_estimate_bars(len(y) / sr, timeline_bpm, beats_per_bar),
            beats=beat_times,
            beat_confidence=min(99, max(45, int(float(beats_confidence) * 100))),
            key=normalized_key,
            key_confidence=min(99, max(45, int(float(key_strength) * 100))),
            bpm_candidates=candidates,
        )
    except Exception:
        return None


def _try_chordino(audio_path: Path) -> list[ChordEvent]:
    try:
        from chord_extractor.extractors import Chordino
    except Exception:
        return []

    try:
        chordino = Chordino()
        raw = chordino.extract(str(audio_path))
    except Exception:
        return []

    events: list[ChordEvent] = []
    for index, item in enumerate(raw):
        chord = getattr(item, "chord", None) or getattr(item, "chord_name", None) or getattr(item, "label", None) or ""
        start = getattr(item, "timestamp", None) or getattr(item, "time", None) or getattr(item, "start", None) or 0.0
        chord = _normalize_chord_label(str(chord))
        if not chord or chord.upper() == "N":
            continue
        confidence = 82 if index > 0 else 78
        events.append(ChordEvent(start=float(start), chord=chord, confidence=confidence, source="Chordino"))
    return events


def _postprocess_chordino_events(
    events: list[ChordEvent],
    grid: BeatGrid,
    key_hint: str,
    worship_clean_mode: bool,
    high_confidence: int,
) -> list[ChordEvent]:
    output: list[ChordEvent] = []
    for event in events:
        snapped = _snap_time_to_beat(event.start, grid.beats)
        chord = _normalize_chord_label(event.chord)
        chord = _key_aware_chord(chord, key_hint, worship_clean_mode)
        confidence = _boost_confidence(chord=chord, confidence=event.confidence, key=key_hint, high_confidence=high_confidence)
        output.append(ChordEvent(start=snapped, chord=chord, confidence=confidence, source=event.source))
    return _merge_repeated_events(output)


def _fallback_chords_from_librosa(
    y: np.ndarray,
    sr: int,
    grid: BeatGrid,
    key_hint: str,
    worship_clean_mode: bool,
    high_confidence: int,
) -> list[ChordEvent]:
    import librosa

    harmonic = librosa.effects.harmonic(y)
    chroma = librosa.feature.chroma_cqt(y=harmonic, sr=sr, bins_per_octave=36, n_chroma=12)
    if chroma.size == 0:
        return []

    frame_times = librosa.frames_to_time(np.arange(chroma.shape[1]), sr=sr)
    segments = _bar_or_beat_segments(duration_sec=len(y) / sr, grid=grid, beats_per_bar=4)
    events: list[ChordEvent] = []

    for start, end in segments:
        frame_mask = (frame_times >= start) & (frame_times < end)
        if not np.any(frame_mask):
            continue
        vector = np.mean(chroma[:, frame_mask], axis=1)
        chord, confidence = _estimate_chord_from_chroma_vector(vector=vector, key_hint=key_hint, worship_clean_mode=worship_clean_mode)
        confidence = _boost_confidence(chord=chord, confidence=confidence, key=key_hint, high_confidence=high_confidence)
        events.append(ChordEvent(start=_snap_time_to_beat(start, grid.beats), chord=chord, confidence=confidence, source="Server"))

    return _merge_repeated_events(_smooth_events(events))


def _bar_or_beat_segments(duration_sec: float, grid: BeatGrid, beats_per_bar: int) -> list[tuple[float, float]]:
    beats = grid.beats if grid.beats and len(grid.beats) >= 8 else _synthetic_beats(duration_sec=duration_sec, bpm=grid.timeline_bpm)
    segments: list[tuple[float, float]] = []
    step = max(1, beats_per_bar)
    for index in range(0, len(beats), step):
        start = beats[index]
        if index + step < len(beats):
            end = beats[index + step]
        else:
            end = min(duration_sec, start + (60.0 / max(1.0, grid.timeline_bpm)) * step)
        if end - start >= 0.35:
            segments.append((start, end))
    return segments


def _estimate_chord_from_chroma_vector(vector: np.ndarray, key_hint: str, worship_clean_mode: bool) -> tuple[str, int]:
    vector = np.asarray(vector, dtype=np.float64)
    if np.max(vector) > 0:
        vector = vector / np.max(vector)

    candidates: list[tuple[float, str]] = []
    for root in range(12):
        root_name = NOTE_NAMES_SHARP[root]
        candidates.append((_template_score(vector, root, [0, 4, 7]), root_name))
        candidates.append((_template_score(vector, root, [0, 3, 7]), f"{root_name}m"))
        candidates.append((_template_score(vector, root, [0, 4, 7, 10]), f"{root_name}7"))
        candidates.append((_template_score(vector, root, [0, 3, 7, 10]), f"{root_name}m7"))
        candidates.append((_template_score(vector, root, [0, 5, 7]), f"{root_name}sus4"))
        candidates.append((_template_score(vector, root, [0, 2, 7]), f"{root_name}sus2"))

    candidates.sort(key=lambda item: item[0], reverse=True)
    best_score, best_chord = candidates[0]
    second_score = candidates[1][0] if len(candidates) > 1 else 0.0
    margin = max(0.0, best_score - second_score)
    confidence = int(max(45, min(96, 58 + margin * 85 + best_score * 10)))
    best_chord = _key_aware_chord(best_chord, key_hint, worship_clean_mode)
    return best_chord, confidence


def _template_score(vector: np.ndarray, root: int, intervals: Iterable[int]) -> float:
    template = np.zeros(12, dtype=np.float64)
    for interval in intervals:
        template[(root + interval) % 12] = 1.0
    template = template / np.linalg.norm(template)
    denom = np.linalg.norm(vector)
    if denom <= 1e-9:
        return 0.0
    return float(np.dot(vector, template) / denom)


def _smooth_events(events: list[ChordEvent]) -> list[ChordEvent]:
    if len(events) < 5:
        return events
    output = list(events)
    for i in range(1, len(events) - 1):
        prev_chord = events[i - 1].chord
        next_chord = events[i + 1].chord
        current = events[i]
        if prev_chord == next_chord and current.chord != prev_chord and current.confidence < 88:
            output[i] = ChordEvent(start=current.start, chord=prev_chord, confidence=max(current.confidence, 86), source=current.source)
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


def _events_to_markers(events: list[ChordEvent], song_uid: str, grid: BeatGrid, high_confidence: int) -> list[dict[str, Any]]:
    markers: list[dict[str, Any]] = []
    for index, event in enumerate(events):
        confidence = max(1, min(99, int(event.confidence)))
        if confidence >= high_confidence:
            note = f"High Confidence • {confidence}% • {event.source} • BPM {grid.timeline_bpm:.1f}"
        elif confidence >= 70:
            note = f"Draft • {confidence}% • {event.source} • BPM {grid.timeline_bpm:.1f}"
        else:
            note = f"Needs Review • {confidence}% • {event.source} • BPM {grid.timeline_bpm:.1f}"
        markers.append({
            "id": f"server_v2_{song_uid}_{index}_{int(event.start * 1000)}",
            "timeMs": int(round(event.start * 1000)),
            "chord": event.chord,
            "note": note,
            "confidence": confidence,
            "source": event.source,
        })
    return markers


def _choose_timeline_bpm(raw_bpm: float, duration_sec: float, beats_per_bar: int, bpm_hint: Optional[float]) -> tuple[float, list[float]]:
    candidate_set = {round(raw_bpm / 2.0, 3), round(raw_bpm, 3), round(raw_bpm * 2.0, 3)}
    if bpm_hint:
        candidate_set.add(round(float(bpm_hint), 3))
        if bpm_hint < 90:
            candidate_set.add(round(float(bpm_hint) * 2.0, 3))
    candidates = sorted(item for item in candidate_set if 40.0 <= item <= 220.0)
    if not candidates:
        return max(60.0, min(160.0, raw_bpm or 72.0)), [raw_bpm or 72.0]

    def score(candidate: float) -> float:
        bars = _estimate_bars(duration_sec, candidate, beats_per_bar)
        value = 0.0
        if 95 <= candidate <= 155:
            value += 28
        elif 75 <= candidate <= 175:
            value += 16
        if 110 <= bars <= 190:
            value += 28
        elif 80 <= bars <= 220:
            value += 14
        if bpm_hint:
            if abs(candidate - bpm_hint) < 4:
                value += 10
            if bpm_hint < 90 and abs(candidate - bpm_hint * 2.0) < 8:
                value += 22
        if bars < 100 and candidate * 2.0 <= 180:
            value -= 24
        if bars > 220:
            value -= 20
        return value

    return max(candidates, key=score), candidates


def _estimate_bars(duration_sec: float, bpm: float, beats_per_bar: int) -> int:
    if bpm <= 0 or beats_per_bar <= 0:
        return 0
    return int(math.ceil((duration_sec / 60.0 * bpm) / beats_per_bar))


def _synthetic_beats(duration_sec: float, bpm: float) -> list[float]:
    beat_duration = 60.0 / max(1.0, bpm)
    count = max(1, int(math.ceil(duration_sec / beat_duration)) + 1)
    return [index * beat_duration for index in range(count)]


def _snap_time_to_beat(time_sec: float, beats: list[float]) -> float:
    if not beats:
        return max(0.0, time_sec)
    closest = min(beats, key=lambda beat: abs(beat - time_sec))
    return max(0.0, closest if abs(closest - time_sec) <= 0.35 else time_sec)


def _estimate_key_from_chroma(y: np.ndarray, sr: int, key_hint: str) -> tuple[str, int]:
    import librosa
    chroma = librosa.feature.chroma_cqt(y=y, sr=sr, bins_per_octave=36, n_chroma=12)
    vector = np.mean(chroma, axis=1)
    major_profile = np.array([6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88])
    minor_profile = np.array([6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17])
    scores: list[tuple[float, str]] = []
    for root in range(12):
        scores.append((_corr(vector, np.roll(major_profile, root)), NOTE_NAMES_SHARP[root]))
        scores.append((_corr(vector, np.roll(minor_profile, root)), f"{NOTE_NAMES_SHARP[root]}m"))
    scores.sort(key=lambda item: item[0], reverse=True)
    best_score, best_key = scores[0]
    second_score = scores[1][0] if len(scores) > 1 else 0.0
    confidence = int(max(45, min(96, 55 + (best_score - second_score) * 80)))
    if confidence < 58 and key_hint:
        return _normalize_key(key_hint), confidence
    return best_key, confidence


def _corr(a: np.ndarray, b: np.ndarray) -> float:
    if np.std(a) <= 1e-9 or np.std(b) <= 1e-9:
        return 0.0
    return float(np.corrcoef(a, b)[0, 1])


def _boost_confidence(chord: str, confidence: int, key: str, high_confidence: int) -> int:
    key_root = _note_index(_key_root(key))
    chord_root = _note_index(_root_from_chord(chord))
    if key_root is None or chord_root is None:
        return min(99, confidence)
    degree = (chord_root - key_root) % 12
    suffix = _suffix_from_chord(chord)
    if degree in DIATONIC_MAJOR:
        expected_suffix, boost = DIATONIC_MAJOR[degree]
        if expected_suffix == suffix or expected_suffix == "":
            confidence = max(confidence, min(99, boost))
    elif degree in COMMON_WORSHIP_BORROWED:
        _, boost = COMMON_WORSHIP_BORROWED[degree]
        confidence = max(confidence, boost)
    if confidence >= high_confidence:
        return min(99, confidence)
    return min(98, confidence)


def _key_aware_chord(chord: str, key_hint: str, worship_clean_mode: bool) -> str:
    normalized = _normalize_chord_label(chord)
    return _worship_clean_chord(normalized) if worship_clean_mode else normalized


def _worship_clean_chord(chord: str) -> str:
    if not chord:
        return chord
    slash = ""
    main = chord
    if "/" in chord:
        main, bass = chord.split("/", 1)
        slash = f"/{_normalize_note_name(bass)}"
    match = _chord_match(main)
    if not match:
        return chord
    root, suffix = match
    lower = suffix.lower().replace(" ", "")
    if lower in {"add9", "add2", "sus", "sus2", "sus4", "maj9"}:
        return f"{root}{slash}"
    if lower in {"m7", "min7", "minor7", "m9", "m11"}:
        return f"{root}m{slash}"
    if lower in {"7", "9", "11", "13"}:
        return f"{root}{slash}"
    return f"{root}{suffix}{slash}"


def _normalize_chord_label(value: str) -> str:
    clean = value.strip().replace("♯", "#").replace("♭", "b").replace(":", "").replace("N.C.", "N")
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
    suffix_lower = suffix.lower().replace(" ", "")
    if suffix_lower in {"min", "minor"}:
        suffix = "m"
    elif suffix_lower in {"maj", "major"}:
        suffix = ""
    elif suffix_lower in {"maj7", "ma7", "Δ7"}:
        suffix = "maj7"
    elif suffix_lower in {"min7", "minor7"}:
        suffix = "m7"
    return f"{root}{suffix}"


def _normalize_key(value: str) -> str:
    clean = value.strip()
    if not clean:
        return "C"
    minor = clean.lower().endswith("m")
    root = clean[:-1] if minor else clean
    root = _normalize_note_name(root)
    return f"{root}m" if minor else root


def _normalize_note_name(value: str) -> str:
    clean = value.strip().replace("♯", "#").replace("♭", "b")
    if not clean:
        return "C"
    root = clean[0].upper() + clean[1:]
    return FLAT_TO_SHARP.get(root, root)


def _chord_match(value: str) -> Optional[tuple[str, str]]:
    import re
    match = re.match(r"^([A-Ga-g](?:#|b)?)(.*)$", value.strip())
    if not match:
        return None
    return _normalize_note_name(match.group(1)), match.group(2) or ""


def _root_from_chord(chord: str) -> str:
    match = _chord_match(chord.split("/")[0])
    return match[0] if match else "C"


def _suffix_from_chord(chord: str) -> str:
    match = _chord_match(chord.split("/")[0])
    if not match:
        return ""
    suffix = match[1].lower()
    if suffix.startswith("m") and not suffix.startswith("maj"):
        return "m"
    if suffix.startswith("dim"):
        return "dim"
    return ""


def _key_root(key: str) -> str:
    clean = _normalize_key(key)
    if clean.endswith("m") and len(clean) > 1:
        return clean[:-1]
    return clean


def _note_index(note: str) -> Optional[int]:
    clean = _normalize_note_name(note)
    try:
        return NOTE_NAMES_SHARP.index(clean)
    except ValueError:
        return None
