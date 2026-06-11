# Kubernetes Environment Runtime Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a GPU Burn image that supports multiple CUDA compute capabilities and is configured in Kubernetes through ConfigMap environment variables.

**Architecture:** The Makefile converts one or more `COMPUTE` values into CUDA architecture flags at build time. The Docker runtime image records build metadata and starts through a Bash entrypoint that maps environment variables to the existing `gpu_burn` CLI. Documentation explains the immutable build-time values and Kubernetes runtime flow.

**Tech Stack:** Docker, GNU Make, Bash, CUDA/NVIDIA container images, Kubernetes YAML.

---

## File Structure

- Create `entrypoint.sh`: runtime environment-to-CLI adapter and build metadata validator.
- Create `tests/test-entrypoint.sh`: shell tests using a stub `GPU_BURN_BIN`.
- Create `tests/test-makefile-compute.sh`: shell tests for Makefile `COMPUTE` flag generation.
- Modify `Makefile`: generate multi-architecture `-gencode` flags when `COMPUTE` contains multiple values.
- Modify `Dockerfile`: copy the entrypoint, record build metadata, and use the entrypoint.
- Modify `README.md`: summarize Docker and Kubernetes usage.
- Create `docs/kubernetes.md`: complete build and Kubernetes runbook.

### Task 1: Entrypoint Tests

**Files:**
- Create: `tests/test-entrypoint.sh`
- Later create: `entrypoint.sh`

- [ ] **Step 1: Write failing tests**

```bash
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
        printf 'FAIL: %s\nexpected: %s\nactual:   %s\n' "$message" "$expected" "$actual" >&2
        exit 1
    fi
}

make_stub() {
    local stub="$TMP_DIR/gpu_burn_stub"
    cat > "$stub" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$GPU_BURN_ARG_FILE"
STUB
    chmod +x "$stub"
    printf '%s' "$stub"
}

run_entrypoint() {
    local outfile="$TMP_DIR/args"
    : > "$outfile"
    GPU_BURN_ARG_FILE="$outfile" GPU_BURN_BIN="$(make_stub)" "$ENTRYPOINT" "$@"
    paste -sd ' ' "$outfile"
}

actual="$(GPU_BURN_MEMORY=90% GPU_BURN_DURATION=120 GPU_BURN_DOUBLES=true GPU_BURN_TENSOR_CORES=yes GPU_BURN_GPU_INDEX=0 run_entrypoint)"
assert_eq "-m 90% -d -tc -i 0 120" "$actual" "env values become gpu_burn options"

actual="$(GPU_BURN_LIST_GPUS=true run_entrypoint)"
assert_eq "-l" "$actual" "list mode omits default duration"

actual="$(GPU_BURN_EXTRA_ARGS='-m 2048 -d' GPU_BURN_DURATION=30 run_entrypoint)"
assert_eq "-m 2048 -d 30" "$actual" "extra args are appended before duration"

actual="$(GPU_BURN_MEMORY=50% run_entrypoint -h)"
assert_eq "-m 50% -h" "$actual" "explicit command args suppress default duration"

set +e
output="$(CUDA_VERSION=12.0.0 GPU_BURN_BUILT_CUDA_VERSION=13.0.0 GPU_BURN_ARG_FILE="$TMP_DIR/unused" GPU_BURN_BIN="$(make_stub)" "$ENTRYPOINT" 2>&1)"
status=$?
set -e
if [[ "$status" -eq 0 || "$output" != *"CUDA_VERSION"* ]]; then
    printf 'FAIL: CUDA mismatch should fail with message, status=%s output=%s\n' "$status" "$output" >&2
    exit 1
fi

set +e
output="$(COMPUTE='75 80' GPU_BURN_BUILT_COMPUTE='75 86' GPU_BURN_ARG_FILE="$TMP_DIR/unused" GPU_BURN_BIN="$(make_stub)" "$ENTRYPOINT" 2>&1)"
status=$?
set -e
if [[ "$status" -eq 0 || "$output" != *"COMPUTE"* ]]; then
    printf 'FAIL: COMPUTE mismatch should fail with message, status=%s output=%s\n' "$status" "$output" >&2
    exit 1
fi

printf 'entrypoint tests passed\n'
```

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/test-entrypoint.sh`

Expected: FAIL because `entrypoint.sh` does not exist yet.

### Task 2: Multi-Compute Makefile Tests

**Files:**
- Create: `tests/test-makefile-compute.sh`
- Modify: `Makefile`

- [ ] **Step 1: Write failing tests**

```bash
#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local message="$3"
    if [[ "$haystack" != *"$needle"* ]]; then
        printf 'FAIL: %s\nmissing: %s\noutput: %s\n' "$message" "$needle" "$haystack" >&2
        exit 1
    fi
}

