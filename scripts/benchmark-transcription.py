#!/usr/bin/env python3
"""Measure multilingual Parrocchettami transcription WER, CER, and speed."""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import time
import unicodedata
import wave
from collections import defaultdict
from pathlib import Path


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def normalize(text: str) -> str:
    text = unicodedata.normalize("NFKC", text).casefold()
    characters = []
    for character in text:
        category = unicodedata.category(character)
        characters.append(" " if category.startswith(("P", "S")) else character)
    return " ".join("".join(characters).split())


def edit_counts(reference: list[str], hypothesis: list[str]) -> tuple[int, int, int]:
    # Each cell stores (total edits, substitutions, deletions, insertions).
    previous = [(index, 0, 0, index) for index in range(len(hypothesis) + 1)]
    for reference_index, reference_item in enumerate(reference, 1):
        current = [(reference_index, 0, reference_index, 0)]
        for hypothesis_index, hypothesis_item in enumerate(hypothesis, 1):
            if reference_item == hypothesis_item:
                current.append(previous[hypothesis_index - 1])
                continue
            substitution = previous[hypothesis_index - 1]
            deletion = previous[hypothesis_index]
            insertion = current[hypothesis_index - 1]
            candidates = [
                (substitution[0] + 1, substitution[1] + 1, substitution[2], substitution[3]),
                (deletion[0] + 1, deletion[1], deletion[2] + 1, deletion[3]),
                (insertion[0] + 1, insertion[1], insertion[2], insertion[3] + 1),
            ]
            current.append(min(candidates))
        previous = current
    _, substitutions, deletions, insertions = previous[-1]
    return substitutions, deletions, insertions


def parse_transcript(output: str) -> str:
    decoder = json.JSONDecoder()
    for index, character in enumerate(output):
        if character != "{":
            continue
        try:
            value, _ = decoder.raw_decode(output[index:])
        except json.JSONDecodeError:
            continue
        if isinstance(value, dict) and isinstance(value.get("text"), str):
            return value["text"]
    raise ValueError(f"no transcription JSON found; output tail: {output[-500:]}")


def run_checked(command: list[str], *, cwd: Path) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(command, cwd=cwd, text=True, capture_output=True)
    if result.returncode != 0:
        detail = (result.stdout + "\n" + result.stderr).strip()
        raise RuntimeError(
            f"command failed ({result.returncode}): {' '.join(command)}\n{detail[-2000:]}"
        )
    return result


def is_metal_out_of_memory(output: str) -> bool:
    normalized = output.casefold()
    return "kiogpucommandbuffercallbackerroroutofmemory" in normalized or (
        "ggml_metal" in normalized and "insufficient memory" in normalized
    )


def transcribe(
    cli: Path, model: Path, audio: Path, language: str | None, cwd: Path
) -> tuple[str, float, bool]:
    command = [
        str(cli),
        "transcribe",
        "--model",
        str(model),
        "--input",
        str(audio),
        "--json",
        "--timestamps",
    ]
    if language:
        command.extend(["--lang", language])

    started = time.perf_counter()
    result = subprocess.run(command, cwd=cwd, text=True, capture_output=True)
    combined = result.stdout + "\n" + result.stderr
    used_cpu_fallback = False
    if result.returncode != 0 and is_metal_out_of_memory(combined):
        environment = os.environ.copy()
        environment["PARAKEET_DEVICE"] = "cpu"
        result = subprocess.run(
            command, cwd=cwd, text=True, capture_output=True, env=environment
        )
        combined = result.stdout + "\n" + result.stderr
        used_cpu_fallback = True
    runtime = time.perf_counter() - started
    if result.returncode != 0:
        raise RuntimeError(
            f"parakeet-cli failed ({result.returncode}) for {audio.name}: {combined[-2000:]}"
        )
    return parse_transcript(combined), runtime, used_cpu_fallback


def model_path(project_root: Path) -> Path | None:
    names = [
        "tdt-0.6b-v3-q5_k.gguf",
        "tdt-0.6b-v3-q8_0.gguf",
        "tdt-0.6b-v3-f16.gguf",
    ]
    app_support = Path.home() / "Library" / "Application Support" / "Parrocchettami" / "models"
    for directory in (app_support, project_root / "models"):
        for name in names:
            candidate = directory / name
            if candidate.is_file():
                return candidate
    return None


