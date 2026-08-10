# ASR benchmark fixtures

This directory defines a small, reproducible multilingual transcription benchmark. The audio is downloaded locally rather than committed to Git.

## Dataset and license

The 15 clips are deterministic test rows from [LibriSpeech](https://huggingface.co/datasets/openslr/librispeech_asr) and [Multilingual LibriSpeech](https://huggingface.co/datasets/facebook/multilingual_librispeech), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). MLS was introduced in *MLS: A Large-Scale Multilingual Dataset for Speech Research* by Pratap et al. The source dataset cards contain the requested citations.

The manifest records the dataset, config, split, row index, source ID, ground-truth transcription, and pinned audio checksum for every clip. It covers English, Italian, French, German, and Spanish with three speakers per language. These are aligned audiobook excerpts chosen from widely separated test-set rows so WER measures transcription accuracy against complete references.

## Run

```bash
make setup-transcription-fixtures
make benchmark-transcription
make test-transcription
```

The setup command queries Hugging Face's public Dataset Viewer API, verifies that each row's source ID and transcript still match the manifest, downloads the original FLAC/OGG audio, and uses `ffmpeg` to make a canonical 16 kHz mono PCM WAV. It checks the WAV's SHA-256 digest on every later run. Downloaded audio lives under `downloads/` and is ignored by Git. Fixture preparation requires `ffmpeg`; it is test tooling and is not an app runtime dependency.

The benchmark performs the same 16 kHz mono WAV conversion used by the app, runs the bundled `parakeet-cli` and local GGUF model, then reports word error rate (WER), character error rate (CER), and real-time factor (RTF). It tests both the explicit language setting and auto-detection by default. Detailed CSV and JSON results are written to `/private/tmp`.

`make test-transcription` runs the same matrix with conservative per-language WER/CER regression limits from `thresholds.json`. These limits have headroom over the recorded baseline; they detect meaningful regressions rather than requiring bit-identical model prose or timing.

`baseline.json` records the first full accuracy run with the pinned q5 model and CLI. Runtime is intentionally excluded because it varies by Mac and system load; each benchmark still writes measured RTF to its generated summary.

WER normalization is deliberately transparent and language-agnostic: Unicode NFKC, case folding, punctuation/symbol removal, and whitespace folding. CER excludes spaces. The raw reference and hypothesis remain in the CSV so normalization cannot hide a model error.
