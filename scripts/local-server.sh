#!/bin/bash
set -euo pipefail

RUNTIME="${FRIDAY_LOCAL_RUNTIME:-$HOME/.friday-local}"
MODEL="${FRIDAY_LOCAL_MODEL:-mlx-community/Qwen3.5-9B-4bit}"
VISION_MODEL="${FRIDAY_LOCAL_VISION_MODEL:-mlx-community/Qwen3.5-2B-4bit}"
PORT="${FRIDAY_LOCAL_PORT:-8080}"
VISION_PORT="${FRIDAY_LOCAL_VISION_PORT:-8081}"
PYTHON="$RUNTIME/.venv/bin/python"
PARENT=$PPID

if [ ! -x "$PYTHON" ]; then
    command -v uv >/dev/null || { echo "uv is required: brew install uv" >&2; exit 1; }
    mkdir -p "$RUNTIME"
    uv venv --python 3.12 "$RUNTIME/.venv"
    uv pip install --python "$PYTHON" mlx-lm mlx-vlm
fi

trap 'kill $(jobs -p) 2>/dev/null || true; wait' EXIT
trap 'exit 0' INT TERM

"$PYTHON" -c 'import sys; from huggingface_hub import snapshot_download; [snapshot_download(m) for m in sys.argv[1:]]' "$MODEL" "$VISION_MODEL" &
DOWNLOAD=$!
while kill -0 "$PARENT" 2>/dev/null && kill -0 "$DOWNLOAD" 2>/dev/null; do sleep 2; done
kill -0 "$PARENT" 2>/dev/null || exit 0
wait "$DOWNLOAD"

"$PYTHON" -m mlx_lm.server --model "$MODEL" --host 127.0.0.1 --port "$PORT" \
    --prompt-cache-size 32 --prefill-step-size 2048 &

if [ "${FRIDAY_LOCAL_VISION:-1}" != "0" ]; then
    "$PYTHON" -m mlx_vlm.server --model "$VISION_MODEL" --host 127.0.0.1 --port "$VISION_PORT" \
        --prefill-step-size 2048 &
fi

while kill -0 "$PARENT" 2>/dev/null && [ -n "$(jobs -rp)" ]; do sleep 2; done
