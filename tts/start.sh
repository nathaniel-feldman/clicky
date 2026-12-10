#!/bin/bash
# Starts the free local voice server Clicky uses for speech (Kokoro via mlx-audio).
# First run sets up a Python environment and downloads the ~330 MB Kokoro model.
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -x .venv/bin/mlx_audio.server ]; then
  echo "Setting up the voice server (one time)..."
  uv venv --python 3.12 .venv
  uv pip install --python .venv/bin/python "mlx-audio[tts,server]" "misaki[en]"
fi

echo "Kokoro voice server on http://127.0.0.1:8880 (leave this window open)"
exec .venv/bin/mlx_audio.server --host 127.0.0.1 --port 8880
