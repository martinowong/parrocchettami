# Parrocchettami

A native macOS app for local, offline audio transcription using NVIDIA Parakeet speech recognition. No cloud, no Python, no internet required after initial setup.

## Beta transcription engines

In **Settings → General**, turn on **Beta transcription engines** to select FluidAudio (Core ML) or Cohere Nano (Metal, Apple Silicon on macOS 26+). The default is Parakeet GGUF. Switching Beta off immediately restores GGUF without deleting models or changing saved transcripts. Engine changes are locked during recording, transcription, beta model setup, and active queues. When an engine does not support your default language it uses Auto-detect without erasing your preference.

Model downloads are opt-in. FluidAudio reuses its shared Parakeet v3 Core ML cache; Cohere reuses a complete timestamp-capable `~/.cache/cohere-metal/nano` export or installs checked weights under Application Support. FluidAudio detects language automatically; Cohere supports verbatim text and word timestamps but not word confidence. Building the helpers uses a pinned Cohere Git revision; optionally set `COHERE_SOURCE_DIR` to an existing matching checkout.

## Features

- **Drag & drop or file picker** — WAV, MP3, M4A, FLAC, OGG, OPUS, AIFF, AAC
- **WhatsApp voice notes** — built-in OPUS decoding via bundled `opusdec`
- **Live microphone recording** — real-time waveform, mic selector, pause/resume, timer
- **Multilingual transcription** — 25 European languages via Parakeet TDT 0.6B v3 (auto-detect or manual)
- **Batch queue** — stage several files, change their order or language, and export completed transcripts together
- **Four output formats**
  - **Markdown** — editable source with an inline formatting preview
  - **Rich Text** — editable text with formatting saved as RTF
  - **Timestamped** — word-level timestamps with adjustable phrase grouping
  - **SRT** — subtitle export with sentence grouping
- **Cancel transcription** — abort long-running transcriptions
- **Edit & search** — edit Markdown or Rich Text, undo changes and find text
- **Persistent history** — recent transcriptions saved locally, reopen/export/delete
- **Autosaved corrections** — edited text, rich text, language, format, and phrase grouping persist with each transcript
- **Confidence review** — highlight words below 72% model confidence for quick correction
- **Recoverable archive** — archive and restore transcripts without counting them against the configurable recent-history limit
- **In-app updates** — Sparkle-powered update checks for new releases
- **Fast & local** — Metal-accelerated on Apple Silicon, everything stays on your Mac
- **Copy & export** — copy to clipboard or save as `.md`, `.rtf`, `.txt` or `.srt`

## Requirements

- macOS 14 (Sonoma) or later for the bundled Metal CLI
- Apple Silicon or Intel Mac
- ~707 MB disk space for the speech model
- ~3 MB for the parakeet-cli binary
- `opusdec` for OPUS/WhatsApp audio files, either bundled at `bin/opusdec` or installed from `opus-tools`
- Microphone permission (for recording mode only)

## Resource Usage

| Resource | Estimate |
|----------|----------|
| **Disk** | ~707 MB model + ~3 MB CLI + ~30 MB app bundle |
| **RAM (idle)** | ~50 MB (SwiftUI app, no model loaded) |
| **RAM (transcribing)** | ~1–2 GB (model weights ~375 MB + KV cache / compute buffers) |
| **CPU** | Low overall; bursts during `afconvert` and model loading |
| **GPU** | Metal-accelerated inference on Apple Silicon; negligible on Intel |
| **Disk I/O** | Model read once per transcription from SSD; audio copied to temp dir |

RAM scales modestly with audio length — longer files produce larger KV caches, but the model weights dominate total usage. The model is loaded and freed per transcription job, not kept resident.

## Quick Start

```bash
# 1. Download the speech model and CLI binary (one-time)
./setup.sh

# 2. Build and launch the app
./run.sh
```

## Usage

### Start a transcription

Choose **New Transcription** (⌘N) and set the language if needed.

- **Choose Files…** (⌘O): click to browse or drop audio directly onto the panel. A single file starts immediately.
- **Record** (⌘R): choose a microphone, then click **Record**. Grant access when prompted. Use ⌘R to pause or resume and **Finish** (⌘↩) to transcribe. **Discard** asks before deleting the take.

### Transcribe several files

Select or drop multiple files to stage a queue. Use each row’s menu to reorder files or set a language, then click **Start Queue**. If an engine change leaves an unsupported language, **Use Auto-detect** updates only the affected waiting files. You can browse history while the queue runs. **Export All…** saves completed transcripts as Markdown.

### Edit and export

Use the pencil to edit **Markdown** or **Rich Text**. Changes save automatically. **Find** (⌘F) searches the open transcript. Use **Review** when word confidence is available.

**Timestamped** and **SRT** use the original timed words. Adjust phrase length with the slider. Choose **Copy** or **Export** (⇧⌘E) for the current format.

### Review uncertain words
1. Open a transcript that contains word timing and confidence data
2. Click the warning-triangle control in the transcript toolbar
3. Words below 72% confidence are highlighted in orange
4. Click the pencil to correct them; edits are saved automatically

