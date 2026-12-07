#!/usr/bin/env bash
# Copies rust/ and Vendor/WebRTCAEC3 to a test machine and runs a command in its rust/ folder.
#   FRIDAY_LINUX_HOST=<ssh host>      scripts/remote.sh linux   <work folder> '<command>'
#   FRIDAY_WINDOWS_HOST=<user@host>   scripts/remote.sh windows <work folder> '<command>'
# Linux works in ~/friday-qa/<work folder>, Windows in C:\friday\<work folder> (cmd syntax).
set -euo pipefail

target=${1:?linux or windows}
workdir=${2:?work folder name}
command=${3:?command to run}
repo=$(cd "$(dirname "$0")/../.." && pwd)

case $target in
linux)
  host=${FRIDAY_LINUX_HOST:?set FRIDAY_LINUX_HOST}
  ssh "$host" "mkdir -p friday-qa/$workdir/Vendor"
  rsync -a --delete --exclude target --exclude node_modules \
    "$repo/rust" "$host:friday-qa/$workdir/"
  rsync -a --delete "$repo/Vendor/WebRTCAEC3" "$host:friday-qa/$workdir/Vendor/"
  ssh "$host" "cd friday-qa/$workdir/rust && export PATH=\$HOME/.cargo/bin:\$HOME/.bun/bin:\$PATH && $command"
  ;;
windows)
  host=${FRIDAY_WINDOWS_HOST:?set FRIDAY_WINDOWS_HOST}
  COPYFILE_DISABLE=1 tar -C "$repo" --exclude rust/target --exclude node_modules \
    -cf - rust Vendor/WebRTCAEC3 |
    ssh "$host" "(if not exist C:\\friday\\$workdir mkdir C:\\friday\\$workdir) & tar -xf - -C C:\\friday\\$workdir"
  ssh "$host" "cd /d C:\\friday\\$workdir\\rust && $command"
  ;;
*)
  echo "unknown target: $target" >&2
  exit 2
  ;;
esac
