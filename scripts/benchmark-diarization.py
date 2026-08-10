#!/usr/bin/env python3
"""Benchmark the native diarizer against every local WAV/RTTM fixture.

The scorer follows the standard DER decomposition (miss + false alarm +
speaker confusion) with a global one-to-one speaker mapping.  It reports both
strict scoring, including overlap, and the common 250 ms collar/no-overlap
policy used by many diarization benchmarks.
"""

from __future__ import annotations

import argparse
import csv
import itertools
import json
import subprocess
import sys
import tempfile
from dataclasses import dataclass
from pathlib import Path


@dataclass(frozen=True)
class Segment:
    speaker: str
    start: float
    end: float


@dataclass(frozen=True)
class Score:
    reference: float
    miss: float
    false_alarm: float
    confusion: float

    @property
    def error(self) -> float:
        return self.miss + self.false_alarm + self.confusion

    @property
    def der(self) -> float:
        return self.error / self.reference if self.reference else 0.0


def parse_thresholds(value: str) -> list[float]:
    """Accept comma-separated values or inclusive START:END:STEP ranges."""
    if ":" not in value:
        return sorted({float(item) for item in value.split(",") if item.strip()})

    start, end, step = (float(item) for item in value.split(":"))
    if step <= 0 or end < start:
        raise argparse.ArgumentTypeError("threshold range must be START:END:positive STEP")
    values: list[float] = []
    current = start
    while current <= end + step / 100:
        values.append(round(current, 6))
        current += step
    return values


def read_rttm(path: Path) -> list[Segment]:
    segments: list[Segment] = []
    for line in path.read_text().splitlines():
        fields = line.split()
        if not fields or fields[0] != "SPEAKER":
            continue
        start = float(fields[3])
        segments.append(Segment(fields[7], start, start + float(fields[4])))
    if not segments:
        raise ValueError(f"no SPEAKER rows in {path}")
    return segments


def read_prediction(path: Path) -> list[Segment]:
    payload = json.loads(path.read_text())
    return [
        Segment(str(item["speakerID"]), float(item["start"]), float(item["end"]))
        for item in payload["segments"]
        if float(item["end"]) > float(item["start"])
    ]


def active_speakers(segments: list[Segment], time: float) -> frozenset[str]:
    return frozenset(segment.speaker for segment in segments if segment.start <= time < segment.end)


def optimal_mapping(weights: dict[tuple[str, str], float]) -> dict[str, str]:
    references = sorted({pair[0] for pair in weights})
    hypotheses = sorted({pair[1] for pair in weights})
    if not references or not hypotheses:
        return {}

    # Exhaustive assignment is exact and remains tiny for the local fixtures.
    # Fall back to a bitmask dynamic program if a future fixture has >8 labels.
    if max(len(references), len(hypotheses)) <= 8:
        best_score = -1.0
        best_mapping: dict[str, str] = {}
        if len(hypotheses) <= len(references):
            for selected in itertools.permutations(references, len(hypotheses)):
                candidate = dict(zip(hypotheses, selected))
                score = sum(weights.get((reference, hypothesis), 0.0) for hypothesis, reference in candidate.items())
                if score > best_score:
                    best_score, best_mapping = score, candidate
        else:
            for selected in itertools.permutations(hypotheses, len(references)):
                candidate = dict(zip(selected, references))
                score = sum(weights.get((reference, hypothesis), 0.0) for hypothesis, reference in candidate.items())
                if score > best_score:
                    best_score, best_mapping = score, candidate
        return best_mapping

    # State is the set of hypotheses already assigned. Unmatched references are
    # permitted, which is equivalent to assigning them to zero-weight dummies.
    states: dict[int, tuple[float, dict[str, str]]] = {0: (0.0, {})}
    for reference in references:
        next_states = dict(states)
        for mask, (score, mapping) in states.items():
            for index, hypothesis in enumerate(hypotheses):
                if mask & (1 << index):
                    continue
                new_mask = mask | (1 << index)
                new_score = score + weights.get((reference, hypothesis), 0.0)
                if new_score > next_states.get(new_mask, (-1.0, {}))[0]:
                    next_states[new_mask] = (new_score, {**mapping, hypothesis: reference})
        states = next_states
    return max(states.values(), key=lambda item: item[0])[1]


