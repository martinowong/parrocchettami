#!/usr/bin/env python3
"""Download and verify the licensed LibriSpeech/MLS ASR fixtures."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path


DATASET_API = "https://datasets-server.huggingface.co/rows"
USER_AGENT = "Parrocchettami-ASR-Benchmark/1.0"


def open_with_retries(request: urllib.request.Request, timeout: int):
    for attempt in range(4):
        try:
            return urllib.request.urlopen(request, timeout=timeout)
        except urllib.error.URLError:
            if attempt == 3:
                raise
            time.sleep(2**attempt)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def request_json(url: str) -> dict:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with open_with_retries(request, timeout=60) as response:
        return json.load(response)


def download(url: str, destination: Path) -> None:
    parsed = urllib.parse.urlparse(url)
    if parsed.scheme != "https" or parsed.hostname != "datasets-server.huggingface.co":
        raise ValueError(f"refusing unexpected audio URL: {url}")

    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    destination.parent.mkdir(parents=True, exist_ok=True)
    file_descriptor, temporary_name = tempfile.mkstemp(
        prefix=f".{destination.stem}-", suffix=".download", dir=destination.parent
    )
    try:
        with os.fdopen(file_descriptor, "wb") as output, open_with_retries(
            request, timeout=120
        ) as response:
            while chunk := response.read(1024 * 1024):
                output.write(chunk)
        os.replace(temporary_name, destination)
    except BaseException:
        try:
            os.unlink(temporary_name)
        except FileNotFoundError:
            pass
        raise


def audio_source(fixture: dict) -> str:
    query = urllib.parse.urlencode(
        {
            "dataset": fixture["dataset"],
            "config": fixture["config"],
            "split": fixture["split"],
            "offset": fixture["rowIndex"],
            "length": 1,
        }
    )
    payload = request_json(f"{DATASET_API}?{query}")
    rows = payload.get("rows", [])
    if len(rows) != 1 or rows[0].get("row_idx") != fixture["rowIndex"]:
        raise ValueError(f"dataset row not found for {fixture['id']}")

    row = rows[0].get("row", {})
    transcript = row.get("text") or row.get("transcript") or row.get("transcription")
    if transcript != fixture["reference"]:
        raise ValueError(
            f"ground truth changed for {fixture['id']}; refusing an unreviewed fixture update"
        )
    if str(row.get("id")) != fixture["sourceID"]:
        raise ValueError(
            f"source ID changed for {fixture['id']}; refusing an unreviewed fixture update"
        )
    audio = row.get("audio")
    if isinstance(audio, list) and audio:
        source = audio[0].get("src")
    elif isinstance(audio, dict):
        source = audio.get("src")
    else:
        source = None
    if not source:
        raise ValueError(f"dataset row has no downloadable audio for {fixture['id']}")
    return source


def validate_audio(path: Path) -> float:
    result = subprocess.run(
        ["/usr/bin/afinfo", str(path)], text=True, capture_output=True
    )
    if result.returncode != 0:
        raise ValueError(f"invalid audio fixture: {path}\n{result.stderr.strip()}")
    match = re.search(r"estimated duration:\s*([0-9.]+) sec", result.stdout)
    if not match:
        raise ValueError(f"fixture is not readable audio: {path}")
    duration = float(match.group(1))
    if duration <= 0:
        raise ValueError(f"empty WAV fixture: {path}")
    return duration


def make_canonical_wav(source: Path, destination: Path, ffmpeg: str) -> None:
    result = subprocess.run(
        [
            ffmpeg,
            "-nostdin",
            "-hide_banner",
            "-loglevel",
            "error",
            "-y",
            "-i",
            str(source),
            "-ar",
            "16000",
            "-ac",
            "1",
            "-c:a",
            "pcm_s16le",
            str(destination),
        ],
        text=True,
        capture_output=True,
    )
    if result.returncode != 0:
        raise ValueError(f"cannot decode {source.name}: {result.stderr.strip()}")


def main() -> int:
    project_root = Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--manifest",
        type=Path,
        default=project_root / "test-assets" / "asr" / "manifest.json",
    )
    parser.add_argument(
        "--output-directory",
        type=Path,
        default=project_root / "test-assets" / "asr" / "downloads",
    )
    parser.add_argument("--case", action="append", dest="case_ids")
    parser.add_argument("--force", action="store_true")
    args = parser.parse_args()

    manifest = json.loads(args.manifest.read_text())
    ffmpeg = shutil.which("ffmpeg")
    if ffmpeg is None:
        parser.error("ffmpeg is required to prepare the ASR fixtures")
    fixtures = manifest["cases"]
    if args.case_ids:
        wanted = set(args.case_ids)
        fixtures = [fixture for fixture in fixtures if fixture["id"] in wanted]
        missing = wanted - {fixture["id"] for fixture in fixtures}
        if missing:
            parser.error(f"unknown fixture(s): {', '.join(sorted(missing))}")

    for index, fixture in enumerate(fixtures, 1):
        destination = args.output_directory / f"{fixture['id']}.wav"
        expected_digest = fixture.get("sha256", "")
        current_digest = sha256(destination) if destination.is_file() else ""
        if not args.force and expected_digest and current_digest == expected_digest:
            duration = validate_audio(destination)
            print(
                f"[{index:>2}/{len(fixtures)}] {fixture['id']}: cached, "
                f"{duration:.2f}s, sha256={current_digest}"
            )
            continue

        source_url = audio_source(fixture)
        args.output_directory.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(
            prefix=f".{fixture['id']}-", dir=args.output_directory
        ) as temporary_name:
            temporary_directory = Path(temporary_name)
            original = temporary_directory / f"source.{fixture['extension']}"
            canonical = temporary_directory / "canonical.wav"
            download(source_url, original)
            validate_audio(original)
            make_canonical_wav(original, canonical, ffmpeg)
            validate_audio(canonical)
            os.replace(canonical, destination)
        actual_digest = sha256(destination)
        duration = validate_audio(destination)
        if expected_digest and actual_digest != expected_digest:
            destination.unlink(missing_ok=True)
            raise ValueError(
                f"checksum mismatch for {fixture['id']}: expected {expected_digest}, "
                f"downloaded {actual_digest}"
            )
        print(
            f"[{index:>2}/{len(fixtures)}] {fixture['id']}: downloaded, "
            f"{duration:.2f}s, sha256={actual_digest}"
        )

    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, ValueError, json.JSONDecodeError) as error:
        print(f"fixture setup failed: {error}", file=sys.stderr)
        raise SystemExit(1)
