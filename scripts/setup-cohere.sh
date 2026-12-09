#!/usr/bin/env bash
# Install only the pinned timestamp-capable Nano export. No Python required.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
root="${PARROCCHETTAMI_HOME:-$root}"
mkdir -p "$root/models"
target="$root/models/cohere-nano"
if [[ -e "$target" ]]; then echo "Existing model folder preserved. Move it aside manually before reinstalling: $target" >&2; exit 1; fi
stage="$(mktemp -d "$root/models/.cohere-nano.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
base=https://huggingface.co/quangminhmd/cohere-transcribe-2.0-nano-metal/resolve/1c1db3bde13ceb6c6baf744f8f80ec9ad65c660c
for f in index.json vocab.json alignment.json weights.bin; do
    if [[ -n "${COHERE_EXPORT_DIR:-}" ]]; then
        ln "$COHERE_EXPORT_DIR/$f" "$stage/$f" 2>/dev/null || cp "$COHERE_EXPORT_DIR/$f" "$stage/$f"
    else
        curl --silent --show-error --fail --location --retry 2 "$base/$f" -o "$stage/$f"
    fi
done
(cd "$stage" && shasum -a 256 -c <<'HASHES'
b8a632ec258598106096a5d5ba7f556925376cccba63e077d449060c8d024d4f  index.json
71fdbd5e26b07d5310d59ab46e3dda6e2bc9f143e9ed21a4c47b14ab1604517e  vocab.json
8d9588869cf05c4244e33fd797fafb38677d30ff9fc18f27f50a805d228551f3  alignment.json
9128e713044872ba5decdc3fed010d9936905de1da1177c1a1e593a788155f60  weights.bin
HASHES
)
mv "$stage" "$target"
echo "Cohere model ready."
