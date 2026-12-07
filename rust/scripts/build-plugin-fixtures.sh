#!/usr/bin/env bash
# Builds the Rust fixture extension libraries for `friday --selftest plugins`.
# Output lands in rust/target/debug/examples/ (or pass --release).
set -euo pipefail

repo_rust=$(cd "$(dirname "$0")/.." && pwd)
cd "$repo_rust"
cargo build -p friday-plugin-abi --examples "$@"
