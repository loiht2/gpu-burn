#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENTRYPOINT="$ROOT_DIR/entrypoint.sh"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

assert_eq() {
    local expected="$1"
    local actual="$2"
    local message="$3"

    if [[ "$expected" != "$actual" ]]; then
        printf 'FAIL: %s\nexpected: %s\nactual:   %s\n' \
            "$message" "$expected" "$actual" >&2
        exit 1
    fi
}

make_stub() {
    local stub="$TMP_DIR/gpu_burn_stub"

    cat >"$stub" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$GPU_BURN_ARG_FILE"
STUB
    chmod +x "$stub"
    printf '%s' "$stub"
}

run_entrypoint() {
    local outfile="$TMP_DIR/args"

    : >"$outfile"
    GPU_BURN_ARG_FILE="$outfile" GPU_BURN_BIN="$(make_stub)" "$ENTRYPOINT" "$@"
    paste -sd ' ' "$outfile"
}

actual="$(
    GPU_BURN_MEMORY=90% \
    GPU_BURN_DURATION=120 \
    GPU_BURN_DOUBLES=true \
    GPU_BURN_TENSOR_CORES=yes \
    GPU_BURN_GPU_INDEX=0 \
    run_entrypoint
)"
assert_eq "-m 90% -d -tc -i 0 120" "$actual" \
    "env values become gpu_burn options"

actual="$(GPU_BURN_LIST_GPUS=true run_entrypoint)"
assert_eq "-l" "$actual" "list mode omits default duration"

actual="$(
    GPU_BURN_EXTRA_ARGS='-m 2048 -d' \
    GPU_BURN_DURATION=30 \
    run_entrypoint
)"
assert_eq "-m 2048 -d 30" "$actual" \
    "extra args are appended before duration"

actual="$(GPU_BURN_MEMORY=50% run_entrypoint -h)"
assert_eq "-m 50% -h" "$actual" \
    "explicit command args suppress default duration"

actual="$(
    COMPUTE='7.5 8.0' \
    GPU_BURN_BUILT_COMPUTE='75 80' \
    run_entrypoint
)"
assert_eq "60" "$actual" "compute validation normalizes dotted values"

set +e
output="$(
    CUDA_VERSION=12.0.0 \
    GPU_BURN_BUILT_CUDA_VERSION=13.0.0 \
    GPU_BURN_ARG_FILE="$TMP_DIR/unused" \
    GPU_BURN_BIN="$(make_stub)" \
    "$ENTRYPOINT" 2>&1
)"
status=$?
set -e
if [[ "$status" -eq 0 || "$output" != *"CUDA_VERSION"* ]]; then
    printf 'FAIL: CUDA mismatch should fail with message, status=%s output=%s\n' \
        "$status" "$output" >&2
    exit 1
fi

set +e
output="$(
    COMPUTE='75 80' \
    GPU_BURN_BUILT_COMPUTE='75 86' \
    GPU_BURN_ARG_FILE="$TMP_DIR/unused" \
    GPU_BURN_BIN="$(make_stub)" \
    "$ENTRYPOINT" 2>&1
)"
status=$?
set -e
if [[ "$status" -eq 0 || "$output" != *"COMPUTE"* ]]; then
    printf 'FAIL: COMPUTE mismatch should fail with message, status=%s output=%s\n' \
        "$status" "$output" >&2
    exit 1
fi

printf 'entrypoint tests passed\n'
