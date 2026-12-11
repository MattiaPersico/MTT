#!/bin/sh
# Installer of one mtt_ArtificialVoiceTool engine (macOS / Linux).
#
#   sh avt_install.sh ENGINE DATA_DIR BACKEND_DIR
#
# ENGINE: kokoro | qwen3 | rvc | whisper | voxcpm2 | seedvc | openvoice. Everything goes under DATA_DIR, nothing
# touches the system Python:
#   DATA_DIR/uv/            uv (downloaded from astral.sh when not on the PATH)
#   DATA_DIR/python/        the Python builds uv downloads
#   DATA_DIR/cache/         uv's package cache (shared: torch is stored once)
#   DATA_DIR/hf/            Hugging Face models (HF_HOME)
#   DATA_DIR/envs/ENGINE/   the engine's virtual environment
#   DATA_DIR/applio/        Applio's source (rvc only)
# Success leaves DATA_DIR/envs/ENGINE/.avt_ok, which the Lua script reads.
# Models download on first use except OpenVoice and RVC base models, which download here.

set -u
# Package specs hold * and [ ]: no filename expansion anywhere.
set -f

ENGINE=${1:?engine}
DATA=${2:?data dir}
BACKEND=${3:?backend dir}

PY_VERSION=3.12
# Pinned so that an install made today and one made next month behave the same.
TORCH_PIN="torch==2.8.* torchaudio==2.8.*"
APPLIO_TAG=${AVT_APPLIO_TAG:-3.6.3}
SPACY_EN=https://github.com/explosion/spacy-models/releases/download/en_core_web_sm-3.8.0/en_core_web_sm-3.8.0-py3-none-any.whl

# REAPER started from the Finder passes a minimal PATH.
PATH="$DATA/uv:$DATA/uv/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
export PATH
export UV_CACHE_DIR="$DATA/cache/uv"
export UV_PYTHON_INSTALL_DIR="$DATA/python"
export UV_HTTP_TIMEOUT=300
export HF_HOME="$DATA/hf"

ENV_DIR="$DATA/envs/$ENGINE"
PY="$ENV_DIR/bin/python"

say() { printf '\n== %s\n' "$*"; }
fail() { printf '\nINSTALL FAILED: %s\n' "$*"; exit 1; }

case "$ENGINE" in
  seedvc)
    [ -f "$BACKEND/avt_seedvc_install.sh" ] || fail "Seed-VC installer is missing from $BACKEND"
    exec sh "$BACKEND/avt_seedvc_install.sh" "$DATA"
    ;;
  openvoice) PY_VERSION=3.10 ;;
  kokoro|qwen3|rvc|whisper|voxcpm2) ;;
  *) fail "unknown engine '$ENGINE'" ;;
esac

mkdir -p "$DATA/envs" "$DATA/cache" "$DATA/hf" || fail "cannot create $DATA"
rm -f "$ENV_DIR/.avt_ok"

# --- uv ---------------------------------------------------------------------
say "uv"
UV=""
for c in "$DATA/uv/uv" "$DATA/uv/bin/uv"; do
  [ -x "$c" ] && UV="$c" && break
done
[ -z "$UV" ] && command -v uv >/dev/null 2>&1 && UV=$(command -v uv)
if [ -z "$UV" ]; then
  echo "uv not found: downloading it into $DATA/uv"
  command -v curl >/dev/null 2>&1 || fail "curl is missing"
  curl -LsSf https://astral.sh/uv/install.sh | env UV_INSTALL_DIR="$DATA/uv" UV_NO_MODIFY_PATH=1 sh \
    || fail "uv download failed"
  for c in "$DATA/uv/uv" "$DATA/uv/bin/uv"; do
    [ -x "$c" ] && UV="$c" && break
  done
fi
[ -n "$UV" ] || fail "uv is not available"
"$UV" --version

# --- environment -------------------------------------------------------------
say "Python $PY_VERSION environment: $ENV_DIR"
# --seed puts pip in the environment: some packages (spacy model download,
# Applio helpers) call `python -m pip` themselves.
"$UV" venv --seed --allow-existing --python "$PY_VERSION" "$ENV_DIR" || fail "cannot create the environment"

