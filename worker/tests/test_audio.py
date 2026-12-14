"""Level handling: the gain follows the speech, not the loudest sample."""

import numpy as np

from gijiroku_worker import audio

SR = audio.SAMPLE_RATE


def tone(seconds: float, dbfs: float) -> np.ndarray:
    """A 440 Hz tone whose RMS is `dbfs`."""
    t = np.arange(int(seconds * SR)) / SR
    amplitude = 10 ** (dbfs / 20) * np.sqrt(2)
    return (amplitude * np.sin(2 * np.pi * 440 * t)).astype(np.float32)


def db(x: float) -> float:
    return 20 * np.log10(x)


def test_speech_is_brought_to_the_target_level():
    track = tone(10, -30)
    assert abs(db(audio.gain_for(track)) - 10) < 0.5


def test_a_single_spike_does_not_turn_the_track_down():
    # A recorded lecture had a few samples about 16x full scale; the old peak-based
    # gain turned the whole track down by 27 dB and Whisper lost almost everything.
    track = tone(60, -26)
    track[SR * 30] = 15.6
    assert db(audio.gain_for(track)) > 0


def test_near_silence_is_left_alone():
    assert audio.gain_for(np.zeros(SR * 5, dtype=np.float32)) == 1.0
    assert audio.gain_for(np.zeros(10, dtype=np.float32)) == 1.0


def test_gain_on_a_quiet_track_is_capped():
    assert db(audio.gain_for(tone(10, -55))) <= 30 + 1e-6


def test_apply_gain_clips_spikes_only():
    track = tone(1, -20)
    track[100] = 15.6
    out = audio.apply_gain(track, 1.0)
    assert out.max() <= 1.0 and out.min() >= -1.0
    assert out.dtype == np.float32
    np.testing.assert_allclose(out[1000:2000], track[1000:2000])


def test_mix_stays_in_range_and_keeps_speech_level():
    mic = tone(5, -30)
    mic[SR] = 15.6
    system = tone(5, -10)
    mixed = audio.mix([mic, system])
    assert np.abs(mixed).max() <= 1.0
    rms = np.sqrt(np.mean(mixed[SR * 2 : SR * 3] ** 2))
    assert -20 < db(rms) < -10
