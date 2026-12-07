#!/usr/bin/env bash
set -euo pipefail
ulimit -c 0

desktop=${1:?hyprland or kde}
case "$desktop" in hyprland|kde) ;; *) exit 2 ;; esac
shift
probes=("$@")
if ((${#probes[@]} == 0)); then probes=(displays capture input talk-key field); fi
root=$PWD
qa=crates/friday-platform-linux/qa
artifacts=$root/../linux-evidence/$desktop
mkdir -p "$artifacts"
scratch=$(mktemp -d "$root/../friday-m0-linux-$desktop.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

cc -Wall -Wextra -Werror "$qa/fixture.c" $(pkg-config --cflags --libs gtk+-3.0) -o "$scratch/fixture"
mkdir -m 700 "$scratch"/{runtime,home,config,cache,data,state}
namespace=(--unshare-pid --die-with-parent --new-session --unshare-ipc
    --ro-bind / / --tmpfs "$HOME" --dir "$HOME/friday-qa"
    --ro-bind "$root" "$root" --bind "$scratch" "$scratch" --bind "$artifacts" "$artifacts"
    --proc /proc --dev /dev --tmpfs /run --bind "$scratch/runtime" /run/qa --tmpfs /tmp --chdir "$root"
    --clearenv --setenv PATH /usr/bin --setenv LANG C.UTF-8
    --setenv HOME "$scratch/home" --setenv USER "$(id -un)"
    --setenv XDG_RUNTIME_DIR /run/qa --setenv XDG_CONFIG_HOME "$scratch/config"
    --setenv XDG_DATA_HOME "$scratch/data" --setenv XDG_CACHE_HOME "$scratch/cache"
    --setenv XDG_STATE_HOME "$scratch/state" --setenv XDG_SESSION_TYPE wayland
    --setenv XDG_MENU_PREFIX plasma-
    --setenv GDK_BACKEND wayland --setenv QT_QPA_PLATFORM wayland)
for node in /dev/dri/renderD*; do
    if [[ -r $node && -w $node ]]; then namespace+=(--dev-bind "$node" "$node"); fi
done
for node in /dev/nvidiactl /dev/nvidia[0-9]*; do
    if [[ -c $node && -r $node && -w $node ]]; then namespace+=(--dev-bind "$node" "$node"); fi
done

rc=0
timeout --kill-after=5 240 bwrap "${namespace[@]}" -- dbus-run-session -- \
    bash "$qa/session.sh" "$desktop" "$scratch" "$artifacts" "${probes[@]}" || rc=$?

{
    printf 'Namespace exit: %s\n' "$rc"
    if pgrep -af -- "$scratch" ; then
        printf 'FAIL: a task PID from the private run survived\n'
        exit 1
    fi
    printf 'pgrep: no matching private-session process; the PID namespace has exited\n'
} > "$artifacts/cleanup.log"
exit "$rc"
