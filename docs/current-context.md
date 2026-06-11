# Current Project Context

Snapshot time: 2026-06-10T14:53:26Z

## Workspace

- Project path: `/home/ubuntu/loiht2/my-projects/gpu-burn`
- Current branch: `k8s-env-runtime-config`
- Current Kubernetes context: `kubernetes-admin@kubernetes`
- Main image tag in use: `registry.example.com/gpu-burn/gpu-burn:cuda13-multi`

Current uncommitted work includes:

- `Dockerfile`
- `Makefile`
- `README.md`
- `gpu_burn-drv.cpp`
- `entrypoint.sh`
- `docs/`
- `tests/`
- `deployment/`

## Main Goal

Build one GPU Burn Docker image that can run on Kubernetes and be configured
through a ConfigMap.

Important distinction:

- `CUDA_VERSION` and `COMPUTE` are build-time values.
- Kubernetes ConfigMap values can control runtime behavior.
- At runtime, `CUDA_VERSION` and `COMPUTE` are used as assertions to make sure
  the pod is using the expected image.

## Docker Image

The image was built with CUDA 13 and multiple compute capabilities:

```bash
docker build \
  --build-arg CUDA_VERSION=13.0.0 \
  --build-arg COMPUTE="75 80 86 89 90" \
  --build-arg IMAGE_DISTRO=ubi8 \
  -t registry.example.com/gpu-burn/gpu-burn:cuda13-multi .
```

It was pushed with:

```bash
docker push registry.example.com/gpu-burn/gpu-burn:cuda13-multi
```

Latest pushed digest observed in Kubernetes:

```text
sha256:e7820992d5c2740ca2aefd4b7e64226e5eef3f2084546a5b2357dd6d1ac3030c
```

This digest includes the real-time logging fix: `gpu_burn` now detects a non-TTY
stdout and prints newline-terminated progress lines so Kubernetes/CRI streams
each GFLOP/s sample immediately instead of buffering carriage-return-only output.

## Multi-Compute Behavior

The Makefile supports a space-separated `COMPUTE` list.

Example:

```bash
COMPUTE="75 80 86 89 90"
```

This produces CUDA fatbin code for multiple architectures:

```text
sm_75
sm_80
sm_86
sm_89
sm_90
compute_90 PTX fallback
```

The Docker image can therefore include native SASS/cubin code for several GPU
architectures in one `compare.fatbin`.

## Runtime Entrypoint

`entrypoint.sh` converts ConfigMap environment variables into `gpu_burn`
arguments.

Supported runtime variables:

- `GPU_BURN_MEMORY`
- `GPU_BURN_DURATION`
- `GPU_BURN_DOUBLES`
- `GPU_BURN_TENSOR_CORES`
- `GPU_BURN_LIST_GPUS`
- `GPU_BURN_GPU_INDEX`
- `GPU_BURN_COMPARE_FILE`
- `GPU_BURN_SIGTERM_TIMEOUT`
- `GPU_BURN_EXTRA_ARGS`
- `CUDA_VERSION`
- `COMPUTE`

## Kubernetes Deployment Style

The current deployment uses plain Pods, not a Kubernetes Job.

Deployment files:

```text
deployment/resource-claims.yaml
deployment/configmap.yaml
deployment/pods.yaml
```

Resource claims:

- Namespace: `gpu-burn`
- Device class: `hami-core-gpu.project-hami.io`
- Three ResourceClaims:
  - `single-gpu-01`
  - `single-gpu-02`
  - `single-gpu-03`
- Each claim requests:
  - `cores: 30`
  - `memory: "8000Mi"`
  - `count: 1`

Pods:

- `gpu-burn-01`
- `gpu-burn-02`
- `gpu-burn-03`

Important Pod settings:

```yaml
restartPolicy: Never
imagePullPolicy: Always
```

`restartPolicy: Never` prevents successful finite burns from being restarted.
`imagePullPolicy: Always` matters because `cuda13-multi` is a mutable tag.

## Current ConfigMap Values

```yaml
CUDA_VERSION: "13.0.0"
COMPUTE: "75 80 86 89 90"
GPU_BURN_MEMORY: "90%"
GPU_BURN_DURATION: "60"
GPU_BURN_DOUBLES: "false"
GPU_BURN_TENSOR_CORES: "false"
GPU_BURN_LIST_GPUS: "false"
GPU_BURN_GPU_INDEX: ""
```

