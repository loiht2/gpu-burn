#!/usr/bin/env bash
set -euo pipefail

fail() {
    printf 'gpu-burn entrypoint: %s\n' "$*" >&2
    exit 64
}

is_true() {
    local name="$1"
    local value="${!name:-}"
    local normalized="${value,,}"

    case "$normalized" in
    "" | 0 | false | no | n | off)
        return 1
        ;;
    1 | true | yes | y | on)
        return 0
        ;;
    *)
        fail "$name must be a boolean value: true/false, yes/no, on/off, or 1/0"
        ;;
    esac
}

normalize_compute_list() {
    local value="${1//,/ }"
    local token
    local normalized=""

    value="${value//$'\t'/ }"
    value="${value//$'\n'/ }"

    for token in $value; do
        token="${token//./}"
        token="${token#compute_}"
        token="${token#sm_}"
        normalized+="${normalized:+ }$token"
    done

    printf '%s' "$normalized"
}

if [[ -n "${CUDA_VERSION:-}" && -n "${GPU_BURN_BUILT_CUDA_VERSION:-}" &&
    "$CUDA_VERSION" != "$GPU_BURN_BUILT_CUDA_VERSION" ]]; then
    fail "CUDA_VERSION=${CUDA_VERSION} does not match image build GPU_BURN_BUILT_CUDA_VERSION=${GPU_BURN_BUILT_CUDA_VERSION}"
fi

if [[ -n "${COMPUTE:-}" && -n "${GPU_BURN_BUILT_COMPUTE:-}" ]]; then
    requested_compute="$(normalize_compute_list "$COMPUTE")"
    built_compute="$(normalize_compute_list "$GPU_BURN_BUILT_COMPUTE")"
    if [[ "$requested_compute" != "$built_compute" ]]; then
        fail "COMPUTE=${COMPUTE} does not match image build GPU_BURN_BUILT_COMPUTE=${GPU_BURN_BUILT_COMPUTE}"
    fi
fi

args=()

if [[ -n "${GPU_BURN_MEMORY:-}" ]]; then
    args+=("-m" "$GPU_BURN_MEMORY")
fi

if is_true GPU_BURN_DOUBLES; then
    args+=("-d")
fi

if is_true GPU_BURN_TENSOR_CORES; then
    args+=("-tc")
fi

if is_true GPU_BURN_LIST_GPUS; then
    args+=("-l")
fi

if [[ -n "${GPU_BURN_GPU_INDEX:-}" ]]; then
    args+=("-i" "$GPU_BURN_GPU_INDEX")
fi

if [[ -n "${GPU_BURN_COMPARE_FILE:-}" ]]; then
    args+=("-c" "$GPU_BURN_COMPARE_FILE")
fi

if [[ -n "${GPU_BURN_SIGTERM_TIMEOUT:-}" ]]; then
    args+=("-stts" "$GPU_BURN_SIGTERM_TIMEOUT")
fi

if [[ -n "${GPU_BURN_EXTRA_ARGS:-}" ]]; then
    read -r -a extra_args <<<"$GPU_BURN_EXTRA_ARGS"
    args+=("${extra_args[@]}")
fi

if [[ "$#" -gt 0 ]]; then
    args+=("$@")
elif ! is_true GPU_BURN_LIST_GPUS; then
    args+=("${GPU_BURN_DURATION:-60}")
fi

exec "${GPU_BURN_BIN:-/app/gpu_burn}" "${args[@]}"
