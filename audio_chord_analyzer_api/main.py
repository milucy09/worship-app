from __future__ import annotations

import os
import tempfile
from pathlib import Path
from typing import Optional

from fastapi import FastAPI, File, Form, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from services.audio_analyzer_v2 import analyze_audio_file

app = FastAPI(
    title="Worship Team Chords - Audio Analyzer V2",
    version="4.0.0",
    description=(
        "Online/server analyzer for chord timeline. "
        "Uses optional Chordino/NNLS Chroma and Essentia when installed, "
        "with a librosa fallback."
    ),
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

@app.get("/")
def root() -> dict:
    return {
        "ok": True,
        "service": "Worship Team Chords Audio Analyzer V2",
        "endpoints": ["/health", "/analyze", "/analyze-audio", "/v1/analyze"],
    }

@app.get("/health")
def health() -> dict:
    return {"ok": True, "service": "audio-analyzer-v2"}

async def _save_upload_to_temp(file: UploadFile) -> Path:
    suffix = Path(file.filename or "audio.mp3").suffix or ".mp3"
    with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as tmp:
        while True:
            chunk = await file.read(1024 * 1024)
            if not chunk:
                break
            tmp.write(chunk)
        return Path(tmp.name)

async def _handle_analyze(
    file: UploadFile,
    song_uid: Optional[str],
    key: Optional[str],
    bpm: Optional[float],
    beats_per_bar: Optional[int],
    worship_clean_mode: Optional[bool],
    high_confidence: Optional[int],
) -> JSONResponse:
    temp_path: Optional[Path] = None
    try:
        temp_path = await _save_upload_to_temp(file)
        result = analyze_audio_file(
            audio_path=temp_path,
            song_uid=song_uid or "song",
            key_hint=key or "C",
            bpm_hint=bpm,
            beats_per_bar=beats_per_bar or 4,
            worship_clean_mode=True if worship_clean_mode is None else worship_clean_mode,
            high_confidence=high_confidence or 90,
        )
        return JSONResponse(result)
    except Exception as error:
        return JSONResponse(
            status_code=500,
            content={
                "ok": False,
                "error": str(error),
                "message": (
                    "Analyzer failed. Check that ffmpeg is installed and that "
                    "the audio file is readable."
                ),
            },
        )
    finally:
        if temp_path is not None:
            try:
                os.remove(temp_path)
            except OSError:
                pass

@app.post("/analyze")
async def analyze(
    file: UploadFile = File(...),
    songUid: Optional[str] = Form(default=None),
    key: Optional[str] = Form(default=None),
    bpm: Optional[float] = Form(default=None),
    beatsPerBar: Optional[int] = Form(default=4),
    worshipCleanMode: Optional[bool] = Form(default=True),
    highConfidence: Optional[int] = Form(default=90),
) -> JSONResponse:
    return await _handle_analyze(file, songUid, key, bpm, beatsPerBar, worshipCleanMode, highConfidence)

@app.post("/analyze-audio")
async def analyze_audio(
    file: UploadFile = File(...),
    songUid: Optional[str] = Form(default=None),
    key: Optional[str] = Form(default=None),
    bpm: Optional[float] = Form(default=None),
    beatsPerBar: Optional[int] = Form(default=4),
    worshipCleanMode: Optional[bool] = Form(default=True),
    highConfidence: Optional[int] = Form(default=90),
) -> JSONResponse:
    return await _handle_analyze(file, songUid, key, bpm, beatsPerBar, worshipCleanMode, highConfidence)

@app.post("/v1/analyze")
async def analyze_v1(
    file: UploadFile = File(...),
    songUid: Optional[str] = Form(default=None),
    key: Optional[str] = Form(default=None),
    bpm: Optional[float] = Form(default=None),
    beatsPerBar: Optional[int] = Form(default=4),
    worshipCleanMode: Optional[bool] = Form(default=True),
    highConfidence: Optional[int] = Form(default=90),
) -> JSONResponse:
    return await _handle_analyze(file, songUid, key, bpm, beatsPerBar, worshipCleanMode, highConfidence)
