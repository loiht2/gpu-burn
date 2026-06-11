#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE="$ROOT_DIR/gpu_burn-drv.cpp"

if ! grep -q 'Performance summary' "$SOURCE"; then
    printf 'FAIL: gpu_burn-drv.cpp should emit newline-delimited Performance summary logs for Kubernetes\n' >&2
    exit 1
fi

if ! grep -q 'Gflop/s' "$SOURCE"; then
    printf 'FAIL: gpu_burn-drv.cpp should include Gflop/s in stable log records\n' >&2
    exit 1
fi

# The live progress line must stream in real time when stdout is not a terminal
# (e.g. Kubernetes/CRI captured container stdout).  That requires detecting a
# non-TTY and terminating each progress sample with a newline instead of relying
# on carriage-return-only redraws, which the runtime buffers as one partial line.
if ! grep -q 'isatty(fileno(stdout))' "$SOURCE"; then
    printf 'FAIL: gpu_burn-drv.cpp should detect a non-TTY stdout with isatty(fileno(stdout)) for real-time logs\n' >&2
    exit 1
fi

if ! grep -Eq '!stdoutIsTty' "$SOURCE"; then
    printf 'FAIL: gpu_burn-drv.cpp should emit newline-terminated progress lines when stdout is not a TTY\n' >&2
    exit 1
fi

printf 'kubernetes log format tests passed\n'
