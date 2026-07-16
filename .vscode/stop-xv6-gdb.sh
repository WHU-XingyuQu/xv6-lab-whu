#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PID_FILE="$ROOT_DIR/.vscode/.xv6-qemu.pid"

if [[ ! -f "$PID_FILE" ]]; then
  exit 0
fi

qemu_pid="$(cat "$PID_FILE")"
rm -f "$PID_FILE"

if [[ -n "$qemu_pid" ]] && kill -0 "$qemu_pid" 2>/dev/null; then
  kill "$qemu_pid" 2>/dev/null || true
  wait "$qemu_pid" 2>/dev/null || true
fi