def score_row(
    fixture: dict,
    mode: str,
    hypothesis: str,
    duration: float,
    runtime: float,
    used_cpu_fallback: bool,
) -> dict[str, str]:
    normalized_reference = normalize(fixture["reference"])
    normalized_hypothesis = normalize(hypothesis)
    reference_words = normalized_reference.split()
    hypothesis_words = normalized_hypothesis.split()
    substitutions, deletions, insertions = edit_counts(reference_words, hypothesis_words)
    word_errors = substitutions + deletions + insertions
    reference_characters = list(normalized_reference.replace(" ", ""))
    hypothesis_characters = list(normalized_hypothesis.replace(" ", ""))
    char_subs, char_deletions, char_insertions = edit_counts(
        reference_characters, hypothesis_characters
    )
    char_errors = char_subs + char_deletions + char_insertions
    return {
        "id": fixture["id"],
        "dataset": fixture["dataset"],
        "config": fixture["config"],
        "language": fixture["language"],
        "mode": mode,
        "reference": fixture["reference"],
        "hypothesis": hypothesis,
        "normalized_reference": normalized_reference,
        "normalized_hypothesis": normalized_hypothesis,
        "reference_words": str(len(reference_words)),
        "substitutions": str(substitutions),
        "deletions": str(deletions),
        "insertions": str(insertions),
        "word_errors": str(word_errors),
        "wer": f"{word_errors / len(reference_words) if reference_words else 0:.6f}",
        "reference_characters": str(len(reference_characters)),
        "character_errors": str(char_errors),
        "cer": f"{char_errors / len(reference_characters) if reference_characters else 0:.6f}",
        "audio_seconds": f"{duration:.6f}",
        "runtime_seconds": f"{runtime:.6f}",
        "rtf": f"{runtime / duration if duration else 0:.6f}",
        "cpu_fallback": str(used_cpu_fallback).lower(),
    }


def aggregate(rows: list[dict[str, str]]) -> dict[str, float | int]:
    count = len(rows)
    reference_words = sum(int(row["reference_words"]) for row in rows)
    word_errors = sum(int(row["word_errors"]) for row in rows)
    reference_characters = sum(int(row["reference_characters"]) for row in rows)
    character_errors = sum(int(row["character_errors"]) for row in rows)
    audio_seconds = sum(float(row["audio_seconds"]) for row in rows)
    runtime_seconds = sum(float(row["runtime_seconds"]) for row in rows)
    return {
        "cases": count,
        "macroWER": sum(float(row["wer"]) for row in rows) / count if count else 0,
        "pooledWER": word_errors / reference_words if reference_words else 0,
        "pooledCER": character_errors / reference_characters if reference_characters else 0,
        "audioSeconds": audio_seconds,
        "runtimeSeconds": runtime_seconds,
        "realTimeFactor": runtime_seconds / audio_seconds if audio_seconds else 0,
    }


def summarize(rows: list[dict[str, str]]) -> dict[str, dict]:
    groups: dict[tuple[str, str], list[dict[str, str]]] = defaultdict(list)
    for row in rows:
        groups[(row["mode"], row["language"])].append(row)

    print("\nResults (lower is better)")
    print("mode    lang  cases  pooled-WER  macro-WER  pooled-CER   RTF")
    summary: dict[str, dict] = {}
    for mode in sorted({row["mode"] for row in rows}):
        mode_rows = [row for row in rows if row["mode"] == mode]
        overall = aggregate(mode_rows)
        summary[mode] = {"overall": overall, "languages": {}}
        for language in sorted({row["language"] for row in mode_rows}):
            result = aggregate(groups[(mode, language)])
            summary[mode]["languages"][language] = result
            print(
                f"{mode:<8}{language:<6}{result['cases']:>5}"
                f"{result['pooledWER']:>12.1%}{result['macroWER']:>11.1%}"
                f"{result['pooledCER']:>12.1%}{result['realTimeFactor']:>7.2f}"
            )
        print(
            f"{mode:<8}{'all':<6}{overall['cases']:>5}"
            f"{overall['pooledWER']:>12.1%}{overall['macroWER']:>11.1%}"
            f"{overall['pooledCER']:>12.1%}{overall['realTimeFactor']:>7.2f}"
        )
    return summary


def check_thresholds(summary: dict[str, dict], path: Path, model: Path) -> list[str]:
    thresholds = json.loads(path.read_text())
    expected_model = thresholds.get("modelFile")
    if expected_model and model.name != expected_model:
        return [f"thresholds target {expected_model}, but benchmark used {model.name}"]

    failures: list[str] = []
    for mode, mode_summary in summary.items():
        groups = [("overall", mode_summary["overall"], thresholds.get("overall", {}))]
        groups.extend(
            (language, result, thresholds.get("languages", {}).get(language, {}))
            for language, result in mode_summary["languages"].items()
        )
        for label, result, limits in groups:
            for metric, limit_name in (
                ("pooledWER", "maxPooledWER"),
                ("pooledCER", "maxPooledCER"),
            ):
                if limit_name not in limits:
                    failures.append(f"{mode}/{label}: missing {limit_name} threshold")
                elif result[metric] > float(limits[limit_name]):
                    failures.append(
                        f"{mode}/{label}: {metric} {result[metric]:.1%} exceeds "
                        f"{float(limits[limit_name]):.1%}"
                    )
    return failures


