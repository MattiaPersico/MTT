#!/bin/sh
# Usage: sh avt_seedvc_install.sh DATA_DIR (native Apple Silicon; uv and git required).
# Use original or authorized source/reference recordings. Upstream code, model
# weights and dependencies have separate terms; commercial use is not guaranteed.
set -eu
[ "$#" -eq 1 ] && [ -n "$1" ] || { echo 'Usage: sh avt_seedvc_install.sh DATA_DIR' >&2; exit 2; }
[ "$(uname -s):$(uname -m)" = 'Darwin:arm64' ] || { echo 'Seed-VC requires native Apple Silicon on Mac' >&2; exit 1; }
backend=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
mkdir -p -- "$1"
data=$(CDPATH= cd -- "$1" && pwd)
venv="$data/envs/seedvc"
marker="$venv/.avt_ok"
rm -f -- "$marker"
PATH="$data/uv:$data/uv/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
export PATH
uv=$(command -v uv) || { echo 'Install uv or place it in DATA_DIR/uv' >&2; exit 1; }
command -v git >/dev/null || { echo 'Seed-VC requires Git (Xcode Command Line Tools)' >&2; exit 1; }
export UV_PYTHON_INSTALL_DIR="$data/seedvc/python" UV_CACHE_DIR="$data/seedvc/cache"
export UV_PYTHON_BIN_DIR="$data/seedvc/bin" UV_MANAGED_PYTHON=1 PYTHONNOUSERSITE=1
unset PYTHONPATH PYTHONHOME
"$uv" --no-config venv --allow-existing --python 3.10 "$venv"
"$venv/bin/python" "$backend/avt_seedvc.py" --install "$data" "$uv"
printf '%s\n' 'Seed-VC CLI/import/checkpoint/audio checks passed' > "$marker"