pip_install() {
  # shellcheck disable=SC2068 # word splitting of the package list is wanted
  "$UV" pip install --python "$PY" $@ || fail "package installation failed: $*"
}

case "$ENGINE" in
  openvoice)
    say "OpenVoice V2 + WavMark"
    "$PY" "$BACKEND/avt_openvoice_setup.py" "$UV" || fail "OpenVoice setup failed"
    "$PY" "$BACKEND/avt_worker.py" --fetch openvoice || fail "OpenVoice asset download failed"
    ;;
  kokoro)
    say "Kokoro-82M (Apache-2.0)"
    # misaki[en] brings espeakng-loader: espeak-ng (Italian, Spanish, French...) without Homebrew.
    # transformers 5 came after kokoro 0.9.4: kept on the 4.x line it was made with.
    pip_install "$TORCH_PIN" "kokoro==0.9.4" "misaki[en]==0.9.4" "transformers<5" soundfile numpy
    # misaki's English G2P loads this spaCy model; installed here instead of at first use.
    pip_install "$SPACY_EN"
    ;;
  qwen3)
    say "Qwen3-TTS (Apache-2.0)"
    pip_install "$TORCH_PIN" "qwen-tts==0.1.1" soundfile hf_xet
    if ! command -v sox >/dev/null 2>&1; then
      echo "note: the 'sox' program is not installed (Homebrew: brew install sox)."
      echo "      qwen-tts lists it as a dependency; generation is expected to work without it."
    fi
    ;;
  voxcpm2)
    say "VoxCPM2 (Apache-2.0)"
    pip_install "$TORCH_PIN" "torchcodec==0.7.0" "voxcpm==2.0.3" "transformers<5" hf_xet
    ;;
  whisper)
    say "faster-whisper (MIT): transcription, multilingual"
    pip_install "faster-whisper==1.2.1"
    ;;
  rvc)
    say "Applio $APPLIO_TAG (RVC, MIT)"
    APPLIO_DIR="$DATA/applio/Applio-$APPLIO_TAG"
    if [ ! -f "$APPLIO_DIR/core.py" ]; then
      mkdir -p "$DATA/applio" || fail "cannot create $DATA/applio"
      TGZ="$DATA/applio/applio-$APPLIO_TAG.tar.gz"
      curl -LfsS -o "$TGZ" "https://github.com/IAHispano/Applio/archive/refs/tags/$APPLIO_TAG.tar.gz" \
        || fail "Applio download failed"
      tar -xzf "$TGZ" -C "$DATA/applio" || fail "cannot extract Applio"
      rm -f "$TGZ"
    fi
    [ -f "$APPLIO_DIR/core.py" ] || fail "Applio's core.py not found in $APPLIO_DIR"
    # Only the engine's requirements when the release splits them from the web UI's.
    REQ="$APPLIO_DIR/requirements-engine.txt"
    [ -f "$REQ" ] || REQ="$APPLIO_DIR/requirements.txt"
    if [ "$(uname)" = "Darwin" ]; then
      export PYTORCH_ENABLE_MPS_FALLBACK=1
      "$UV" pip install --python "$PY" -r "$REQ" || fail "Applio requirements failed"
    else
      "$UV" pip install --python "$PY" -r "$REQ" \
        --extra-index-url https://download.pytorch.org/whl/cu128 --index-strategy unsafe-best-match \
        || fail "Applio requirements failed"
    fi
    say "Applio base models (rmvpe, fcpe, contentvec)"
    (cd "$APPLIO_DIR" && "$PY" -c "from rvc.lib.tools.prerequisites_download import prequisites_download_pipeline as p; p(pretraineds_hifigan=False, models=True, exe=False)") \
      || fail "base model download failed"
    export AVT_APPLIO_DIR="$APPLIO_DIR"
    ;;
esac

# --- smoke test ---------------------------------------------------------------
say "check"
"$PY" "$BACKEND/avt_worker.py" --check "$ENGINE" || fail "engine check failed"

date > "$ENV_DIR/.avt_ok"
say "$ENGINE installed"
exit 0