def main() -> int:
    project_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--manifest",
        type=Path,
        default=project_root / "test-assets" / "asr" / "manifest.json",
    )
    parser.add_argument(
        "--fixture-directory",
        type=Path,
        default=project_root / "test-assets" / "asr" / "downloads",
    )
    parser.add_argument("--cli", type=Path, default=project_root / "bin" / "parakeet-cli")
    parser.add_argument("--model", type=Path)
    parser.add_argument("--mode", choices=("both", "known", "auto"), default="both")
    parser.add_argument("--language", action="append", dest="languages")
    parser.add_argument("--case", action="append", dest="case_ids")
    parser.add_argument("--limit", type=int)
    parser.add_argument(
        "--output",
        type=Path,
        default=Path("/private/tmp/parrocchettami-transcription-benchmark.csv"),
    )
    parser.add_argument("--max-pooled-wer", type=float)
    parser.add_argument("--thresholds", type=Path)
    args = parser.parse_args()

    model = args.model or model_path(project_root)
    if not args.cli.is_file() or not os.access(args.cli, os.X_OK):
        parser.error(f"parakeet-cli is missing or not executable: {args.cli}")
    if model is None or not model.is_file():
        parser.error("speech model not found; run make setup first or pass --model")
    if args.limit is not None and args.limit < 1:
        parser.error("--limit must be at least 1")

    manifest = json.loads(args.manifest.read_text())
    fixtures = manifest["cases"]
    if args.languages:
        wanted_languages = set(args.languages)
        fixtures = [fixture for fixture in fixtures if fixture["language"] in wanted_languages]
    if args.case_ids:
        wanted_cases = set(args.case_ids)
        fixtures = [fixture for fixture in fixtures if fixture["id"] in wanted_cases]
        missing = wanted_cases - {fixture["id"] for fixture in fixtures}
        if missing:
            parser.error(f"unknown or filtered fixture(s): {', '.join(sorted(missing))}")
    if args.limit is not None:
        fixtures = fixtures[: args.limit]
    if not fixtures:
        parser.error("no fixtures selected")

    modes = ("known", "auto") if args.mode == "both" else (args.mode,)
    rows: list[dict[str, str]] = []
    total = len(fixtures) * len(modes)
    completed = 0
    with tempfile.TemporaryDirectory(prefix="parrocchettami-transcription-benchmark-") as temp_name:
        temporary_directory = Path(temp_name)
        for fixture in fixtures:
            source = args.fixture_directory / f"{fixture['id']}.wav"
            if not source.is_file():
                parser.error(
                    f"fixture missing: {source}; run make setup-transcription-fixtures"
                )
            actual_digest = sha256(source)
            if actual_digest != fixture["sha256"]:
                raise ValueError(
                    f"fixture checksum mismatch for {fixture['id']}: "
                    f"expected {fixture['sha256']}, found {actual_digest}"
                )
            normalized_audio = temporary_directory / f"{fixture['id']}-16khz-mono.wav"
            run_checked(
                [
                    "/usr/bin/afconvert",
                    "-f",
                    "WAVE",
                    "-d",
                    "LEI16@16000",
                    "-c",
                    "1",
                    str(source),
                    str(normalized_audio),
                ],
                cwd=project_root,
            )
            with wave.open(str(normalized_audio), "rb") as audio:
                duration = audio.getnframes() / audio.getframerate()

            for mode in modes:
                language = fixture["language"] if mode == "known" else None
                hypothesis, runtime, used_cpu_fallback = transcribe(
                    args.cli, model, normalized_audio, language, project_root
                )
                row = score_row(
                    fixture, mode, hypothesis, duration, runtime, used_cpu_fallback
                )
                rows.append(row)
                completed += 1
                print(
                    f"[{completed:>2}/{total}] {fixture['id']} {mode:<5} "
                    f"WER={float(row['wer']):.1%} CER={float(row['cer']):.1%} "
                    f"RTF={float(row['rtf']):.2f}",
                    flush=True,
                )

    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]))
        writer.writeheader()
        writer.writerows(rows)

    summary = summarize(rows)
    summary_path = args.output.with_suffix(".summary.json")
    summary_path.write_text(json.dumps(summary, indent=2, ensure_ascii=False) + "\n")
    print(f"\nDetailed results: {args.output}")
    print(f"Summary: {summary_path}")

    if args.thresholds:
        failures = check_thresholds(summary, args.thresholds, model)
        if failures:
            for failure in failures:
                print(f"threshold failure: {failure}", file=sys.stderr)
            return 2
        print(f"Regression thresholds passed: {args.thresholds}")

    if args.max_pooled_wer is not None:
        failures = [
            (mode, values["overall"]["pooledWER"])
            for mode, values in summary.items()
            if values["overall"]["pooledWER"] > args.max_pooled_wer
        ]
        if failures:
            for mode, wer in failures:
                print(
                    f"{mode} pooled WER {wer:.1%} exceeds limit {args.max_pooled_wer:.1%}",
                    file=sys.stderr,
                )
            return 2
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, RuntimeError, ValueError, json.JSONDecodeError) as error:
        print(f"benchmark failed: {error}", file=sys.stderr)
        raise SystemExit(1)
