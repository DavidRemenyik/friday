#!/bin/bash
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:$PATH"

RUNTIME="${FRIDAY_MANIM_RUNTIME:-$HOME/.friday-manim}"
PYTHON="$RUNTIME/.venv/bin/python"
CMD="${1:-check}"

has_cmd() {
    command -v "$1" >/dev/null 2>&1
}

check_deps() {
    local missing=()
    has_cmd uv || missing+=("uv")
    has_cmd ffmpeg || missing+=("ffmpeg")
    if [ "${#missing[@]}" -gt 0 ]; then
        echo "Missing required tools: ${missing[*]}. Install with: brew install ${missing[*]}" >&2
        return 1
    fi
    return 0
}

case "$CMD" in
    check)
        if [ -x "$PYTHON" ] && "$PYTHON" -c "import manim, typst" >/dev/null 2>&1 && has_cmd ffmpeg; then
            VERSION=$("$PYTHON" -c "import manim; print(manim.__version__)" 2>/dev/null || echo "unknown")
            echo "ready:$VERSION"
            exit 0
        fi
        echo "missing"
        exit 1
        ;;

    setup)
        check_deps
        mkdir -p "$RUNTIME"
        if [ ! -x "$PYTHON" ]; then
            uv venv --python 3.12 "$RUNTIME/.venv"
        fi
        uv pip install --python "$PYTHON" "manim[typst]"
        "$PYTHON" -c "import manim, typst; print('ready:' + manim.__version__)"
        ;;

    render)
        SCENE_PY="${2:?scene.py path required}"
        SCENE_CLASS="${3:?Scene class name required}"
        OUT_MOV="${4:?output .mov path required}"
        QUALITY="${5:-m}"

        if [ ! -x "$PYTHON" ]; then
            echo "Manim runtime is not installed in $RUNTIME. Install it from Friday > Local Models." >&2
            exit 10
        fi
        has_cmd ffmpeg || { echo "ffmpeg is required: brew install ffmpeg" >&2; exit 11; }

        WORK_DIR=$(mktemp -d "${TMPDIR:-/tmp}/friday-manim.XXXXXX")
        trap 'rm -rf "$WORK_DIR"' EXIT

        case "$QUALITY" in
            l|m|h) QFLAG="-q$QUALITY" ;;
            *) QFLAG="-qm" ;;
        esac

        "$PYTHON" -W ignore::SyntaxWarning -m manim render "$QFLAG" -t --disable_caching \
            --media_dir "$WORK_DIR/media" "$SCENE_PY" "$SCENE_CLASS"

        RAW_MOV=$(find "$WORK_DIR/media/videos" -type f -name "${SCENE_CLASS}.mov" | head -n 1 || true)
        if [ -z "$RAW_MOV" ] || [ ! -f "$RAW_MOV" ]; then
            echo "Manim finished but produced no transparent .mov for scene $SCENE_CLASS" >&2
            exit 12
        fi

        mkdir -p "$(dirname "$OUT_MOV")"
        if ! ffmpeg -y -v error -i "$RAW_MOV" \
            -c:v hevc_videotoolbox -alpha_quality 0.80 -vtag hvc1 -pix_fmt bgra \
            "$OUT_MOV" 2>/dev/null; then
            ffmpeg -y -v error -i "$RAW_MOV" \
                -c:v prores_ks -profile:v 4444 -pix_fmt yuva444p10le \
                "$OUT_MOV"
        fi

        DURATION=$(ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 "$OUT_MOV" 2>/dev/null || echo "0")
        echo "rendered:${DURATION}:${OUT_MOV}"
        ;;

    *)
        echo "Usage: $0 {check|setup|render <scene.py> <SceneClass> <output.mov> [l|m|h]}" >&2
        exit 2
        ;;
esac
