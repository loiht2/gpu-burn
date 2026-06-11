# GPU Burn Docker and Kubernetes Runbook

This image is built once with a CUDA version and one or more CUDA compute
capabilities, then configured at pod startup with environment variables from a
Kubernetes ConfigMap.

This repo's `deployment/` manifests run GPU Burn as finite Pods, not as a
Kubernetes Job. Each Pod uses `restartPolicy: Never` so a successful benchmark
stays in `Succeeded` instead of being restarted.

## Build the Image

Build a multi-compute image by passing a space-separated `COMPUTE` list:

```bash
docker build \
  --build-arg CUDA_VERSION=13.0.0 \
  --build-arg COMPUTE="75 80 86 89 90" \
  --build-arg IMAGE_DISTRO=ubi8 \
  -t registry.example.com/gpu-burn/gpu-burn:cuda13-multi .
```

Push it to the registry your Kubernetes cluster can pull from:

```bash
docker push registry.example.com/gpu-burn/gpu-burn:cuda13-multi
```

`CUDA_VERSION` and `COMPUTE` are build-time values. The CUDA base image and
`compare.fatbin` are already fixed when the image is created. In Kubernetes,
the same variable names are runtime assertions so a pod fails early if the
ConfigMap does not match the image.

## Runtime Environment Variables

The entrypoint converts these variables into `gpu_burn` options:

| Variable | Example | Effect |
| --- | --- | --- |
| `CUDA_VERSION` | `13.0.0` | Must match `GPU_BURN_BUILT_CUDA_VERSION` baked into the image. |
| `COMPUTE` | `75 80 86 89 90` | Must match `GPU_BURN_BUILT_COMPUTE` baked into the image. |
| `GPU_BURN_MEMORY` | `90%` or `2048` | Adds `-m`. |
| `GPU_BURN_DURATION` | `60` | Sets run time in seconds. Defaults to `60`. |
| `GPU_BURN_DOUBLES` | `true` | Adds `-d`. |
| `GPU_BURN_TENSOR_CORES` | `true` | Adds `-tc`. |
| `GPU_BURN_LIST_GPUS` | `true` | Adds `-l` and exits after listing GPUs. |
| `GPU_BURN_GPU_INDEX` | `0` | Adds `-i 0`. Leave empty to use all visible GPUs. |
| `GPU_BURN_COMPARE_FILE` | `compare.fatbin` | Adds `-c`. Usually not needed. |
| `GPU_BURN_SIGTERM_TIMEOUT` | `30` | Adds `-stts`. |
| `GPU_BURN_EXTRA_ARGS` | `-m 2048 -d` | Appends extra whitespace-separated args before duration. |

Boolean variables accept `true/false`, `yes/no`, `on/off`, and `1/0`.

## Deployment Files

The current Pod-based deployment uses these files:

```text
deployment/resource-claims.yaml
deployment/configmap.yaml
deployment/pods.yaml
```

`deployment/resource-claims.yaml` creates:

- namespace `gpu-burn`
- three `ResourceClaim` objects: `single-gpu-01`, `single-gpu-02`, and `single-gpu-03`
- HAMI device claims using `hami-core-gpu.project-hami.io`

`deployment/configmap.yaml` creates `gpu-burn-config` in namespace `gpu-burn`.

`deployment/pods.yaml` creates:

- `gpu-burn-01`
- `gpu-burn-02`
- `gpu-burn-03`

Each Pod uses:

- `restartPolicy: Never`
- `imagePullPolicy: Always`
- `envFrom.configMapRef.name: gpu-burn-config`
- one ResourceClaim from `deployment/resource-claims.yaml`

`imagePullPolicy: Always` matters because `cuda13-multi` is a mutable tag. It
forces Kubernetes to pull the newly pushed image instead of reusing the node's
cached copy.

## Apply the Pod Deployment

Apply resource claims first, because they also create the namespace:

```bash
kubectl apply -f deployment/resource-claims.yaml
```

Apply the ConfigMap:

```bash
kubectl apply -f deployment/configmap.yaml
```

Create the GPU Burn Pods:

