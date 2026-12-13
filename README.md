# Gijiroku

会議や授業を録音して、文字起こしと議事録づくりまでを Mac の中で行うアプリです。

- 画面左上に小さな操作パネルが常に表示され、録音・停止・停止タイマーを操作できます
- 録音が終わると、Apple Silicon 向けの [mlx-whisper](https://github.com/ml-explore/mlx-examples/tree/main/whisper)（`large-v3-turbo`）で自動的に文字起こしします
- 推論開始ページで推論エンジンを選び、議事録（Markdown）を作ります。OpenAI 互換 API であれば、自前のサーバー、OpenAI、Ollama、LM Studio などを使えます
- 議事録は指定したフォルダに保存されます。Obsidian の vault を指定すると、そのままノートとして扱えます

> 開発中（第1段階）です。Gemini / Anthropic の API、エンジンの自動切り替え、電源待ちの待ち行列、Googleドライブなどへのバックアップは今後追加します。

## 動作環境

- Apple Silicon の Mac
- macOS 14 (Sonoma) 以降
- [uv](https://docs.astral.sh/uv/)（文字起こしの Python 環境を自動で用意するのに使います）

## ビルド

```bash
git clone <this repository>
cd gijiroku
./scripts/build-app.sh
open dist/Gijiroku.app
```

Xcode（またはコマンドラインツール）に含まれる Swift 5.10 以降が必要です。

## 初回の設定

1. 起動すると設定画面が開きます
2. 「推論エンジン」で使う API を追加します（ベースURL、モデル名、必要なら APIキー）
   - 例: Ollama なら `http://localhost:11434/v1`
   - APIキーは macOS のキーチェーンに保存され、設定ファイルには書かれません
3. 「議事録の保存先」でフォルダ（Obsidian の vault など）を選びます

最初の文字起こしでは、Python 環境の作成と Whisper モデル（約 1.6GB）のダウンロードに数分かかります。2回目以降は、60分の音声を数分で処理します。

## 使い方

1. 操作パネルで音源（マイク / システム音声 / 両方）を選び、「録音」を押します
   - システム音声を録るには「画面収録」の許可が必要です（画面そのものは記録しません）
   - タイマーボタンから「何分後」または「時刻」で自動停止を設定でき、+5 / +15 / +30 で延長できます
2. 停止すると文字起こしが自動で始まります
3. Dock のアイコンをクリックして推論開始ページを開き、エンジンと構成（自動判定 / ミーティング / 授業ノート）を選んで「推論開始」を押します

録音ファイルと書き起こしは `~/Library/Application Support/Gijiroku/Recordings/` に保存されます。

## 構成

| パス | 内容 |
|---|---|
| `Sources/Gijiroku/` | SwiftUI / AppKit のアプリ本体（録音、UI、要約、議事録の書き出し） |
| `worker/` | 文字起こしワーカー（Python, mlx-whisper）。アプリが `uv run` で呼び出します |
| `scripts/build-app.sh` | `.app` を組み立てて ad-hoc 署名します |

## ライセンス

MIT
