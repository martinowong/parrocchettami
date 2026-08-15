# Parrocchettami

A native macOS app for local, offline audio transcription using NVIDIA Parakeet speech recognition. No cloud, no Python, no internet required after initial setup.

## Features

- **Drag & drop or file picker** — WAV, MP3, M4A, FLAC, OGG Opus, OPUS, AIFF
- **WhatsApp voice notes** — built-in OPUS decoding via bundled `opusdec`
- **Live microphone recording** — real-time waveform, mic selector, pause/resume, timer
- **Multilingual transcription** — 25 European languages via Parakeet TDT 0.6B v3 auto-detection
- **Four output formats**
  - **Markdown** — rendered Markdown with source-aware editing and formatting controls
  - **Rich Text** — native attributed text with bold, italic, and underline
  - **Timestamped** — word-level timestamps with adjustable phrase grouping
  - **SRT** — punctuation-aware, wrapped subtitle cues
- **Cancel transcription** — abort long-running transcriptions
- **Edit & search** — edit plain text results, undo edits (up to 50 steps), find text
- **Recoverable history** — a small versioned index plus one file per transcript, per-entry salvage, backup recovery, reopen/export/delete
- **Autosaved corrections** — edited text, rich text, format, and phrase grouping persist with each transcript
- **Confidence review** — highlight words below 72% model confidence for quick correction
- **Correctable speaker labels** — identify who spoke when on-device by choosing 2–4 speakers, then select transcript words to reassign or create a speaker
- **Recoverable archive** — archive and restore transcripts without counting them against the configurable recent-history limit
- **In-app updates** — Sparkle-powered update checks for new releases
- **Fast & local** — Metal-accelerated on Apple Silicon, everything stays on your Mac
- **Copy & export** — copy to clipboard or save as `.md`, `.rtf`, `.txt`, or `.srt`

## Requirements

- macOS 14 (Sonoma) or later for the bundled Metal CLI
- Apple Silicon for the published DMG; Intel remains supported for source builds with the CPU CLI
- ~707 MB disk space for the speech model
- ~3 MB for the parakeet-cli binary
- `opusdec` is bundled in release builds for OPUS/WhatsApp audio files; source packaging uses `opus-tools`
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

The app appears in your Dock with a custom icon. The status pill shows green "Ready" once the model is found.

## Usage

### Transcribe a file
1. Drag an audio file onto the **Open File** card, or click it to browse (⌘O)
2. Wait for transcription — language is detected automatically and audio duration is shown during progress
3. Switch between **Markdown** / **Rich Text** / **Timestamped** / **SRT** using the format control
4. Adjust phrase grouping with the **Short ↔ Long** slider
5. Click **Copy** or **Export** to save

### Record live audio
1. Click the **Record** button (⌘R)
2. Grant microphone permission if prompted
3. Speak — the waveform animates in real time, timer shows elapsed time
4. Click again to **pause**, click once more to resume
5. Click **Done** (⌘↩) to stop and transcribe
6. Or click **Cancel** during transcription to abort

### Edit a transcript
1. In **Markdown** or **Rich Text** mode, click the pencil icon to enter edit mode
2. Make changes — undo is available while editing
3. To correct speaker labels, select transcript words and use **Assign speaker**; choose an existing speaker, create a new one, or remove the assignment
4. Corrections are autosaved after a short delay; the header shows saving state
5. Use reset to restore the original model transcript and speaker labels
6. Copy or export the edited version

### Review uncertain words
1. Open a transcript that contains word timing and confidence data
2. Click the warning-triangle control in the transcript toolbar
3. Words below 72% confidence are highlighted in orange
4. Click the pencil to correct them; edits are saved automatically

### Microphone selection
Use the dropdown below the Record button to choose a different mic. Click the refresh icon to re-scan available devices.

### History
Past transcriptions appear in the sidebar with a short text preview. Search checks both titles and transcript contents. Use a row's context menu to rename, export, archive, restore, or delete it. The Settings window controls how many recent, unarchived transcripts are retained; archived transcripts are protected from that limit. **Clear History** wipes all history.

### Speaker labels
In **Settings → Experimental**, enable **Identify speakers** and choose 2–4 people. The first use downloads roughly 25 MB of local diarization models. If a label is wrong, enter transcript edit mode before making text or formatting corrections, select the affected words, and use **Assign speaker**. Speaker corrections update Markdown, Rich Text, timestamped, and SRT output and persist in history.

## How It Works

Parrocchettami wraps [parakeet.cpp](https://github.com/mudler/parakeet.cpp) — a C++/ggml port of NVIDIA's Parakeet ASR models. When you start a transcription:

1. Audio is converted to 16kHz mono WAV (`afconvert` with a streaming AVFoundation fallback, or bundled `opusdec` for OGG Opus/OPUS)
2. `parakeet-cli` is called as a subprocess with the GGUF model in multilingual auto-detect mode
3. JSON is parsed strictly from stdout while stderr remains available for diagnostics
4. Long forced-boundary chunks overlap and duplicate boundary words are removed
5. Results are formatted according to the selected output mode and grouping setting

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
│   │   ├── SpeakerDiarization.swift # Local speaker-segment processing and word attribution
│   │   ├── ProcessRunner.swift  # Subprocess runner with cancellation
│   │   ├── TemporaryRecordingStore.swift # Recording ownership and cleanup
│   │   ├── AppUpdater.swift     # Sparkle in-app update integration
│   │   ├── ModelInstaller.swift # Model download & checksum verification
│   │   └── HistoryManager.swift # Indexed per-transcript history and recovery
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
make test-diarization       # Run the real-audio speaker diarization regression fixtures
make benchmark-diarization  # Sweep thresholds and report DER components
```

## Troubleshooting

**"parakeet-cli not found"** — Run `./setup.sh` to download the binary and model.

**Model not found** — Ensure `models/tdt-0.6b-v3-q5_k.gguf` exists (~707 MB). Run `./setup.sh` again if needed.

**"Cannot copy audio file"** — If the project is in Documents/Desktop/Downloads, macOS TCC may block file access. Move the project to a non-protected location (e.g. `~/Developer/`).

**Recording produces silence or wrong mic** — Use the dropdown below the Record button to select the correct microphone. Click the refresh icon to re-scan.

**Microphone access denied** — System Settings → Privacy & Security → Microphone → enable Terminal (or Parrocchettami if running as .app).

**App won't open (Gatekeeper)** — Right-click the app → **Open** on first launch. Current releases are ad-hoc signed and are not notarized.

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
