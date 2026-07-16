#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PID_FILE="$ROOT_DIR/.vscode/.xv6-qemu.pid"
GDB_PORT=25000

cleanup_stale_pid() {
  if [[ -f "$PID_FILE" ]]; then
    local old_pid
    old_pid="$(cat "$PID_FILE")"
    if [[ -n "$old_pid" ]] && kill -0 "$old_pid" 2>/dev/null; then
      kill "$old_pid" 2>/dev/null || true
      wait "$old_pid" 2>/dev/null || true
    fi
    rm -f "$PID_FILE"
  fi
}

cleanup_stale_pid

cd "$ROOT_DIR"
make CPUS=1 qemu-gdb &
qemu_pid=$!
echo "$qemu_pid" > "$PID_FILE"

trap 'rm -f "$PID_FILE"' EXIT

until ss -H -ltn | grep -q ":$GDB_PORT "; do
  if ! kill -0 "$qemu_pid" 2>/dev/null; then
    echo "xv6 qemu-gdb exited before gdb port $GDB_PORT became ready" >&2
    exit 1
  fi
  sleep 0.1
done

echo "__XV6_QEMU_GDB_READY__"
wait "$qemu_pid"
