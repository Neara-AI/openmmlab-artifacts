# OpenMMLab Artifacts

## Quickstart

### Build Wheel Files

Prerequisites: CUDA toolkit 13.0 or newer 13.x on `PATH` with `CUDA_HOME` set (torch 2.14.1+cu130
refuses to build extensions with a different CUDA major version), and `libsparsehash-dev` for torchsparse.

To build the wheel files:

```sh
# Outputs are stored as wheelhouse/*whl
./tools/build_wheels.sh wheelhouse
```

Or build inside docker, which needs no host CUDA toolkit or sparsehash (and no GPU). The image is defined in
`tools/Dockerfile`. All builds run in parallel, each with up to `MAX_JOBS` compiler processes (default: all
cores), so set `MAX_JOBS` on smaller machines:

```sh
MAX_JOBS=24 ./tools/build_wheels_docker.sh wheelhouse
```

### Add Wheel Files to Release

See the following guide.

https://docs.github.com/en/repositories/releasing-projects-on-github/managing-releases-in-a-repository

## Torchsparse

torchsparse v1.4.0 is built from a clone of https://github.com/mit-han-lab/torchsparse/tree/v1.4.0 with
`external/torchsparse.patch` applied.

## mmcv

mmcv v2.1.0 is built from a clone with `external/mmcv.patch` applied, so its extensions compile as
C++20 (required by torch 2.14 headers).

## flash-attn

flash-attn 2.8.3 is built from its PyPI sdist with `external/flash-attn.patch` applied, which switches
its hardcoded `-std=c++17` to C++20 (required by torch 2.14 headers).

flash-attn 3 (`flash_attn_3`) is built from a pinned upstream commit of `hopper/`; it has Hopper (sm_90a) and
sm_80 kernels only (no Blackwell).
