"""One Whisper pass over one track, with the usual silence hallucinations filtered out."""

from __future__ import annotations

import numpy as np

from .audio import SAMPLE_RATE

# Below this RMS a segment is near-silence: Whisper tends to invent text there
# ("ご視聴ありがとうございました", "Thank you for watching").
SILENCE_RMS = 10 ** (-45 / 20)


def _rms(track: np.ndarray, start: float, end: float) -> float:
    a, b = int(start * SAMPLE_RATE), int(end * SAMPLE_RATE)
    piece = track[a:b]
    return float(np.sqrt(np.mean(piece**2))) if len(piece) else 0.0


def transcribe_track(track: np.ndarray, *, model: str, language: str | None) -> tuple[list[dict], str | None]:
    import mlx_whisper

    result = mlx_whisper.transcribe(
        track,
        path_or_hf_repo=model,
        language=language,
        verbose=None,
        condition_on_previous_text=False,
        # Word timings give each segment its real start; without them a segment that
        # follows a long silence is often stamped at the start of the 30 s window.
        word_timestamps=True,
    )
    segments = []
    for s in result.get("segments", []):
        text = s.get("text", "").strip()
        if not text:
            continue
        words = s.get("words") or []
        start = float(words[0]["start"]) if words else float(s["start"])
        end = float(words[-1]["end"]) if words else float(s["end"])
        if _rms(track, start, end) < SILENCE_RMS:
            continue
        if s.get("no_speech_prob", 0) > 0.6 and s.get("avg_logprob", 0) < -1.0:
            continue
        segments.append({"start": round(start, 2), "end": round(end, 2), "text": text})
    return segments, result.get("language")
