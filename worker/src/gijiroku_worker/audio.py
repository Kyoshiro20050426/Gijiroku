"""Loading and mixing of recorded tracks."""

from __future__ import annotations

from pathlib import Path

import numpy as np
import soundfile as sf

SAMPLE_RATE = 16_000
# Each track is brought to this speech level (RMS of its louder 100 ms frames).
_TARGET_LEVEL = 10 ** (-20 / 20)
_MAX_GAIN = 10 ** (30 / 20)
_SILENT_LEVEL = 10 ** (-60 / 20)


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


def speech_level(track: np.ndarray) -> float:
    """RMS of the track's louder 100 ms frames (95th percentile).

    Unlike the peak, this ignores rare clicks and bumps: a single sample far above
    full scale would otherwise turn a whole lecture down to near-silence.
    """
    frame = SAMPLE_RATE // 10
    n = len(track) // frame
    if n == 0:
        return 0.0
    rms = np.sqrt(np.mean(track[: n * frame].reshape(n, frame) ** 2, axis=1))
    rms = rms[rms > 0]
    return float(np.percentile(rms, 95)) if len(rms) else 0.0


def gain_for(track: np.ndarray) -> float:
    """Gain that brings the track's speech to a common level (1.0 for near-silence)."""
    level = speech_level(track)
    return 1.0 if level < _SILENT_LEVEL else min(_TARGET_LEVEL / level, _MAX_GAIN)


def apply_gain(track: np.ndarray, gain: float) -> np.ndarray:
    """Scale a track and clip what is left above full scale (rare spikes)."""
    return np.clip(track * gain, -1.0, 1.0).astype(np.float32)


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
        out[: len(t)] += apply_gain(t, g)
    return np.clip(out, -1.0, 1.0)
