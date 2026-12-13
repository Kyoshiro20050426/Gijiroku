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


def gain_for(track: np.ndarray) -> float:
    """Gain that brings the track's peak to a common level (1.0 for near-silence)."""
    peak = float(np.max(np.abs(track))) if len(track) else 0.0
    return 1.0 if peak < 1e-4 else _TRACK_PEAK / peak


def mix(tracks: list[np.ndarray], gains: list[float] | None = None) -> np.ndarray:
    """Mix tracks into one, balancing their levels first.

    `gains` overrides the per-track gain, e.g. to keep the gain measured before echo
    cancellation so a mic track that held only echo is not amplified back up.
    """
    if gains is None:
        gains = [gain_for(t) for t in tracks]
    pairs = [(t, g) for t, g in zip(tracks, gains) if len(t) > 0]
    if not pairs:
        return np.zeros(0, dtype=np.float32)
    length = max(len(t) for t, _ in pairs)
    out = np.zeros(length, dtype=np.float32)
    for t, g in pairs:
        out[: len(t)] += t * g
    peak = float(np.max(np.abs(out)))
    if peak > 0.99:
        out *= 0.99 / peak
    return out
