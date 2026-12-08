#!/usr/bin/env bash
set -euo pipefail
ulimit -c 0

desktop=${1:?usage: linux-session.sh <hyprland|kde|kde-nested> '<command>'}
command=${2:?usage: linux-session.sh <hyprland|kde|kde-nested> '<command>'}
case "$desktop" in
hyprland|kde|kde-nested) ;;
*)
    echo "unknown desktop: $desktop (expected hyprland, kde, or kde-nested)" >&2
    exit 2
    ;;
esac

work=$PWD
scratch=$(mktemp -d "${TMPDIR:-/tmp}/friday-session-$desktop.XXXXXX")
cleanup() {
    rm -rf -- "$scratch"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -m 700 "$scratch"/{runtime,home,config,cache,data,state}

cat > "$scratch/hyprland.conf" <<'EOF'
monitor = , preferred, auto, 1
input {
    resolve_binds_by_sym = true
}
general {
    border_size = 0
    gaps_in = 0
    gaps_out = 0
}
animations {
    enabled = false
}
misc {
    disable_hyprland_logo = true
    disable_splash_rendering = true
    force_default_wallpaper = 0
}
xwayland {
    enabled = false
}
EOF

cat > "$scratch/inner.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

desktop=$1
scratch=$2
command=$3

test ! -e /dev/input
test ! -S /run/dbus/system_bus_socket
test -z "${WAYLAND_DISPLAY-}${WAYLAND_SOCKET-}${DISPLAY-}${HYPRLAND_INSTANCE_SIGNATURE-}"
test "${XDG_RUNTIME_DIR?}" = /run/fs

parent=
middle=
compositor=
stop_compositors() {
    if [[ -n "$compositor" ]]; then
        kill "$compositor" 2>/dev/null || true
        wait "$compositor" 2>/dev/null || true
    fi
    if [[ -n "$middle" ]]; then
        kill "$middle" 2>/dev/null || true
        wait "$middle" 2>/dev/null || true
    fi
    if [[ -n "$parent" ]]; then
        kill "$parent" 2>/dev/null || true
        wait "$parent" 2>/dev/null || true
    fi
}
trap stop_compositors EXIT

ready_socket() {
    local socket=$1 pid=$2
    for ((attempt = 0; attempt < 100; attempt++)); do
        kill -0 "$pid" 2>/dev/null || return 1
        if [[ -S "$XDG_RUNTIME_DIR/$socket" ]]; then return 0; fi
        sleep 0.1
    done
    return 1
}

register_kde_friday() {
    for candidate in "$PWD/target/debug/friday" "$PWD/target/release/friday"; do
        if [[ -x "$candidate" ]]; then
            mkdir -p "$XDG_DATA_HOME/applications"
            cat > "$XDG_DATA_HOME/applications/friday.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Friday
Exec=$(realpath "$candidate")
NoDisplay=true
X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2
X-KDE-Wayland-Interfaces=org_kde_kwin_fake_input
DESKTOP
            if command -v kbuildsycoca6 >/dev/null 2>&1; then
                kbuildsycoca6 --noincremental >> "$scratch/compositor.log" 2>&1 || true
                sleep 1
            fi
            break
        fi
    done
}

start_nested_hyprland() {
    env -u DBUS_SESSION_BUS_ADDRESS \
        kwin_wayland --virtual --width 1920 --height 1080 --no-lockscreen --no-global-shortcuts \
        --socket friday-parent > "$scratch/parent.log" 2>&1 &
    parent=$!
    if ! ready_socket friday-parent "$parent"; then
        echo "linux-session: parent kwin_wayland failed to start" >&2
        cat "$scratch/parent.log" >&2 || true
        exit 1
    fi
    WAYLAND_DISPLAY=friday-parent XDG_CURRENT_DESKTOP=Hyprland \
        Hyprland --config "$scratch/hyprland.conf" > "$scratch/hyprland.log" 2>&1 &
    local hpid=$!
    hypr_socket=
    for ((attempt = 0; attempt < 100; attempt++)); do
        kill -0 "$hpid" 2>/dev/null || break
        for candidate in "$XDG_RUNTIME_DIR"/wayland-[0-9]*; do
            if [[ -S "$candidate" ]]; then
                hypr_socket=${candidate##*/}
                break 2
            fi
        done
        sleep 0.1
    done
    if [[ -z "$hypr_socket" ]] || ! ready_socket "$hypr_socket" "$hpid"; then
        echo "linux-session: nested Hyprland failed to start" >&2
        cat "$scratch/hyprland.log" >&2 || true
        exit 1
    fi
    hypr_pid=$hpid
}

if [[ "$desktop" == hyprland ]]; then
    start_nested_hyprland
    compositor=$hypr_pid
    export XDG_CURRENT_DESKTOP=Hyprland
    export WAYLAND_DISPLAY=$hypr_socket
    for ((attempt = 0; attempt < 50; attempt++)); do
        for instance in "$XDG_RUNTIME_DIR"/hypr/*; do
            if [[ -S "$instance/.socket.sock" ]]; then
                export HYPRLAND_INSTANCE_SIGNATURE=${instance##*/}
                break 2
            fi
        done
        sleep 0.1
    done
    dbus-update-activation-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP GDK_BACKEND QT_QPA_PLATFORM HYPRLAND_INSTANCE_SIGNATURE
elif [[ "$desktop" == kde-nested ]]; then
    start_nested_hyprland
    middle=$hypr_pid
    cat > "$XDG_CONFIG_HOME/kdeglobals" <<'KDECFG'
[KDE]
AnimationDurationFactor=0
KDECFG
    WAYLAND_DISPLAY="$hypr_socket" \
        kwin_wayland --wayland-display "$hypr_socket" --width 1920 --height 1080 --no-lockscreen \
        --socket friday-kde > "$scratch/compositor.log" 2>&1 &
    compositor=$!
    export XDG_CURRENT_DESKTOP=KDE
    export WAYLAND_DISPLAY=friday-kde
    if ! ready_socket "$WAYLAND_DISPLAY" "$compositor"; then
        echo "linux-session: nested kwin_wayland failed to start" >&2
        cat "$scratch/compositor.log" >&2 || true
        exit 1
    fi
    dbus-update-activation-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP GDK_BACKEND QT_QPA_PLATFORM
    register_kde_friday
else
    cat > "$XDG_CONFIG_HOME/kdeglobals" <<'KDECFG'
[KDE]
AnimationDurationFactor=0
KDECFG
    kwin_wayland --virtual --width 1920 --height 1080 --no-lockscreen --socket friday-kde \
        > "$scratch/compositor.log" 2>&1 &
    compositor=$!
    export XDG_CURRENT_DESKTOP=KDE
    export WAYLAND_DISPLAY=friday-kde
    if ! ready_socket "$WAYLAND_DISPLAY" "$compositor"; then
        echo "linux-session: kwin_wayland failed to start" >&2
        cat "$scratch/compositor.log" >&2 || true
        exit 1
    fi
    dbus-update-activation-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP GDK_BACKEND QT_QPA_PLATFORM
    register_kde_friday
fi

rc=0
bash -c "$command" || rc=$?
exit "$rc"
EOF
chmod +x "$scratch/inner.sh"

namespace=(
    --unshare-pid --die-with-parent --new-session --unshare-ipc
    --ro-bind / /
    --tmpfs "$HOME"
    --proc /proc --dev /dev --tmpfs /run
    --tmpfs /tmp
    --bind "$work" "$work"
    --bind "$scratch" "$scratch"
    --ro-bind-try "$HOME/friday-qa/models" "$scratch/home/friday-qa/models"
    --bind "$scratch/runtime" /run/fs
    --chdir "$work"
    --clearenv
    --setenv PATH /usr/local/bin:/usr/bin:/bin
    --setenv LANG C.UTF-8
    --setenv HOME "$scratch/home"
    --setenv USER "$(id -un)"
    --setenv XDG_RUNTIME_DIR /run/fs
    --setenv XDG_CONFIG_HOME "$scratch/config"
    --setenv XDG_DATA_HOME "$scratch/data"
    --setenv XDG_CACHE_HOME "$scratch/cache"
    --setenv XDG_STATE_HOME "$scratch/state"
    --setenv XDG_SESSION_TYPE wayland
    --setenv XDG_MENU_PREFIX plasma-
    --setenv GDK_BACKEND wayland
    --setenv QT_QPA_PLATFORM wayland
)
if [[ -n "${FRIDAY_HOME-}" ]]; then
    mkdir -p "$FRIDAY_HOME"
    namespace+=(--bind "$FRIDAY_HOME" "$FRIDAY_HOME" --setenv FRIDAY_HOME "$FRIDAY_HOME")
fi
for node in /dev/dri/renderD* /dev/dri/card* /dev/nvidia*; do
    if [[ -r "$node" && -w "$node" ]]; then
        namespace+=(--dev-bind "$node" "$node")
    fi
done

rc=0
timeout --kill-after=5 "${LINUX_SESSION_TIMEOUT:-180}" \
    bwrap "${namespace[@]}" -- dbus-run-session -- \
    bash "$scratch/inner.sh" "$desktop" "$scratch" "$command" || rc=$?

if pgrep -af -- "$scratch" >&2; then
    echo "linux-session: leftover process survived namespace exit" >&2
    exit 1
fi

exit "$rc"
