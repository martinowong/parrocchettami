#!/bin/zsh
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PACKAGE_ROOT="$PROJECT_ROOT/Parrocchettami"
FIXTURE_DIRECTORY="$PROJECT_ROOT/test-assets/audio"
MODEL_DIRECTORY="${PARROCCHETTAMI_DIARIZATION_MODELS_DIR:-$HOME/Library/Application Support/Parrocchettami/diarization-models}"
TEMP_DIRECTORY="$(mktemp -d /private/tmp/parrocchettami-diarization-test.XXXXXX)"

trap 'rm -rf "$TEMP_DIRECTORY"' EXIT

if [[ ! -d "$MODEL_DIRECTORY" ]]; then
    print -u2 "Diarization models are not installed at: $MODEL_DIRECTORY"
    print -u2 "Open Parrocchettami once with Identify speakers enabled, then rerun this check."
    exit 1
fi

cd "$PACKAGE_ROOT"
swift build -c release --product ParrocchettamiDiarizer
BIN_DIRECTORY="$(swift build -c release --show-bin-path)"
reference_files=("$FIXTURE_DIRECTORY"/**/*.rttm(N))
if (( ${#reference_files} == 0 )); then
    print -u2 "No RTTM diarization fixtures found in: $FIXTURE_DIRECTORY"
    exit 1
fi

for reference in "${reference_files[@]}"; do
    fixture="${reference%.rttm}.wav"
    output="$TEMP_DIRECTORY/${fixture:t:r}.json"
    speaker_count_file="${reference%.rttm}.speakers"
    if [[ ! -f "$fixture" ]]; then
        print -u2 "Missing WAV fixture for RTTM reference: $reference"
        exit 1
    fi

    expected_speakers="$(awk '$1 == "SPEAKER" { print $8 }' "$reference" | sort -u | wc -l | tr -d ' ')"
    diarizer_arguments=(
        --input "$fixture"
        --model-dir "$MODEL_DIRECTORY"
        --output "$output"
    )
    detection_mode="Auto"
    if [[ -f "$speaker_count_file" ]]; then
        known_speakers="$(tr -d '[:space:]' < "$speaker_count_file")"
        if [[ "$known_speakers" != "$expected_speakers" ]]; then
            print -u2 "Invalid known-speaker fixture for ${fixture:t}: sidecar says $known_speakers, RTTM contains $expected_speakers."
            exit 1
        fi
        diarizer_arguments+=(--speakers "$known_speakers")
        detection_mode="Known count"
    fi

    "$BIN_DIRECTORY/ParrocchettamiDiarizer" "${diarizer_arguments[@]}"

    detected_speakers="$(jq -r '[.segments[].speakerID] | unique | length' "$output")"
    detected_segments="$(jq -r '.segments | length' "$output")"

    if [[ "$detected_speakers" != "$expected_speakers" ]]; then
        print -u2 "Diarization regression for ${fixture:t}: expected $expected_speakers speakers, detected $detected_speakers."
        exit 1
    fi

    if (( detected_segments < detected_speakers )); then
        print -u2 "Diarization regression for ${fixture:t}: detected $detected_segments segments for $detected_speakers speakers."
        exit 1
    fi

    prediction="$TEMP_DIRECTORY/${fixture:t:r}.tsv"
    jq -r '.segments[] | [.speakerID, .start, .end] | @tsv' "$output" > "$prediction"
    reference_coverage="$(awk -F '[[:space:]]+' '
        NR == FNR {
            if ($1 == "SPEAKER") {
                referenceSpeaker[++referenceCount] = $8
                referenceStart[referenceCount] = $4
                referenceEnd[referenceCount] = $4 + $5
                referenceSpeakers[$8] = 1
                referenceDuration += $5
            }
            next
        }
        {
            predictionSpeaker[++predictionCount] = $1
            predictionStart[predictionCount] = $2
            predictionEnd[predictionCount] = $3
            predictionSpeakers[$1] = 1
        }
        END {
            for (referenceIndex = 1; referenceIndex <= referenceCount; referenceIndex++) {
                for (predictionIndex = 1; predictionIndex <= predictionCount; predictionIndex++) {
                    start = referenceStart[referenceIndex] > predictionStart[predictionIndex] ? referenceStart[referenceIndex] : predictionStart[predictionIndex]
                    end = referenceEnd[referenceIndex] < predictionEnd[predictionIndex] ? referenceEnd[referenceIndex] : predictionEnd[predictionIndex]
                    if (end > start) {
                        overlap[referenceSpeaker[referenceIndex] SUBSEP predictionSpeaker[predictionIndex]] += end - start
                    }
                }
            }
            for (referenceSpeakerID in referenceSpeakers) {
                best = 0
                for (predictionSpeakerID in predictionSpeakers) {
                    candidate = overlap[referenceSpeakerID SUBSEP predictionSpeakerID]
                    if (candidate > best) best = candidate
                }
                matchedDuration += best
            }
            if (referenceDuration > 0) printf "%.4f", matchedDuration / referenceDuration
        }
    ' "$reference" "$prediction")"

    if ! awk "BEGIN { exit !($reference_coverage >= 0.80) }"; then
        print -u2 "Diarization regression for ${fixture:t}: speaker-aligned reference coverage is $reference_coverage (minimum 0.80)."
        exit 1
    fi

    print "Diarization fixture passed: ${fixture:t} — $detection_mode, $detected_speakers speakers, $detected_segments segments, $reference_coverage speaker-aligned coverage."
done