def score(
    reference: list[Segment],
    hypothesis: list[Segment],
    *,
    collar: float,
    ignore_overlap: bool,
) -> Score:
    boundaries = sorted(
        {point for segment in reference + hypothesis for point in (segment.start, segment.end)}
        | {
            max(0.0, point + offset)
            for segment in reference
            for point in (segment.start, segment.end)
            for offset in (-collar, collar)
        }
    )
    reference_boundaries = [point for segment in reference for point in (segment.start, segment.end)]
    regions: list[tuple[float, frozenset[str], frozenset[str]]] = []
    weights: dict[tuple[str, str], float] = {}

    for start, end in zip(boundaries, boundaries[1:]):
        if end <= start:
            continue
        midpoint = (start + end) / 2
        reference_active = active_speakers(reference, midpoint)
        hypothesis_active = active_speakers(hypothesis, midpoint)
        if collar and any(abs(midpoint - boundary) < collar for boundary in reference_boundaries):
            continue
        if ignore_overlap and len(reference_active) > 1:
            continue
        duration = end - start
        regions.append((duration, reference_active, hypothesis_active))
        for reference_speaker in reference_active:
            for hypothesis_speaker in hypothesis_active:
                pair = (reference_speaker, hypothesis_speaker)
                weights[pair] = weights.get(pair, 0.0) + duration

    mapping = optimal_mapping(weights)
    reference_time = miss = false_alarm = confusion = 0.0
    for duration, reference_active, hypothesis_active in regions:
        reference_count = len(reference_active)
        hypothesis_count = len(hypothesis_active)
        correct = sum(
            1
            for hypothesis_speaker in hypothesis_active
            if mapping.get(hypothesis_speaker) in reference_active
        )
        reference_time += reference_count * duration
        miss += max(0, reference_count - hypothesis_count) * duration
        false_alarm += max(0, hypothesis_count - reference_count) * duration
        confusion += (min(reference_count, hypothesis_count) - correct) * duration

    return Score(reference_time, miss, false_alarm, confusion)


def run(command: list[str], *, cwd: Path, quiet: bool = False) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        command,
        cwd=cwd,
        check=True,
        text=True,
        stdout=subprocess.DEVNULL if quiet else None,
        stderr=subprocess.DEVNULL if quiet else None,
    )


def score_fields(prefix: str, result: Score) -> dict[str, str]:
    return {
        f"{prefix}_der": f"{result.der:.6f}",
        f"{prefix}_miss": f"{result.miss / result.reference if result.reference else 0:.6f}",
        f"{prefix}_false_alarm": f"{result.false_alarm / result.reference if result.reference else 0:.6f}",
        f"{prefix}_confusion": f"{result.confusion / result.reference if result.reference else 0:.6f}",
        f"{prefix}_reference_seconds": f"{result.reference:.6f}",
        f"{prefix}_error_seconds": f"{result.error:.6f}",
    }


