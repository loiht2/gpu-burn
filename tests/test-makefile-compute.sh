#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local message="$3"

    if [[ "$haystack" != *"$needle"* ]]; then
        printf 'FAIL: %s\nmissing: %s\noutput: %s\n' \
            "$message" "$needle" "$haystack" >&2
        exit 1
    fi
}

single="$(make -B -n -C "$ROOT_DIR" compare.fatbin COMPUTE=75 2>/dev/null)"
assert_contains "$single" "-arch=compute_75" \
    "single compute keeps existing arch flag"

multi="$(make -B -n -C "$ROOT_DIR" compare.fatbin COMPUTE='75 80 8.6' 2>/dev/null)"
assert_contains "$multi" "-gencode=arch=compute_75,code=sm_75" \
    "multi compute includes sm_75"
assert_contains "$multi" "-gencode=arch=compute_80,code=sm_80" \
    "multi compute includes sm_80"
assert_contains "$multi" "-gencode=arch=compute_86,code=sm_86" \
    "multi compute normalizes dotted values"
assert_contains "$multi" "-gencode=arch=compute_86,code=compute_86" \
    "multi compute includes PTX for final architecture"

set +e
advanced="$(
    make -B -n -C "$ROOT_DIR" compare.fatbin \
        COMPUTE= \
        NVCCFLAGS='-gencode=arch=compute_86,code=sm_86' \
        2>&1
)"
status=$?
set -e
if [[ "$status" -ne 0 ]]; then
    printf 'FAIL: empty COMPUTE should allow custom NVCCFLAGS\noutput: %s\n' \
        "$advanced" >&2
    exit 1
fi
assert_contains "$advanced" "-gencode=arch=compute_86,code=sm_86" \
    "empty COMPUTE preserves custom NVCCFLAGS path"

printf 'makefile compute tests passed\n'
