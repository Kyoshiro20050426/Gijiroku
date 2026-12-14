# Gijiroku

[日本語](README.md)

A Mac app that records meetings and lectures and turns them into minutes. Transcription runs entirely on your Mac; for the summary you can use the AI you like (OpenAI, Gemini, Anthropic, any OpenAI-compatible server, Ollama, LM Studio).

- A small control panel always stays at the top left of the screen for recording, stopping and the stop timer (or press ⌥⌘R in any app)
- Record the microphone, system audio (the other side of a Zoom call, for example), or both. With both, the speaker echo picked up by the mic is removed with WebRTC's echo canceller
- When a recording ends, [mlx-whisper](https://github.com/ml-explore/mlx-examples/tree/main/whisper) (`large-v3-turbo`) transcribes it automatically. The audio never leaves your Mac
- On the summary page, choose an engine and a layout (automatic / meeting / lecture notes / your own template) to write the minutes as Markdown. Save them into an Obsidian vault and they are notes right away
- “Auto” tries your engines in priority order and moves on when one can't be reached. Local models are not used on battery; the summary runs automatically once you connect power
- Import existing audio and video files
- Back up to a synced folder such as Google Drive, and remove the audio from your Mac automatically once the upload is confirmed

## Requirements

- A Mac with Apple Silicon, macOS 14 (Sonoma) or later
- [uv](https://docs.astral.sh/uv/) (sets up the Python environment for transcription)
  ```bash
  brew install uv
  ```

## Install

Download `Gijiroku-x.y.z.zip` from [Releases](../../releases), unzip it and move `Gijiroku.app` to Applications.

The app is not notarized by Apple, so macOS blocks it the first time. Open it in one of these ways:

- Try to open it once, then click “Open Anyway” in System Settings > Privacy & Security
- Or run this in Terminal:
  ```bash
  xattr -dr com.apple.quarantine /Applications/Gijiroku.app
  ```

## Build from source

You need Swift 5.10 or later (Xcode or the Command Line Tools).

```bash
git clone https://github.com/Kyoshiro20050426/Gijiroku.git
cd Gijiroku
./scripts/build-app.sh
open dist/Gijiroku.app
```

The build is ad-hoc signed, so macOS may ask for the microphone and screen recording permissions again after each rebuild.

The icon artwork is in `art/` (green normally, red while recording). After changing it, run `swift scripts/make-icons.swift` to regenerate the icons in `Resources/`.

### Tests

```bash
swift test                                  # app
(cd worker && uv run pytest)                # transcription worker
python3 scripts/check-strings.py            # missing English translations
```

GitHub Actions runs the same checks on pull requests and pushes to main (`.github/workflows/ci.yml`).

## Getting started

The guide that opens on first launch walks you through these (reopen it any time with “Getting Started…” in the app menu):

1. **Minutes folder**: where the Markdown files go. An Obsidian vault works well
2. **Permissions**: microphone, screen & system audio recording (the screen itself is never recorded), notifications
3. **Transcription setup**: creates the Python environment and downloads the Whisper model (about 1.6 GB)
4. **Engines**: add the AI to use. API keys are stored in the macOS Keychain, never in a settings file

| Kind | Example base URL | Notes |
|---|---|---|
| OpenAI | `https://api.openai.com/v1` | API key required |
| Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` | API key required |
| Anthropic | `https://api.anthropic.com/v1` | API key required |
| OpenAI-compatible | `https://example.com/v1` | your own or your organization's server |
| Ollama | `http://localhost:11434/v1` | local (on power only) |
| LM Studio | `http://localhost:1234/v1` | local (on power only) |

## Usage

1. Choose the sources (microphone / system audio) in the control panel and press the record button (or ⌥⌘R)
   - The timer button stops the recording after a number of minutes or at a set time. Extend it with +5 / +15 / +30, or by 10 minutes from the notification 5 minutes before it stops
2. When you stop, transcription starts automatically
3. Click the Dock icon to open the summary page, choose an engine and a layout, and press “Summarize”

Layout templates are the Markdown files in `~/Library/Application Support/Gijiroku/Templates/`. Edit them or add new files and they show up as choices.

Recordings and transcripts are kept in `~/Library/Application Support/Gijiroku/Recordings/`.

## Settings

- **Backup**: copies transcribed recordings to `Gijiroku/` in a synced folder (audio as FLAC). Once the upload is confirmed and the chosen number of days has passed (1 by default), the audio and transcript are removed from your Mac and read from the backup from then on. Minutes are never removed
- **Power while recording**: your Mac does not sleep on its own while recording. With “Don't sleep when the lid is closed”, `pmset disablesleep` is switched on only while recording. For that, this line is added to `/etc/sudoers.d/gijiroku` (needs your admin password once; remove it in Settings):
  ```
  <user name> ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
  ```
  On battery, Gijiroku warns at 20% and stops and saves the recording at 10% (both adjustable)
- **General**: the ⌥⌘R shortcut, open at login

## Layout

| Path | Contents |
|---|---|
| `Sources/Gijiroku/` | The SwiftUI / AppKit app |
| `Resources/` | Translations (Japanese is the source text, `en.lproj` is English) |
| `worker/` | Transcription worker (Python, mlx-whisper, WebRTC AEC), run by the app with `uv run` |
| `scripts/build-app.sh` | Assembles the `.app` and signs it ad hoc |
| `scripts/release.sh` | Makes the zip for a release |
| `scripts/check-strings.py` | Reports missing English translations |

## License

[MIT](LICENSE)
