#!/usr/bin/env bash
set -euo pipefail

desktop=$1
scratch=$2
artifacts=$3
shift 3
test ! -e /dev/input
test ! -S /run/dbus/system_bus_socket
test -z "${WAYLAND_DISPLAY-}${WAYLAND_SOCKET-}${DISPLAY-}${HYPRLAND_INSTANCE_SIGNATURE-}"
test "${XDG_RUNTIME_DIR?}" = /run/qa
qa=crates/friday-platform-linux/qa

ready_socket() {
    local socket=$1 pid=$2
    for ((attempt=0; attempt<100; attempt++)); do
        kill -0 "$pid" 2>/dev/null || return 1
        if [[ -S $XDG_RUNTIME_DIR/$socket ]]; then return 0; fi
        sleep .1
    done
    return 1
}

run_fixture_probe() {
    local probe=$1 out=$2
    rm -f -- "$scratch/ready" "$scratch/entry" "$scratch/ctrl" "$scratch/click" "$scratch/talk-binds.log"
    NO_AT_BRIDGE=0 GTK_A11Y=always "$scratch/fixture" "$scratch" >> "$artifacts/fixture.log" 2>&1 &
    local fixture=$!
    for ((attempt=0; attempt<100; attempt++)); do
        if [[ -f $scratch/ready ]] || ! kill -0 "$fixture" 2>/dev/null; then break; fi
        sleep .1
    done
    local status=0
    timeout --kill-after=3 55 target/debug/examples/probe "$probe" \
        >> "$out" 2>> "$artifacts/probe-stderr.log" || status=$?
    if ((status == 124 || status == 137)); then
        printf 'PROBE FAIL %s private proof timed out (%s)\n' "$probe" "$status" >> "$out"
    fi
    if [[ -f $scratch/capture.png ]]; then mv -- "$scratch/capture.png" "$artifacts/capture.png"; fi
    if [[ -f $scratch/talk-binds.log ]]; then mv -- "$scratch/talk-binds.log" "$artifacts/talk-binds.log"; fi
    if [[ $desktop == hyprland && -n ${HYPRLAND_INSTANCE_SIGNATURE-} && -f "$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.log" ]]; then
        cp -- "$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/hyprland.log" "$artifacts/hyprland-detail.log"
    fi
    kill "$fixture" 2>/dev/null || true
    wait "$fixture" 2>/dev/null || true
}

if [[ $desktop == hyprland ]]; then
    kwin_wayland --virtual --no-lockscreen --no-global-shortcuts --socket friday-m0-linux-parent \
        > "$artifacts/parent.log" 2>&1 &
    parent=$!
    if ready_socket friday-m0-linux-parent "$parent"; then
        WAYLAND_DISPLAY=friday-m0-linux-parent XDG_CURRENT_DESKTOP=Hyprland \
            Hyprland --config "$PWD/$qa/hyprland.conf" \
            > "$artifacts/compositor.log" 2>&1 &
        compositor=$!
    else
        compositor=$parent
    fi
    export XDG_CURRENT_DESKTOP=Hyprland
else
    cat > "$XDG_CONFIG_HOME/kdeglobals" <<'EOF'
[KDE]
AnimationDurationFactor=0
EOF
    kwin_wayland --virtual --no-lockscreen --socket friday-m0-linux-kde \
        > "$artifacts/compositor.log" 2>&1 &
    compositor=$!
    export XDG_CURRENT_DESKTOP=KDE
fi

export WAYLAND_DISPLAY=friday-m0-linux-$desktop
export FRIDAY_PROBE_DIR=$scratch
if [[ $desktop == hyprland ]]; then
    for ((attempt=0; attempt<100; attempt++)); do
        kill -0 "$compositor" 2>/dev/null || break
        for socket in "$XDG_RUNTIME_DIR"/wayland-*; do
            if [[ -S $socket ]]; then WAYLAND_DISPLAY=${socket##*/}; break 2; fi
        done
        sleep .1
    done
fi
if ! ready_socket "$WAYLAND_DISPLAY" "$compositor"; then
    for probe in "$@"; do
        printf 'PROBE FAIL %s private compositor did not start; see compositor logs\n' "$probe"
    done > "$artifacts/probes.log"
    ps -eo pid,ppid,comm > "$artifacts/namespace-processes.log"
    exit 1
fi
dbus-update-activation-environment WAYLAND_DISPLAY XDG_CURRENT_DESKTOP GDK_BACKEND QT_QPA_PLATFORM

if [[ $desktop == hyprland ]]; then
    for ((attempt=0; attempt<50; attempt++)); do
        for instance in "$XDG_RUNTIME_DIR"/hypr/*; do
            if [[ -S $instance/.socket.sock ]]; then
                export HYPRLAND_INSTANCE_SIGNATURE=${instance##*/}
                dbus-update-activation-environment HYPRLAND_INSTANCE_SIGNATURE
                break 2
            fi
        done
        sleep .1
    done
fi

: > "$artifacts/probes.log"
: > "$artifacts/probe-stderr.log"
: > "$artifacts/fixture.log"

if [[ $desktop == kde ]]; then
    for probe in "$@"; do
        if [[ $probe == capture ]]; then
            : > "$artifacts/capture-denied.log"
            run_fixture_probe capture "$artifacts/capture-denied.log"
            break
        fi
    done
    probe_bin=$(realpath target/debug/examples/probe)
    mkdir -p "$XDG_DATA_HOME/applications"
    cat > "$XDG_DATA_HOME/applications/friday-probe.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Friday Probe
Exec=$probe_bin
NoDisplay=true
X-KDE-DBUS-Restricted-Interfaces=org.kde.KWin.ScreenShot2
X-KDE-Wayland-Interfaces=org_kde_kwin_fake_input
EOF
    if command -v kbuildsycoca6 >/dev/null 2>&1; then
        kbuildsycoca6 --noincremental >> "$artifacts/compositor.log" 2>&1 || true
        sleep 1
    fi
fi

for probe in "$@"; do
    run_fixture_probe "$probe" "$artifacts/probes.log"
done
ps -eo pid,ppid,comm > "$artifacts/namespace-processes.log"
