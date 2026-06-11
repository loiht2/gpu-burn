#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PODS_MANIFEST="$ROOT_DIR/deployment/pods.yaml"

if [[ ! -f "$PODS_MANIFEST" ]]; then
    printf 'deployment/pods.yaml not present; skipping deployment manifest checks\n'
    exit 0
fi

pod_count="$(grep -c '^kind: Pod$' "$PODS_MANIFEST")"
restart_never_count="$(grep -c '^  restartPolicy: Never$' "$PODS_MANIFEST" || true)"
pull_always_count="$(grep -c '^      imagePullPolicy: Always$' "$PODS_MANIFEST" || true)"

if [[ "$pod_count" -eq 0 ]]; then
    printf 'FAIL: deployment/pods.yaml does not define any Pods\n' >&2
    exit 1
fi

if [[ "$restart_never_count" -ne "$pod_count" ]]; then
    printf 'FAIL: each finite gpu-burn Pod must set restartPolicy: Never; pods=%s restartPolicyNever=%s\n' \
        "$pod_count" "$restart_never_count" >&2
    exit 1
fi

if [[ "$pull_always_count" -ne "$pod_count" ]]; then
    printf 'FAIL: each Pod using the mutable cuda13-multi tag must set imagePullPolicy: Always; pods=%s imagePullPolicyAlways=%s\n' \
        "$pod_count" "$pull_always_count" >&2
    exit 1
fi

printf 'deployment manifest tests passed\n'
