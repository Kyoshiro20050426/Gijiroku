# Gijiroku

[English](README.en.md)

会議や授業を録音して、文字起こしから議事録づくりまでを行う Mac アプリです。文字起こしは Mac の中だけで行い、要約には好きな AI（OpenAI・Gemini・Anthropic・OpenAI 互換サーバー・Ollama・LM Studio）を使えます。

- 画面左上に小さな操作パネルが常に表示され、録音・停止・停止タイマーを操作できます（⌥⌘R でどこからでも操作できます）
- マイク・システム音声（Zoom などの相手の声）・その両方を録音できます。両方録ったときは、スピーカーからマイクに回り込んだ音を WebRTC のエコーキャンセラで除きます
- 録音が終わると、[mlx-whisper](https://github.com/ml-explore/mlx-examples/tree/main/whisper)（`large-v3-turbo`）で自動的に文字起こしします。音声は外に送りません
- 推論開始ページでエンジンと構成（自動判定 / ミーティング / 授業ノート / 自作のテンプレート）を選び、議事録（Markdown）を書き出します。Obsidian の vault を保存先にすれば、そのままノートになります
- 「自動」では登録したエンジンを優先順位どおりに試し、つながらなければ次へ進みます。ローカルのモデルはバッテリー駆動中は使わず、電源につないだときに自動で要約します
- 既存の音声・動画ファイルも取り込めます
- Google ドライブなどの同期フォルダへバックアップし、アップロードを確かめてから Mac 内の音声を自動で削除できます

## 動作環境

- Apple Silicon の Mac、macOS 14 (Sonoma) 以降
- [uv](https://docs.astral.sh/uv/)（文字起こしの Python 環境を自動で用意します）
  ```bash
  brew install uv
  ```

## インストール

[Releases](../../releases) から `Gijiroku-x.y.z.zip` をダウンロードして展開し、`Gijiroku.app` を「アプリケーション」フォルダに移します。

このアプリは Apple の公証を受けていないため、初回はそのままでは開けません。次のどちらかで開いてください。

- 一度開こうとしたあと、システム設定 > プライバシーとセキュリティ の下にある「このまま開く」を押す
- ターミナルで次を実行する
  ```bash
  xattr -dr com.apple.quarantine /Applications/Gijiroku.app
  ```

## ソースからビルド

Xcode（またはコマンドラインツール）に含まれる Swift 5.10 以降が必要です。

```bash
git clone https://github.com/Kyoshiro20050426/Gijiroku.git
cd Gijiroku
./scripts/build-app.sh
open dist/Gijiroku.app
```

ad-hoc 署名のため、ビルドし直すとマイクや画面収録の許可を求められ直すことがあります。

アイコンの元画像は `art/` にあります（通常時は緑、録音中は赤）。差し替えたときは `swift scripts/make-icons.swift` で `Resources/` のアイコンを作り直してください。

### テスト

```bash
swift test                                  # アプリ
(cd worker && uv run pytest)                # 文字起こしワーカー
python3 scripts/check-strings.py            # 英訳の抜け
```

プルリクエストと main へのプッシュでは、GitHub Actions が同じものを実行します（`.github/workflows/ci.yml`）。

## はじめに

初回起動時のガイドで次を設定します（あとからメニューの「はじめにのガイド…」でも開けます）。

1. **議事録の保存先**: Markdown を書き出すフォルダ。Obsidian の vault がおすすめです
2. **アクセスの許可**: マイク、画面収録とシステム音声の録音（画面そのものは記録しません）、通知
3. **文字起こしの準備**: Python 環境の作成と Whisper モデル（約 1.6GB）のダウンロード
4. **推論エンジン**: 使う AI を登録します。API キーは macOS のキーチェーンに保存され、設定ファイルには書かれません

| 種類 | ベースURL の例 | 備考 |
|---|---|---|
| OpenAI | `https://api.openai.com/v1` | API キーが必要 |
| Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` | API キーが必要 |
| Anthropic | `https://api.anthropic.com/v1` | API キーが必要 |
| OpenAI 互換 | `https://example.com/v1` | 自前・学内のサーバーなど |
| Ollama | `http://localhost:11434/v1` | ローカル（電源接続時のみ） |
| LM Studio | `http://localhost:1234/v1` | ローカル（電源接続時のみ） |

## 使い方

1. 操作パネルで音源（マイク / システム音声）を選び、録音ボタン（または ⌥⌘R）を押します
   - タイマーボタンで「何分後」か「時刻」で自動停止できます。+5 / +15 / +30 で延長でき、停止5分前には通知から10分延長できます
2. 停止すると文字起こしが自動で始まります
3. Dock のアイコンをクリックして推論開始ページを開き、エンジンと構成を選んで「推論開始」を押します

構成テンプレートは `~/Library/Application Support/Gijiroku/Templates/` の Markdown ファイルです。編集したり、新しいファイルを置いたりすると選択肢に反映されます。

録音と書き起こしは `~/Library/Application Support/Gijiroku/Recordings/` に保存されます。

## 設定でできること

- **バックアップ**: 文字起こしが終わった録音を同期フォルダの `Gijiroku/` に保存します（音声は FLAC）。アップロードの完了を確かめ、指定した日数（既定は1日）が過ぎたら Mac 内の音声と書き起こしを削除し、以後はバックアップから読み込みます。議事録は削除しません
- **録音中の電源**: 録音中は自動でスリープしません。「蓋を閉じてもスリープしない」を有効にすると、`pmset disablesleep` を録音中だけ切り替えます。そのために `/etc/sudoers.d/gijiroku` に次の1行を追加します（管理者パスワードが1回必要、設定画面から削除できます）
  ```
  <ユーザー名> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
  ```
  バッテリー駆動中は残量 20% で警告し、10% で録音を停止・保存します（変更できます）
- **一般**: ⌥⌘R のショートカット、ログイン時の起動

## 構成

| パス | 内容 |
|---|---|
| `Sources/Gijiroku/` | SwiftUI / AppKit のアプリ本体 |
| `Resources/` | 翻訳（日本語が原文、`en.lproj` が英語） |
| `worker/` | 文字起こしワーカー（Python, mlx-whisper, WebRTC AEC）。アプリが `uv run` で呼び出します |
| `scripts/build-app.sh` | `.app` を組み立てて ad-hoc 署名します |
| `scripts/release.sh` | 配布用の zip を作ります |
| `scripts/check-strings.py` | 英語訳の抜けを調べます |

## ライセンス

[MIT](LICENSE)
