# Kubernetes Environment Runtime Design

## Goal

Build one GPU Burn container image that can run across multiple GPU compute capabilities and can be configured at pod startup with Kubernetes ConfigMap environment variables.

## Constraints

`CUDA_VERSION` and `COMPUTE` affect the Docker build. `CUDA_VERSION` selects the NVIDIA CUDA base image, and `COMPUTE` controls the CUDA architecture flags used to build `compare.fatbin`. Kubernetes ConfigMaps are runtime configuration, so they cannot change the already-built CUDA image or rebuild the fatbin.

Runtime ConfigMap values can safely control GPU Burn command-line options such as memory amount, duration, doubles mode, tensor cores, GPU listing, and GPU index.

## Approach

The image will be built with a multi-architecture fatbin by allowing `COMPUTE` to contain one or more compute capability values. The Docker build will record the build-time `CUDA_VERSION` and `COMPUTE` values in image environment variables.

The runtime entrypoint will read ConfigMap-friendly environment variables and convert them into the existing `gpu_burn` CLI options. It will also validate requested `CUDA_VERSION` and `COMPUTE` values against the build metadata so pods fail early when the ConfigMap does not match the image.

## Runtime Environment

The entrypoint will support these variables:

- `GPU_BURN_MEMORY`: value for `-m`, such as `90%` or `2048`
- `GPU_BURN_DURATION`: run length in seconds
- `GPU_BURN_DOUBLES`: boolean value for `-d`
- `GPU_BURN_TENSOR_CORES`: boolean value for `-tc`
- `GPU_BURN_LIST_GPUS`: boolean value for `-l`
- `GPU_BURN_GPU_INDEX`: value for `-i`
- `GPU_BURN_COMPARE_FILE`: optional value for `-c`
- `GPU_BURN_SIGTERM_TIMEOUT`: optional value for `-stts`
- `GPU_BURN_EXTRA_ARGS`: optional extra arguments appended before duration
- `CUDA_VERSION`: optional runtime assertion matching the image build
- `COMPUTE`: optional runtime assertion matching the image build

The image will expose build metadata as:

- `GPU_BURN_BUILT_CUDA_VERSION`
- `GPU_BURN_BUILT_COMPUTE`

## Components

`Makefile` will generate `NVCCFLAGS` from single or multiple `COMPUTE` values. A single value keeps the existing `-arch=compute_NN` behavior. Multiple values generate repeated `-gencode=arch=compute_NN,code=sm_NN` flags plus PTX for the highest architecture.

`Dockerfile` will pass build-time CUDA and compute metadata into the runtime image and use a wrapper entrypoint.

`entrypoint.sh` will validate metadata, convert environment values into CLI arguments, preserve direct command arguments, and exec `/app/gpu_burn`.

Shell tests will exercise entrypoint argument generation and validation without requiring GPUs.

## Testing

Tests will run the entrypoint with `GPU_BURN_BIN` pointed at a stub executable. The stub records arguments so tests can verify exact CLI output. Validation failures will check exit status and error text.

Build verification will include `make` or Docker build where the environment supports it. GPU execution cannot be fully verified without a Kubernetes node with NVIDIA devices, so the documentation will include the Kubernetes commands needed for runtime validation.

## Documentation

The final user-facing guide will explain:

- how the image was built
- why `CUDA_VERSION` and `COMPUTE` must be selected at image build time
- how to build a multi-compute image
- how to create a Kubernetes ConfigMap
- how to run a Kubernetes Job using GPU resources and ConfigMap values
- how to inspect logs and verify the selected runtime arguments
