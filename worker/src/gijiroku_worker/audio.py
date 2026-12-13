"""Loading and mixing of recorded tracks."""

from __future__ import annotations

from pathlib import Path

import numpy as np
import soundfile as sf

SAMPLE_RATE = 16_000
_TRACK_PEAK = 0.7


def load_mono_16k(path: Path) -> np.ndarray:
    """Read an audio file as mono float32 at 16 kHz."""
    data, rate = sf.read(str(path), dtype="float32", always_2d=True)
    mono = data.mean(axis=1)
    if rate != SAMPLE_RATE and len(mono) > 0:
        duration = len(mono) / rate
        target_len = int(round(duration * SAMPLE_RATE))
        src_t = np.linspace(0.0, duration, num=len(mono), endpoint=False)
        dst_t = np.linspace(0.0, duration, num=target_len, endpoint=False)
        mono = np.interp(dst_t, src_t, mono).astype(np.float32)
    return mono


def _normalize(track: np.ndarray) -> np.ndarray:
    peak = float(np.max(np.abs(track))) if len(track) else 0.0
    if peak < 1e-4:
        return track
    return track * (_TRACK_PEAK / peak)


def mix(tracks: list[np.ndarray]) -> np.ndarray:
    """Mix tracks into one, balancing their levels first."""
    tracks = [t for t in tracks if len(t) > 0]
    if not tracks:
        return np.zeros(0, dtype=np.float32)
    if len(tracks) == 1:
        return _normalize(tracks[0]).astype(np.float32)
    length = max(len(t) for t in tracks)
    out = np.zeros(length, dtype=np.float32)
    for t in tracks:
        out[: len(t)] += _normalize(t)
    peak = float(np.max(np.abs(out)))
    if peak > 0.99:
        out *= 0.99 / peak
    return out
