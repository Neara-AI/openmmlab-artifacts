#!/bin/bash
# Run build_wheels.sh inside the CUDA 13.0 image from tools/Dockerfile, so the host needs only docker.

set -e

if [ $# -ne 1 ]; then
    echo "Usage: $0 <wheel-dir>"
    exit 1
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_dir="$(dirname "$script_dir")"
mkdir -p "$1"
wheel_dir="$(cd "$1" && pwd)"
image=openmmlab-artifacts-builder:cu130

# The Dockerfile copies nothing in, so build it without a context.
docker build -t "$image" - < "$script_dir/Dockerfile"

# The repo is mounted read-only and copied into the container, so the venv and build artifacts stay out of the
# checkout. Running as the calling user keeps the wheels owned by them. --init forwards Ctrl-C to the build.
docker run --rm --init --user "$(id -u):$(id -g)" -e HOME=/tmp/home ${MAX_JOBS:+-e MAX_JOBS="$MAX_JOBS"} \
    -v "$repo_dir":/src:ro -v "$wheel_dir":/wheels "$image" \
    bash -c 'mkdir -p "$HOME" && cp -r /src/tools /src/external /tmp/ && cd /tmp && bash tools/build_wheels.sh /wheels'