```bash
kubectl apply -f deployment/pods.yaml
```

Check Pod status:

```bash
kubectl get pods -n gpu-burn -o wide
```

Wait for all Pods to finish:

```bash
kubectl wait -n gpu-burn \
  --for=jsonpath='{.status.phase}'=Succeeded \
  pod/gpu-burn-01 pod/gpu-burn-02 pod/gpu-burn-03 \
  --timeout=180s
```

Expected status after a successful finite run:

```text
PHASE: Succeeded
RESTARTS: 0
EXIT: 0
```

## View Performance Logs

GPU Burn detects whether stdout is a terminal. Under Kubernetes stdout is a
pipe, so it emits **one newline-terminated progress line per update** instead of
redrawing a single carriage-return line. Each sample is therefore a normal log
record that `kubectl logs -f` streams in real time — no `tr '\r' '\n'` needed.

Follow real-time GFLOP/s from one Pod:

```bash
kubectl logs -n gpu-burn gpu-burn-01 -f | grep 'Gflop/s'
```

Follow all three Pods at once, interleaved and prefixed with the Pod name (the
Pods carry the label `app: gpu-burn`):

```bash
kubectl logs -n gpu-burn -f --prefix --max-log-requests 3 \
  -l app=gpu-burn | grep 'Gflop/s'
```

Show recent GFLOP/s for all three Pods:

```bash
for pod in gpu-burn-01 gpu-burn-02 gpu-burn-03; do
  echo "== $pod =="
  kubectl logs -n gpu-burn "$pod" | grep 'Gflop/s' | tail
done
```

Show the final result from each Pod:

```bash
for pod in gpu-burn-01 gpu-burn-02 gpu-burn-03; do
  printf '%s ' "$pod"
  kubectl logs -n gpu-burn "$pod" | grep -E 'GPU [0-9]+: OK,.*last:'
done
```

In an interactive terminal GPU Burn keeps the old in-place carriage-return
display, so local `./gpu_burn` runs still show a single updating status line.

## Rerun the Benchmark

For plain Pods, delete and recreate them:

```bash
kubectl delete -f deployment/pods.yaml --ignore-not-found --wait=true
kubectl apply -f deployment/pods.yaml
```

If you change `deployment/configmap.yaml`, apply it before recreating Pods:

```bash
kubectl apply -f deployment/configmap.yaml
kubectl delete -f deployment/pods.yaml --ignore-not-found --wait=true
kubectl apply -f deployment/pods.yaml
```

Existing Pods do not automatically pick up changed ConfigMap values. New Pods
must be created to use the updated environment.

## Common Runs

List GPUs and exit by changing the ConfigMap:

```yaml
GPU_BURN_LIST_GPUS: "true"
```

Run a 10-minute burn with 80 percent of visible GPU memory:

```yaml
GPU_BURN_MEMORY: "80%"
GPU_BURN_DURATION: "600"
GPU_BURN_LIST_GPUS: "false"
```

Run only GPU index 0:

```yaml
GPU_BURN_GPU_INDEX: "0"
```

Use doubles and tensor cores:

```yaml
GPU_BURN_DOUBLES: "true"
GPU_BURN_TENSOR_CORES: "true"
```

## Troubleshooting

If a Pod exits immediately with a `CUDA_VERSION` or `COMPUTE` error, rebuild
the image with matching build args or update the ConfigMap to match the image.

If a Pod stays pending, check ResourceClaims and scheduling:

```bash
kubectl get resourceclaims -n gpu-burn
kubectl describe resourceclaim -n gpu-burn single-gpu-01
kubectl describe pod -n gpu-burn gpu-burn-01
```

If a Pod starts but GPU Burn reports no CUDA devices, confirm the HAMI device
plugin or your NVIDIA GPU device plugin is running on the node.

If a finite benchmark appears to restart after success, check that
`deployment/pods.yaml` still has:

```yaml
restartPolicy: Never
```

If you pushed a new image but the Pod appears to run old code, check that
`deployment/pods.yaml` still has:

```yaml
imagePullPolicy: Always
```

Then recreate the Pods.
