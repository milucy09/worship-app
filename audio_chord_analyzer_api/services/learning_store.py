"""Small JSON learning store for future cloud/server analyzer training.

This file is optional for Phase 4E. The Flutter app already stores local learning
memory. Use this on the FastAPI side later if you want uploaded verified chord
corrections to improve cloud analysis across devices.
"""

from __future__ import annotations

import json
from dataclasses import asdict, dataclass
from pathlib import Path
from time import time
from typing import Any, Iterable


@dataclass(frozen=True)
class LearningSample:
    id: str
    song_uid: str
    song_title: str
    song_key: str
    detected_chord: str
    corrected_chord: str
    source: str
    time_ms: int
    bpm: int
    beats_per_bar: int
    original_confidence: int
    learned_confidence: int
    uses: int
    verified: bool
    created_at_ms: int
    updated_at_ms: int
    analyzer_note: str = ""


class LearningStore:
    def __init__(self, path: str | Path = "data/chord_learning_memory.json") -> None:
        self.path = Path(path)

    def load(self) -> list[dict[str, Any]]:
        if not self.path.exists():
            return []
        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))
            return data if isinstance(data, list) else []
        except Exception:
            return []

    def save(self, samples: Iterable[dict[str, Any]]) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.path.write_text(
            json.dumps(list(samples), indent=2, ensure_ascii=False),
            encoding="utf-8",
        )

    def add_or_update(self, sample: dict[str, Any]) -> dict[str, Any]:
        samples = self.load()
        now_ms = int(time() * 1000)

        detected = str(sample.get("detected_chord", "")).strip()
        corrected = str(sample.get("corrected_chord", "")).strip()
        song_key = str(sample.get("song_key", "")).strip()

        for index, current in enumerate(samples):
            if (
                str(current.get("song_key", "")).strip() == song_key
                and str(current.get("detected_chord", "")).strip() == detected
                and str(current.get("corrected_chord", "")).strip() == corrected
            ):
                updated = dict(current)
                updated["uses"] = int(updated.get("uses", 1)) + 1
                updated["learned_confidence"] = max(
                    int(updated.get("learned_confidence", 75)),
                    int(sample.get("learned_confidence", 82)),
                )
                updated["verified"] = bool(updated.get("verified", False) or sample.get("verified", False))
                updated["updated_at_ms"] = now_ms
                samples[index] = updated
                self.save(samples)
                return updated

        created = dict(sample)
        created.setdefault("id", f"learn_{now_ms}_{len(samples)}")
        created.setdefault("uses", 1)
        created.setdefault("created_at_ms", now_ms)
        created.setdefault("updated_at_ms", now_ms)
        samples.append(created)
        self.save(samples)
        return created

    def clear(self) -> None:
        self.save([])
