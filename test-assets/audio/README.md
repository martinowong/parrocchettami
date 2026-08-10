# Speaker diarization fixture

`pyannote-diarization-sample.wav` is the 30-second, 16 kHz mono WAV fixture
published with the [pyannote-audio tutorial](https://github.com/pyannote/pyannote-audio/tree/develop/tutorials/assets).
It contains two speakers (`speaker90` and `speaker91`) and one overlapping turn.

`pyannote-diarization-sample.rttm` is the matching reference annotation. RTTM
rows use the standard fields: recording ID, channel, start time, duration, and
speaker label. Labels are arbitrary: validate turn timing and speaker changes,
not the literal label names.

Downloaded 2026-08-09 from:

- https://github.com/pyannote/pyannote-audio/raw/develop/tutorials/assets/sample.wav
- https://raw.githubusercontent.com/pyannote/pyannote-audio/develop/tutorials/assets/sample.rttm

SHA-256:

- WAV: `c319b4abca767b124e41432d364fd7df006cb26bb79d09326c487d606a134e6e`
- RTTM: `d78fe62c69d8e6dcbb42c26adfce83faccb374c5a1e6d987fe37f85f1c173c87`

## Regression check

After the diarization models have been installed by the app, run the known-count
fixtures with:

```bash
make test-diarization
```

The check runs every `.wav`/`.rttm` pair in this directory and requires the
detected speaker count to match the RTTM reference plus at least 80% speaker-aligned
reference coverage. Override the default model directory with
`PARROCCHETTAMI_DIARIZATION_MODELS_DIR` when needed.

Each product regression fixture has a matching `.speakers` sidecar that exercises
the app's required speaker-count path. Automatic clustering remains available to
the benchmark for model research, but is not exposed in the app.

## Threshold benchmark

Run the reproducible DER threshold sweep with:

```bash
make benchmark-diarization
```

Unlike the smoke test, this runs every fixture in both automatic and
reference-speaker-count modes. It reports standard miss, false-alarm, and
speaker-confusion components with global one-to-one speaker mapping under two
policies:

- strict scoring, including overlapping speech and without a boundary collar;
- a 250 ms boundary collar with reference overlap excluded.

Detailed per-file results are written to
`/private/tmp/parrocchettami-diarization-benchmark.csv`. Override the fixture
set with `--fixture-root`, narrow thresholds with `--thresholds`, and use
`--repetitions` when checking determinism.
