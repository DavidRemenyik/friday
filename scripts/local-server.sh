#!/bin/bash
set -euo pipefail

RUNTIME="${FRIDAY_LOCAL_RUNTIME:-$HOME/.friday-local}"
MODEL="${FRIDAY_LOCAL_MODEL:-mlx-community/Qwen3.5-9B-4bit}"
VISION_MODEL="${FRIDAY_LOCAL_VISION_MODEL:-$MODEL}"
PORT="${FRIDAY_LOCAL_PORT:-8080}"
VISION_PORT="${FRIDAY_LOCAL_VISION_PORT:-8081}"
PYTHON="$RUNTIME/.venv/bin/python"

if [ ! -x "$PYTHON" ]; then
    command -v uv >/dev/null || { echo "uv is required: brew install uv" >&2; exit 1; }
    mkdir -p "$RUNTIME"
    uv venv --python 3.12 "$RUNTIME/.venv"
    uv pip install --python "$PYTHON" mlx-lm mlx-vlm
fi

trap 'kill $(jobs -p) 2>/dev/null || true' EXIT INT TERM

"$PYTHON" -m mlx_lm.server --model "$MODEL" --host 127.0.0.1 --port "$PORT" \
    --prompt-cache-size 32 --prefill-step-size 2048 &

if [ "${FRIDAY_LOCAL_VISION:-1}" != "0" ]; then
    "$PYTHON" -m mlx_vlm.server --model "$VISION_MODEL" --host 127.0.0.1 --port "$VISION_PORT" \
        --prefill-step-size 2048 &
fi

wait
