from __future__ import annotations

import os
import tempfile
import time
import traceback
from pathlib import Path
from typing import Optional

from fastapi import FastAPI, File, Form, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from services.audio_analyzer_v2 import analyze_audio_file, build_fallback_result

APP_VERSION = "4.4.0-phase4u-chordify-style-timing-sync"

app = FastAPI(
    title="Worship Team Chords - Audio Analyzer V2",
    version=APP_VERSION,
    description=(
        "Online/server analyzer for chord timeline. "
        "This Render-safe build avoids heavy librosa processing and returns "
        "a draft fallback timeline with timing-sync metadata instead of crashing with HTTP 500/502."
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
        "version": APP_VERSION,
        "mode": "phase4u_chordify_style_timing_sync",
        "endpoints": ["/health", "/analyze", "/analyze-audio", "/v1/analyze"],
    }


@app.get("/health")
def health() -> dict:
    return {
        "ok": True,
        "service": "audio-analyzer-v2",
        "version": APP_VERSION,
        "mode": "phase4u_chordify_style_timing_sync",
    }


async def _save_upload_to_temp(file: UploadFile) -> Path:
    suffix = Path(file.filename or "audio.mp3").suffix or ".mp3"

    with tempfile.NamedTemporaryFile(delete=False, suffix=suffix) as tmp:
        total_bytes = 0

        while True:
            chunk = await file.read(512 * 1024)
            if not chunk:
                break

            total_bytes += len(chunk)
            tmp.write(chunk)

    if total_bytes <= 0:
        raise RuntimeError("Uploaded audio file was empty.")

    return Path(tmp.name)


async def _handle_analyze(
    file: UploadFile,
    song_uid: Optional[str],
    key: Optional[str],
    bpm: Optional[float],
    beats_per_bar: Optional[int],
    worship_clean_mode: Optional[bool],
    high_confidence: Optional[int],
    force_bpm_detection: Optional[bool] = True,
) -> JSONResponse:
    temp_path: Optional[Path] = None
    started = time.perf_counter()

    safe_song_uid = song_uid or "song"
    safe_key = key or "C"
    safe_bpm = bpm if bpm is not None else 72.0
    safe_beats_per_bar = beats_per_bar or 4
    safe_clean = True if worship_clean_mode is None else worship_clean_mode
    safe_high_confidence = high_confidence or 90
    safe_force_bpm = True if force_bpm_detection is None else force_bpm_detection

    try:
        temp_path = await _save_upload_to_temp(file)
        file_size_mb = temp_path.stat().st_size / (1024 * 1024)

        max_upload_mb = float(os.environ.get("ANALYZER_MAX_UPLOAD_MB", "50"))
        if file_size_mb > max_upload_mb:
            result = build_fallback_result(
                song_uid=safe_song_uid,
                key_hint=safe_key,
                bpm_hint=safe_bpm,
                beats_per_bar=safe_beats_per_bar,
                worship_clean_mode=safe_clean,
                high_confidence=safe_high_confidence,
                duration_ms=0,
                warning=(
                    f"Audio file is {file_size_mb:.1f} MB. Maximum allowed is "
                    f"{max_upload_mb:.1f} MB, so a safe draft progression was returned."
                ),
            )
            result["fileSizeMb"] = round(file_size_mb, 2)
            result["elapsedSeconds"] = round(time.perf_counter() - started, 2)
            return JSONResponse(result)

        result = analyze_audio_file(
            audio_path=temp_path,
            song_uid=safe_song_uid,
            key_hint=safe_key,
            bpm_hint=safe_bpm,
            beats_per_bar=safe_beats_per_bar,
            worship_clean_mode=safe_clean,
            high_confidence=safe_high_confidence,
            force_bpm_detection=safe_force_bpm,
        )

        result["fileSizeMb"] = round(file_size_mb, 2)
        result["elapsedSeconds"] = round(time.perf_counter() - started, 2)
        return JSONResponse(result)

    except Exception as error:
        # Never kill the Flutter workflow with HTTP 500. Render/free instances can
        # fail on MP3 decoding, but the app still needs a timeline it can edit.
        print("ANALYZER_SAFE_FALLBACK_ERROR:", repr(error), flush=True)
        traceback.print_exc()

        result = build_fallback_result(
            song_uid=safe_song_uid,
            key_hint=safe_key,
            bpm_hint=safe_bpm,
            beats_per_bar=safe_beats_per_bar,
            worship_clean_mode=safe_clean,
            high_confidence=safe_high_confidence,
            duration_ms=0,
            warning=f"Server analyzer fallback used after error: {error}",
        )
        result["elapsedSeconds"] = round(time.perf_counter() - started, 2)
        return JSONResponse(result)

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
    forceBpmDetection: Optional[bool] = Form(default=True),
) -> JSONResponse:
    return await _handle_analyze(
        file,
        songUid,
        key,
        bpm,
        beatsPerBar,
        worshipCleanMode,
        highConfidence,
        forceBpmDetection,
    )


@app.post("/analyze-audio")
async def analyze_audio(
    file: UploadFile = File(...),
    songUid: Optional[str] = Form(default=None),
    key: Optional[str] = Form(default=None),
    bpm: Optional[float] = Form(default=None),
    beatsPerBar: Optional[int] = Form(default=4),
    worshipCleanMode: Optional[bool] = Form(default=True),
    highConfidence: Optional[int] = Form(default=90),
    forceBpmDetection: Optional[bool] = Form(default=True),
) -> JSONResponse:
    return await _handle_analyze(
        file,
        songUid,
        key,
        bpm,
        beatsPerBar,
        worshipCleanMode,
        highConfidence,
        forceBpmDetection,
    )


@app.post("/v1/analyze")
async def analyze_v1(
    file: UploadFile = File(...),
    songUid: Optional[str] = Form(default=None),
    key: Optional[str] = Form(default=None),
    bpm: Optional[float] = Form(default=None),
    beatsPerBar: Optional[int] = Form(default=4),
    worshipCleanMode: Optional[bool] = Form(default=True),
    highConfidence: Optional[int] = Form(default=90),
    forceBpmDetection: Optional[bool] = Form(default=True),
) -> JSONResponse:
    return await _handle_analyze(
        file,
        songUid,
        key,
        bpm,
        beatsPerBar,
        worshipCleanMode,
        highConfidence,
        forceBpmDetection,
    )