## Apply and Rerun

Apply resource claims:

```bash
kubectl apply -f deployment/resource-claims.yaml
```

Apply ConfigMap:

```bash
kubectl apply -f deployment/configmap.yaml
```

Create Pods:

```bash
kubectl apply -f deployment/pods.yaml
```

Rerun Pods:

```bash
kubectl delete -f deployment/pods.yaml --ignore-not-found --wait=true
kubectl apply -f deployment/pods.yaml
```

Wait for completion:

```bash
kubectl wait -n gpu-burn \
  --for=jsonpath='{.status.phase}'=Succeeded \
  pod/gpu-burn-01 pod/gpu-burn-02 pod/gpu-burn-03 \
  --timeout=180s
```

## Real-Time GFLOP/s Logs

Live progress is now newline-delimited under Kubernetes, so no `tr '\r' '\n'` is
needed. Follow live GFLOP/s for one Pod:

```bash
kubectl logs -n gpu-burn gpu-burn-01 -f | grep 'Gflop/s'
```

Follow all Pods at once, interleaved and prefixed (Pods carry `app: gpu-burn`):

```bash
kubectl logs -n gpu-burn -f --prefix --max-log-requests 3 \
  -l app=gpu-burn | grep 'Gflop/s'
```

Show recent GFLOP/s for all Pods:

```bash
for pod in gpu-burn-01 gpu-burn-02 gpu-burn-03; do
  echo "== $pod =="
  kubectl logs -n gpu-burn "$pod" | grep 'Gflop/s' | tail
done
```

Show final result from each Pod:

```bash
for pod in gpu-burn-01 gpu-burn-02 gpu-burn-03; do
  printf '%s ' "$pod"
  kubectl logs -n gpu-burn "$pod" | grep -E 'GPU [0-9]+: OK,.*last:'
done
```

## HAMi SM Time-Slicing Verification

Node `a30-node` exposes two NVIDIA A30 devices via the HAMi DRA driver
(`hami-gpu-0` UUID `GPU-26e02ca7...`, `hami-gpu-1` UUID `GPU-a4d27439...`), each
advertising `cores: 100` and `memory: 24Gi`. Because there are two GPUs, the
scheduler can spread Pods across both; a meaningful sharing test must pin all
tenants to one GPU with a DRA CEL device selector on `uuid`.

Controlled experiment on a single A30 (`hami-gpu-0`), memory held at `8000Mi`,
only the `cores` cap varied:

```text
Full GPU      (cores:100, 1 pod)   F   = ~9360 Gflop/s   (baseline)
One capped    (cores:30,  1 pod)   P1  = ~8700 Gflop/s   (~0.93 F)
Three capped  (cores:30,  3 pods)  each ≈ 2858 Gflop/s   (~0.30 F), sum ≈ 8575 (~0.92 F)
                                   c1=2859  c2=2861  c3=2855  (spread 0.2%)
```

Conclusion: HAMi SM time-slicing works correctly. The `cores` limit is elastic
under the default policy — a lone tenant bursts to near-full GPU (P1 ≈ 0.93 F),
while under contention each tenant is throttled to its ~30% share, fairly and
near-identically balanced, summing to ~90% of the GPU (negligible slicing
overhead). HAMi throttles by delaying kernel launches per the per-container SM
limit. To force the cap even when idle, set `GPU_CORE_UTILIZATION_POLICY=FORCE`.

## Tests and Verification

Local verification commands that have passed:

```bash
bash tests/test-entrypoint.sh
bash tests/test-makefile-compute.sh
bash tests/test-deployment-manifests.sh
bash tests/test-k8s-log-format.sh
bash -n entrypoint.sh tests/test-entrypoint.sh tests/test-makefile-compute.sh tests/test-deployment-manifests.sh tests/test-k8s-log-format.sh
git diff --check
```

Docker build and push also completed successfully for the registry image above.

## Notes

- `docs/kubernetes.md` is now Pod-focused rather than Job-focused.
- `README.md` points users to the Kubernetes runbook.
- `gpu_burn-drv.cpp` now emits newline-delimited performance summaries and a
  final `last: ... Gflop/s` line.
- `deployment/` was previously ignored by `.gitignore`; check whether you want
  deployment manifests tracked in Git.
