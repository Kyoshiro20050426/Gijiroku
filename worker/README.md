# gijiroku-worker

Gijiroku の文字起こし処理です。アプリ本体が `uv run` で呼び出します。単体でも動きます。
The transcription worker of Gijiroku. The app runs it with `uv run`; it also works on its own.

```bash
# モデルを先にダウンロードする / download the model ahead of time
uv run --project worker gijiroku-worker prepare

# 文字起こし / transcribe
uv run --project worker gijiroku-worker transcribe \
  --input mic.caf --input system.caf --echo-cancel \
  --language ja --output transcript.json
```

- 入力は1つ以上の音声ファイル（soundfile が読める形式: WAV / CAF / AIFF / FLAC など）。
  Inputs are one or more audio files that soundfile can read (WAV, CAF, AIFF, FLAC, …).
- `--echo-cancel` を付けると、1つ目（マイク）から2つ目（システム音声）の回り込みを WebRTC AEC3 で除き、トラックごとに文字起こしして時刻順に並べます。
  With `--echo-cancel`, the echo of the second input (system audio) is removed from the first (microphone) with WebRTC AEC3, and each track is transcribed separately and merged by time.
- 標準出力に1行1件の JSON でイベント（`progress` / `done` / `error`）を出します。
  Events (`progress` / `done` / `error`) are printed to stdout as one JSON object per line.
