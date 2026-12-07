#!/usr/bin/env bash
set -euo pipefail

probe=${1:?provide the devices executable}
runtime=$(mktemp -d "${TMPDIR:-/tmp}/friday-m0-audio.XXXXXXXX")
export XDG_RUNTIME_DIR=$runtime
export PIPEWIRE_RUNTIME_DIR=$runtime
export PIPEWIRE_REMOTE=pipewire-0
export PULSE_RUNTIME_PATH=$runtime/pulse
export PULSE_SERVER=unix:$PULSE_RUNTIME_PATH/native
export XDG_CONFIG_HOME=$runtime/config
export XDG_STATE_HOME=$runtime/state
unset PULSE_SINK PULSE_SOURCE DBUS_SESSION_BUS_ADDRESS
mkdir -p "$XDG_CONFIG_HOME" "$XDG_STATE_HOME"

system_modules() (
  unset PULSE_SERVER PULSE_RUNTIME_PATH PIPEWIRE_RUNTIME_DIR PIPEWIRE_REMOTE XDG_CONFIG_HOME XDG_STATE_HOME
  export XDG_RUNTIME_DIR="/run/user/$(id -u)"
  pactl list short modules
)

cleanup() {
  local status=$?
  trap - EXIT
  if [[ -n ${module:-} ]]; then
    pactl unload-module "$module" || status=1
    printf 'Private modules after unload:\n'
    pactl list short modules || status=1
    if pactl list short sinks | grep -q '^.*friday_m0_audio'; then status=1; fi
  fi
  for pid in "${pulse_pid:-}" "${wp_pid:-}" "${core_pid:-}"; do
    if [[ -n $pid ]]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      if pgrep -P "$pid" || pgrep -x pipewire | grep -Fx "$pid" ||
        pgrep -x wireplumber | grep -Fx "$pid" ||
        pgrep -x pipewire-pulse | grep -Fx "$pid"; then
        printf 'Probe process still alive: %s\n' "$pid"
        status=1
      else
        printf 'Probe process removed: %s\n' "$pid"
      fi
    fi
  done
  printf 'System modules after:\n'
  system_modules || status=1
  if [[ -n ${before:-} && $before != "$(system_modules)" ]]; then status=1; fi
  if [[ $status != 0 ]]; then
    tail -30 "$runtime"/{core,wp,pulse}.log 2>/dev/null || true
  fi
  rm -rf -- "$runtime"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

before=$(system_modules)
printf 'System modules before:\n%s\n' "$before"
HOME=$runtime pipewire >"$runtime/core.log" 2>&1 &
core_pid=$!
for _ in {1..100}; do
  [[ ! -S $runtime/pipewire-0 ]] || break
  sleep 0.05
done
[[ -S $runtime/pipewire-0 ]]
HOME=$runtime wireplumber -p policy >"$runtime/wp.log" 2>&1 &
wp_pid=$!
mkdir "$PULSE_RUNTIME_PATH"
HOME=$runtime pipewire-pulse >"$runtime/pulse.log" 2>&1 &
pulse_pid=$!
for _ in {1..100}; do
  [[ ! -S $PULSE_RUNTIME_PATH/native ]] || break
  sleep 0.05
done
[[ -S $PULSE_RUNTIME_PATH/native ]]
# Wait until pactl can talk to the private pipewire-pulse daemon.
for _ in {1..100}; do
  pactl info >/dev/null 2>&1 && break
  sleep 0.05
done
# Verify no real hardware sinks or sources exist in this private PipeWire instance.
if pactl list short sinks | grep -qv 'auto_null'; then
  printf 'Unexpected non-virtual sink in private daemon:\n' >&2
  pactl list short sinks >&2
  exit 1
fi
if pactl list short sources | grep -qv 'auto_null'; then
  printf 'Unexpected non-virtual source in private daemon:\n' >&2
  pactl list short sources >&2
  exit 1
fi
module=$(pactl load-module module-null-sink sink_name=friday_m0_audio rate=48000 channels=2)
printf 'Created virtual null sink+monitor (module %s), core=%s wp=%s pulse=%s\n' "$module" "$core_pid" "$wp_pid" "$pulse_pid"
for _ in {1..60}; do
  pactl list short sinks | grep -q 'friday_m0_audio' && break
  sleep 0.05
done
pactl set-default-sink friday_m0_audio
pactl set-default-source friday_m0_audio.monitor
[[ $(pactl get-default-sink) == friday_m0_audio ]]
[[ $(pactl get-default-source) == friday_m0_audio.monitor ]]
timeout 20s "$probe" 'pulseaudio:friday_m0_audio.monitor' 'pulseaudio:friday_m0_audio'
