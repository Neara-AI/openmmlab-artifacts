# Build environment for tools/build_wheels.sh: CUDA 13.0 toolkit (nvcc), Python 3.12 with headers, and
# libsparsehash-dev for torchsparse. Used by tools/build_wheels_docker.sh.
FROM nvidia/cuda:13.0.2-devel-ubuntu24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends git curl ca-certificates python3.12 python3.12-venv python3.12-dev libsparsehash-dev build-essential && rm -rf /var/lib/apt/lists/*
RUN curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR=/usr/local/bin sh
