"""Command line entry point. Emits one JSON event per line on stdout."""

from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

DEFAULT_MODEL = "mlx-community/whisper-large-v3-turbo"


def emit(event: str, **fields: object) -> None:
    print(json.dumps({"event": event, **fields}, ensure_ascii=False), flush=True)


def cmd_transcribe(args: argparse.Namespace) -> int:
    from . import audio  # imported lazily so `--help` stays fast

    inputs = [Path(p) for p in args.input]
    missing = [str(p) for p in inputs if not p.exists()]
    if missing:
        emit("error", message=f"input not found: {', '.join(missing)}")
        return 2

    emit("progress", stage="loading", message="音声を読み込んでいます")
    tracks = [audio.load_mono_16k(p) for p in inputs]
    gains = [audio.gain_for(t) for t in tracks]
    # Transcribe tracks one by one when they hold different voices: Whisper keeps only one
    # of two overlapping voices in a mix. That holds for a single track, for an echo-free
    # mic + system pair, and after echo cancellation; otherwise the mic also carries the
    # far side and separate passes would write it twice.
    separate = len(tracks) == 1
    if args.echo_cancel and len(tracks) == 2:
        # inputs[0] is the microphone, inputs[1] the system audio that the speakers played.
        emit("progress", stage="aec", message="スピーカーから回り込んだ音を除去しています")
        from .aec import cancel_echo

        tracks[0], delay = cancel_echo(tracks[0], tracks[1])
        separate = True
        if delay is None:
            emit("progress", stage="aec", result="none", message="回り込みは見つかりませんでした（ヘッドホン使用など）")
        else:
            emit("progress", stage="aec", result="done", message="エコー除去が完了しました", delay_ms=round(delay / 16, 1))
    mixed = audio.mix(tracks, gains)
    if args.mixed_output:
        import soundfile as sf

        sf.write(args.mixed_output, mixed, audio.SAMPLE_RATE, subtype="PCM_16")
    duration = len(mixed) / audio.SAMPLE_RATE
    if duration < 0.5:
        emit("error", message="audio is empty")
        return 3

    emit("progress", stage="model", message="モデルを準備しています", model=args.model)
    from .transcribe import transcribe_track

    language = None if args.language == "auto" else args.language
    passes = [audio.apply_gain(t, g) for t, g in zip(tracks, gains)] if separate else [mixed]
    started = time.monotonic()
    segments: list[dict] = []
    detected = language
    for i, track in enumerate(passes):
        label = "文字起こし中" + (f" ({i + 1}/{len(passes)})" if len(passes) > 1 else "")
        emit("progress", stage="transcribing", message=label, duration=duration, step=i + 1, steps=len(passes))
        found, lang = transcribe_track(track, model=args.model, language=language)
        segments += found
        detected = detected or lang
    segments.sort(key=lambda s: s["start"])
    elapsed = time.monotonic() - started

    transcript = {
        "language": detected,
        "duration": round(duration, 2),
        "model": args.model,
        "segments": segments,
        "text": "\n".join(s["text"] for s in segments),
    }
    out = Path(args.output)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(transcript, ensure_ascii=False, indent=2), encoding="utf-8")
    emit("done", output=str(out), duration=duration, elapsed=round(elapsed, 1), segments=len(segments))
    return 0


def cmd_prepare(args: argparse.Namespace) -> int:
    """Download the model (and load MLX once) so the first transcription starts at once."""
    emit("progress", stage="download", message="モデルをダウンロードしています", model=args.model)
    from huggingface_hub import snapshot_download

    path = snapshot_download(repo_id=args.model)
    emit("progress", stage="model", message="モデルを準備しています", model=args.model)
    import mlx.core  # noqa: F401  (fails early if MLX cannot run on this Mac)

    emit("done", model=args.model, path=path)
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="gijiroku-worker")
    sub = parser.add_subparsers(dest="command", required=True)

    t = sub.add_parser("transcribe", help="mix the inputs and transcribe them")
    t.add_argument("--input", action="append", required=True, help="audio file (repeatable)")
    t.add_argument("--language", default="ja", help="language code, or 'auto'")
    t.add_argument("--model", default=DEFAULT_MODEL, help="Hugging Face repo of an MLX Whisper model")
    t.add_argument("--output", required=True, help="path of the transcript JSON")
    t.add_argument(
        "--echo-cancel",
        action="store_true",
        help="with two inputs (mic, then system audio): remove the system audio's echo from the mic first",
    )
    t.add_argument("--mixed-output", help="also write the mixed audio (16 kHz WAV) here")
    t.set_defaults(func=cmd_transcribe)

    p = sub.add_parser("prepare", help="download the model ahead of the first transcription")
    p.add_argument("--model", default=DEFAULT_MODEL, help="Hugging Face repo of an MLX Whisper model")
    p.set_defaults(func=cmd_prepare)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        return args.func(args)
    except Exception as exc:  # report every failure as an event the app can show
        emit("error", message=f"{type(exc).__name__}: {exc}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
