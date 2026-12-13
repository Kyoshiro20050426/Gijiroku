"""Offline echo cancellation: remove from the microphone track what the speakers played.

When both the microphone and the system audio are recorded, the far side of a call is
captured twice: digitally in the system track, and through the speakers into the mic.
The system track is exactly the reference a WebRTC echo canceller needs, so after the
recording we run AEC3 (via livekit's AudioProcessingModule) over the mic track with the
system track as the far-end signal.

Recording is offline, so before running AEC3 we check by cross-correlation that the
mic actually picked the system audio up. With headphones there is no echo and the mic
track is left untouched. (AEC3 finds the delay itself: pre-shifting the reference to
cancel the delay was measured to make it much worse, so the reference is passed as is.)
"""

from __future__ import annotations

import numpy as np

from .audio import SAMPLE_RATE

FRAME = SAMPLE_RATE // 100  # AEC3 works on 10 ms frames
MAX_DELAY_S = 0.5
ECHO_THRESHOLD = 0.1


def estimate_delay(mic: np.ndarray, ref: np.ndarray, max_delay_s: float = MAX_DELAY_S) -> int | None:
    """Samples by which `mic` lags `ref`, or None when no clear echo is found."""
    n = min(len(mic), len(ref))
    if n < SAMPLE_RATE:
        return None
    # Use the 30 s window where the reference is loudest.
    win = min(n, 30 * SAMPLE_RATE)
    energy = np.convolve(ref[:n] ** 2, np.ones(SAMPLE_RATE, dtype=np.float32), mode="valid")[::SAMPLE_RATE]
    start = int(np.argmax(energy)) * SAMPLE_RATE if len(energy) else 0
    start = min(start, n - win)
    a = ref[start : start + win].astype(np.float64)
    b = mic[start : start + win].astype(np.float64)
    if np.std(a) < 1e-5 or np.std(b) < 1e-5:
        return None
    size = 1 << int(np.ceil(np.log2(2 * win)))
    corr = np.fft.irfft(np.fft.rfft(b, size) * np.conj(np.fft.rfft(a, size)), size)
    max_lag = int(max_delay_s * SAMPLE_RATE)
    lags = corr[: max_lag + 1]
    lag = int(np.argmax(np.abs(lags)))
    # Normalised cross-correlation: ~0.03 with headphones, >0.2 even for a faint echo.
    ncc = float(np.abs(lags[lag]) / np.sqrt((a**2).sum() * (b**2).sum()))
    if ncc < ECHO_THRESHOLD:
        return None
    return lag


def _to_int16(x: np.ndarray) -> np.ndarray:
    return (np.clip(x, -1.0, 1.0) * 32767.0).astype(np.int16)


def cancel_echo(mic: np.ndarray, ref: np.ndarray) -> tuple[np.ndarray, int | None]:
    """Return the mic track with the reference's echo removed, and the echo delay found
    (samples). When no echo is found the mic track is returned unchanged."""
    from livekit import rtc

    n = len(mic)
    delay = estimate_delay(mic, ref)
    if delay is None:
        return mic, None
    aligned = np.zeros(n, dtype=np.float32)
    aligned[: min(n, len(ref))] = ref[:n]

    frames = (n + FRAME - 1) // FRAME
    pad = frames * FRAME - n
    mic16 = _to_int16(np.pad(mic, (0, pad)))
    ref16 = _to_int16(np.pad(aligned, (0, pad)))
    out = np.empty_like(mic16)

    # Noise suppression also removes most of the residual echo the linear filter leaves.
    apm = rtc.AudioProcessingModule(echo_cancellation=True, noise_suppression=True, high_pass_filter=True)
    for i in range(frames):
        s = slice(i * FRAME, (i + 1) * FRAME)
        far = rtc.AudioFrame(ref16[s].tobytes(), SAMPLE_RATE, 1, FRAME)
        near = rtc.AudioFrame(mic16[s].tobytes(), SAMPLE_RATE, 1, FRAME)
        apm.process_reverse_stream(far)
        apm.process_stream(near)
        out[s] = np.frombuffer(bytes(near.data), dtype=np.int16)
    return out[:n].astype(np.float32) / 32767.0, delay