def summarize(rows: list[dict[str, str]], policy: str) -> None:
    print(f"\n{policy.replace('_', ' ').title()} results (lower DER is better)")
    print("mode   threshold  macro-DER  pooled-DER  count-accuracy")
    for mode in ("auto", "known"):
        mode_rows = [row for row in rows if row["mode"] == mode]
        for threshold in sorted({row["threshold"] for row in mode_rows}, key=float):
            group = [row for row in mode_rows if row["threshold"] == threshold]
            macro = sum(float(row[f"{policy}_der"]) for row in group) / len(group)
            error = sum(float(row[f"{policy}_error_seconds"]) for row in group)
            reference = sum(float(row[f"{policy}_reference_seconds"]) for row in group)
            correct = sum(row["reference_speakers"] == row["detected_speakers"] for row in group)
            print(f"{mode:<7}{float(threshold):>8.3f}{macro:>11.2%}{error/reference:>12.2%}{correct/len(group):>16.0%}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--thresholds",
        type=parse_thresholds,
        default=parse_thresholds("0.50:0.90:0.05"),
        help="comma list or inclusive START:END:STEP (default: 0.50:0.90:0.05)",
    )
    parser.add_argument("--model-dir", type=Path)
    parser.add_argument("--fixture-root", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--skip-build", action="store_true")
    parser.add_argument("--repetitions", type=int, default=1)
    args = parser.parse_args()
    if args.repetitions < 1:
        parser.error("--repetitions must be at least 1")

    project_root = Path(__file__).resolve().parent.parent
    package_root = project_root / "Parrocchettami"
    fixture_root = args.fixture_root or (project_root / "test-assets" / "audio")
    model_directory = args.model_dir or (
        Path.home() / "Library" / "Application Support" / "Parrocchettami" / "diarization-models"
    )
    if not model_directory.is_dir():
        parser.error(f"model directory does not exist: {model_directory}")

    if not args.skip_build:
        run(["swift", "build", "-c", "release", "--product", "ParrocchettamiDiarizer"], cwd=package_root)
    bin_path = subprocess.check_output(
        ["swift", "build", "-c", "release", "--show-bin-path"], cwd=package_root, text=True
    ).strip()
    helper = Path(bin_path) / "ParrocchettamiDiarizer"
    fixtures = sorted(fixture_root.rglob("*.rttm"))
    if not fixtures:
        parser.error(f"no RTTM fixtures under {fixture_root}")

    rows: list[dict[str, str]] = []
    total_runs = len(fixtures) * len(args.thresholds) * 2 * args.repetitions
    completed = 0
    with tempfile.TemporaryDirectory(prefix="parrocchettami-diarization-benchmark-") as temp_name:
        temp = Path(temp_name)
        for reference_path in fixtures:
            wav_path = reference_path.with_suffix(".wav")
            reference = read_rttm(reference_path)
            reference_speakers = len({segment.speaker for segment in reference})
            for mode in ("auto", "known"):
                for threshold in args.thresholds:
                    for repetition in range(1, args.repetitions + 1):
                        output_path = temp / (
                            f"{reference_path.stem}-{mode}-{threshold:.3f}-r{repetition}.json"
                        )
                        command = [
                            str(helper), "--input", str(wav_path), "--model-dir", str(model_directory),
                            "--output", str(output_path), "--threshold", str(threshold),
                        ]
                        if mode == "known":
                            command.extend(["--speakers", str(reference_speakers)])
                        run(command, cwd=package_root, quiet=True)
                        hypothesis = read_prediction(output_path)
                        strict = score(reference, hypothesis, collar=0.0, ignore_overlap=False)
                        forgiving = score(reference, hypothesis, collar=0.25, ignore_overlap=True)
                        row = {
                            "fixture": str(reference_path.relative_to(fixture_root)),
                            "mode": mode,
                            "threshold": f"{threshold:.6f}",
                            "repetition": str(repetition),
                            "reference_speakers": str(reference_speakers),
                            "detected_speakers": str(len({segment.speaker for segment in hypothesis})),
                            "detected_segments": str(len(hypothesis)),
                            **score_fields("strict", strict),
                            **score_fields("collar250_nooverlap", forgiving),
                        }
                        rows.append(row)
                        completed += 1
                        print(
                            f"[{completed:>3}/{total_runs}] {reference_path.stem:<28} {mode:<5} "
                            f"t={threshold:.3f} r={repetition} "
                            f"speakers={row['detected_speakers']}/{reference_speakers} "
                            f"DER={strict.der:.1%}",
                            flush=True,
                        )

    output_path = args.output or Path("/private/tmp/parrocchettami-diarization-benchmark.csv")
    output_path.parent.mkdir(parents=True, exist_ok=True)
    with output_path.open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)

    summarize(rows, "strict")
    summarize(rows, "collar250_nooverlap")
    print(f"\nDetailed results: {output_path}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except subprocess.CalledProcessError as error:
        print(f"benchmark command failed ({error.returncode}): {' '.join(error.cmd)}", file=sys.stderr)
        raise SystemExit(error.returncode)