single="$(make -B -n -C "$ROOT_DIR" compare.fatbin COMPUTE=75 2>/dev/null)"
assert_contains "$single" "-arch=compute_75" "single compute keeps existing arch flag"

multi="$(make -B -n -C "$ROOT_DIR" compare.fatbin COMPUTE='75 80 8.6' 2>/dev/null)"
assert_contains "$multi" "-gencode=arch=compute_75,code=sm_75" "multi compute includes sm_75"
assert_contains "$multi" "-gencode=arch=compute_80,code=sm_80" "multi compute includes sm_80"
assert_contains "$multi" "-gencode=arch=compute_86,code=sm_86" "multi compute normalizes dotted values"
assert_contains "$multi" "-gencode=arch=compute_86,code=compute_86" "multi compute includes PTX for final architecture"

printf 'makefile compute tests passed\n'
```

- [ ] **Step 2: Run test to verify it fails**

Run: `bash tests/test-makefile-compute.sh`

Expected: FAIL because multiple `COMPUTE` values currently generate one invalid `-arch` flag.

### Task 3: Runtime Implementation

**Files:**
- Create: `entrypoint.sh`
- Modify: `Dockerfile`
- Modify: `Makefile`

- [ ] **Step 1: Implement `entrypoint.sh`**

The script must validate `CUDA_VERSION` and `COMPUTE`, build arguments for `GPU_BURN_*` env vars, append explicit command args when present, default to `60` seconds when no duration is supplied, and exec `${GPU_BURN_BIN:-/app/gpu_burn}`.

- [ ] **Step 2: Implement Makefile multi-compute generation**

Single `COMPUTE=75` must keep `-arch=compute_75`. Multiple values such as `COMPUTE='75 80 8.6'` must generate `-gencode` flags for each `sm_XX` and PTX for the final architecture.

- [ ] **Step 3: Update Dockerfile**

Copy `entrypoint.sh`, set executable permissions, expose `GPU_BURN_BUILT_CUDA_VERSION` and `GPU_BURN_BUILT_COMPUTE`, and change the entrypoint to `/app/entrypoint.sh`.

- [ ] **Step 4: Run tests**

Run:

```bash
bash tests/test-entrypoint.sh
bash tests/test-makefile-compute.sh
```

Expected: both scripts exit 0.

### Task 4: Documentation

**Files:**
- Modify: `README.md`
- Create: `docs/kubernetes.md`

- [ ] **Step 1: Document build command**

Include:

```bash
docker build \
  --build-arg CUDA_VERSION=13.0.0 \
  --build-arg COMPUTE="75 80 86 89 90" \
  --build-arg IMAGE_DISTRO=ubi8 \
  -t gpu-burn:cuda13-multi .
```

- [ ] **Step 2: Document Kubernetes ConfigMap and Job**

Include ConfigMap environment keys for `CUDA_VERSION`, `COMPUTE`, and `GPU_BURN_*`, plus a Job that requests `nvidia.com/gpu`.

- [ ] **Step 3: Run documentation checks**

Run:

```bash
rg -n "GPU_BURN_|ConfigMap|CUDA_VERSION|COMPUTE|nvidia.com/gpu" README.md docs/kubernetes.md
```

Expected: the command prints the documented settings in both files.
