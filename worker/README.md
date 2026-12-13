# gijiroku-worker

Gijiroku の文字起こし処理です。アプリ本体が `uv run` で呼び出します。単体でも動きます。

```bash
uv run --project worker gijiroku-worker transcribe \
  --input mic.caf --input system.caf \
  --language ja --output transcript.json
```

- 入力は1つ以上の音声ファイル（soundfile が読める形式: WAV / CAF / AIFF / FLAC など）。複数あれば1本に混ぜてから文字起こしします。
- 標準出力に1行1件の JSON でイベント（`progress` / `done` / `error`）を出します。