### History
Past transcriptions appear in the sidebar with a short text preview. Search checks both titles and transcript contents. Use a row's context menu to rename, export, archive, restore, or delete it. The Settings window controls how many recent, unarchived transcripts are retained; archived transcripts are protected from that limit. **Clear History** wipes all history.

### Language selection
Use the language picker for the next transcription or set a default in **Settings → General**. Choices depend on the selected engine.

## How It Works

Parrocchettami wraps [parakeet.cpp](https://github.com/mudler/parakeet.cpp) — a C++/ggml port of NVIDIA's Parakeet ASR models. When you start a transcription:

1. Audio is converted to 16kHz mono WAV (`afconvert` for most formats, `opusdec` + `afconvert` for OPUS)
2. `parakeet-cli` is called as a subprocess with the GGUF model and optional language flag
3. JSON output (text + per-word timestamps) is parsed
4. Results are formatted according to the selected output mode and grouping setting

The model loads into RAM for each transcription (Metal GPU-accelerated on Apple Silicon), and is freed after completion. Everything runs locally.

## Project Structure

```
├── Parrocchettami/              # SwiftPM project
│   ├── Package.swift
│   ├── Sources/Parrocchettami/
│   │   ├── App.swift            # Entry point & window setup
│   │   ├── ContentView.swift    # Top-level layout & state management
│   │   ├── InputWorkspace.swift # Record/file cards, waveform, mic picker
│   │   ├── StatusViews.swift    # Status badge, progress bar, setup error
│   │   ├── TranscriptView.swift # Results, formatting, edit/search/undo
│   │   ├── TranscriptSearch.swift # Transcript text search
│   │   ├── AudioRecorder.swift  # Mic capture, peak metering, pause/resume
│   │   ├── AudioConverter.swift # Format conversion (afconvert, opusdec)
│   │   ├── Transcriber.swift    # CLI orchestration, JSON parsing, cancel
│   │   ├── ProcessRunner.swift  # Subprocess runner with cancellation
│   │   ├── AppUpdater.swift     # Sparkle in-app update integration
│   │   ├── ModelInstaller.swift # Model download & checksum verification
│   │   └── HistoryManager.swift # Persistent transcription history
│   └── Tests/
├── bin/                         # (downloaded) parakeet-cli binary
├── models/                      # (downloaded) GGUF speech model
├── scripts/                     # Build/packaging helper scripts
├── dmg/                         # DMG packaging assets (background)
├── dist/                        # Release DMG artifacts
├── parrocchettami.icon/         # Icon Composer app icon source
├── setup.sh                     # One-time dependency download
├── run.sh                       # Build .app bundle & launch
├── package-dmg.sh               # Release DMG build & signing
├── Makefile                     # Convenience targets
├── README.md                    # This file
├── AGENTS.md                    # Developer/agent reference
├── LICENSE
└── THIRD_PARTY_NOTICES.md
```

## Build Targets

```bash
make setup     # Download CLI + model
make build     # Compile the Swift app
make run       # Build & launch (env var → swift run)
make clean     # Remove build artifacts + downloaded dependencies
```

## Troubleshooting

**"parakeet-cli not found"** — Run `./setup.sh` to download the binary and model.

**Model not found** — Ensure `models/tdt-0.6b-v3-q5_k.gguf` exists (~707 MB). Run `./setup.sh` again if needed.

**"Cannot copy audio file"** — If the project is in Documents/Desktop/Downloads, macOS TCC may block file access. Move the project to a non-protected location (e.g. `~/Developer/`).

**Recording produces silence or wrong mic** — Use the dropdown below the Record button to select the correct microphone. Click the refresh icon to re-scan.

**Microphone access denied** — System Settings → Privacy & Security → Microphone → enable Terminal (or Parrocchettami if running as .app).

**App won't open (Gatekeeper)** — Right-click the app → **Open** on first launch. The app is unsigned.

**Language not working** — Ensure the language code is supported. See `ContentView.swift` → `supportedLanguages` for the full list.

**OPUS/WhatsApp audio not converting** — Ensure `opusdec` is bundled in `bin/opusdec` or installed via `brew install opus-tools`.

## License

Parrocchettami's source code is released under the GNU General Public
License, version 3 or later (GPL-3.0-or-later). See [LICENSE](LICENSE).

You may use, study, modify, and redistribute the app under the GPL. If you
distribute modified versions or binary builds, keep the same GPL freedoms,
include the license and notices, and make the corresponding source code
available under GPL-3.0-or-later.

Donations, sponsorships, paid support, and pay-what-you-want downloads are
welcome and compatible with this license. Parrocchettami is not intended to
include ads, tracking, or data sales.

Third-party components have their own licenses and attribution requirements.
See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), including:
- [parakeet.cpp](https://github.com/mudler/parakeet.cpp) - MIT
- [Parakeet TDT 0.6B v3 model](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) / GGUF conversion - CC BY 4.0
