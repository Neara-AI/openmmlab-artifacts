#!/bin/bash

if [ $# -ne 1 ]; then
    echo "Usage: $0 <wheel-dir>"
    exit 1
fi

WHEEL_DIR="$1"

# Requires CUDA toolkit 13.0+ (13.x; torch refuses a different major version) on PATH/CUDA_HOME,
# and libsparsehash-dev for torchsparse.
export FORCE_CUDA=1
# torch 2.14.1+cu130 supports sm_75..sm_120. 12.0 is Blackwell (RTX PRO 6000 / RTX 50xx).
export TORCH_CUDA_ARCH_LIST="7.5 8.0 8.6 9.0 10.0 12.0+PTX"
export TORCH_NVCC_FLAGS="-Xfatbin -compress-all"
export MMCV_WITH_OPS=1

export UV_HTTP_TIMEOUT=300

export venvdir=".venv_$(date +%Y.%m.%d_%H.%M.%S)"

uv venv $venvdir --python=3.12
source $venvdir/bin/activate

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# These pip dependencies need to be adjusted to match polez, especially pytorch.
# setuptools<82: mmcv's setup.py imports pkg_resources, removed in setuptools 82.
# ninja: without it torch compiles extension sources one at a time.
# psutil: flash-attn's setup.py imports it.
uv pip install pip 'setuptools<82' wheel openmim 'numpy<2.0.0' ninja psutil

# Install Pytorch with pip because uv pip install does not work well.
python -m pip install 'torch==2.14.1' 'torchvision==0.29.1' --index-url=https://download.pytorch.org/whl/cu130

# The builds below are independent, so each runs as a background job logging to $logdir/<name>.log.
# Each torch extension build runs up to MAX_JOBS (default: all cores) compilers, so set MAX_JOBS to
# bound the total load when cores or RAM are tight.
logdir="$venvdir/logs"
mkdir -p "$logdir"
declare -A jobs
run() {
    local name=$1
    shift
    "$@" >"$logdir/$name.log" 2>&1 &
    jobs[$!]=$name
    echo "Started $name (log: $logdir/$name.log)"
}

# --no-build-isolation: build against the torch installed above, not one pulled into an isolated
# build env (PyPI's default torch is a different CUDA build).
# Build mmcv from a patched clone: its setup.py forces -std=c++17, but torch 2.14 headers require C++20.
mmcv_src="$(mktemp -d)/mmcv"
git clone --depth 1 --branch v2.1.0 https://github.com/open-mmlab/mmcv.git "$mmcv_src"
git -C "$mmcv_src" apply "${script_dir}/../external/mmcv.patch"
run mmcv python -m pip wheel --no-deps --no-build-isolation --no-binary=:all: --wheel-dir="$WHEEL_DIR" "$mmcv_src" --no-cache-dir

# Build openmmlab wheels
run openmmlab python -m pip wheel --no-deps --no-build-isolation --no-binary=:all: --wheel-dir="$WHEEL_DIR" \
    'git+https://github.com/open-mmlab/mmengine.git@v0.10.7#egg=mmengine' \
    'git+https://github.com/open-mmlab/mmdetection.git@v3.3.0#egg=mmdet' \
    'git+https://github.com/open-mmlab/mmdetection3d.git@v1.4.0#egg=mmdet3d' \
    --no-cache-dir

# Build torchsparse from a patched v1.4.0 clone.
torchsparse_src="$(mktemp -d)/torchsparse"
git clone --depth 1 --branch v1.4.0 https://github.com/mit-han-lab/torchsparse.git "$torchsparse_src"
git -C "$torchsparse_src" apply "${script_dir}/../external/torchsparse.patch"
run torchsparse python -m pip wheel --no-deps --no-build-isolation --wheel-dir="$WHEEL_DIR" "$torchsparse_src" --no-cache-dir

# Build the PyG extensions from their PyPI sdists: PyG publishes no wheels past torch 2.11.
# One job each, since a single pip call builds its packages one after another.
for pkg in 'torch-scatter==2.1.2' 'torch-sparse==0.6.18' 'torch-cluster==1.6.3'; do
    run "${pkg%%==*}" python -m pip wheel --no-deps --no-build-isolation --no-binary=:all: --wheel-dir="$WHEEL_DIR" \
        "$pkg" --no-cache-dir
done

# Build pointops from upstream Pointcept.
run pointops python -m pip wheel --no-deps --no-build-isolation --wheel-dir="$WHEEL_DIR" \
    'git+https://github.com/Pointcept/Pointcept.git#subdirectory=libs/pointops' \
    --no-cache-dir

# Build flash-attn from its PyPI sdist: prebuilt wheels stop at torch 2.8. FORCE_BUILD skips the download of
# a prebuilt wheel. flash-attn 2 targets sm_80+ and ignores TORCH_CUDA_ARCH_LIST. Each nvcc job needs several
# GB of RAM, so MAX_JOBS bounds the parallelism.
# Build from the patched sdist (it bundles CUTLASS): setup.py forces -std=c++17, but torch 2.14 headers require C++20.
flash_attn_src="$(mktemp -d)"
python -m pip download --no-deps --no-binary=:all: --no-build-isolation --dest="$flash_attn_src" 'flash-attn==2.8.3'
tar -xzf "$flash_attn_src"/flash_attn-2.8.3.tar.gz -C "$flash_attn_src"
git -C "$flash_attn_src/flash_attn-2.8.3" apply "${script_dir}/../external/flash-attn.patch"
run flash-attn env FLASH_ATTENTION_FORCE_BUILD=TRUE FLASH_ATTN_CUDA_ARCHS="80;90;100;120" MAX_JOBS="${MAX_JOBS:-8}" \
    python -m pip wheel --no-deps --no-build-isolation --no-binary=:all: --wheel-dir="$WHEEL_DIR" \
    "$flash_attn_src/flash_attn-2.8.3" \
    --no-cache-dir

# Build flash-attn 3 (flash_attn_3 3.0.1) from upstream's hopper/ dir: it has no release tag or PyPI sdist, so pin a
# commit. It builds sm_90a kernels plus sm_80 kernels (also used on sm_86/sm_89) and ignores TORCH_CUDA_ARCH_LIST;
# there are no Blackwell kernels. It compiles against torch's stable ABI, so no C++20 patch is needed.
fa3_src="$(mktemp -d)/flash-attention"
git init -q "$fa3_src"
git -C "$fa3_src" fetch --depth 1 https://github.com/Dao-AILab/flash-attention.git 928cdea0aaa96ea99a366109cc64d4207a69b84d
git -C "$fa3_src" checkout -q FETCH_HEAD
git -C "$fa3_src" submodule update --init --depth 1 csrc/cutlass
run flash-attn-3 env MAX_JOBS="${MAX_JOBS:-8}" \
    python -m pip wheel --no-deps --no-build-isolation --wheel-dir="$WHEEL_DIR" \
    "$fa3_src/hopper" \
    --no-cache-dir

failed=0
for pid in "${!jobs[@]}"; do
    if wait "$pid"; then
        echo "Built ${jobs[$pid]}"
    else
        echo "FAILED ${jobs[$pid]}, see $logdir/${jobs[$pid]}.log; last lines:"
        tail -n 50 "$logdir/${jobs[$pid]}.log"
        failed=1
    fi
done
if [ $failed -ne 0 ]; then
    exit 1
fi

# Rename all wheels to match the expected file names
python ${script_dir}/modify_wheels.py "$WHEEL_DIR"
