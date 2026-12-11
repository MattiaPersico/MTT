#!/usr/bin/env python3
"""Seed-VC v1 speech VC: source performance -> authorized reference identity."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile


REPO = "https://github.com/Plachtaa/seed-vc.git"
REV = "51383efd921027683c89e5348211d93ff12ac2a8"
# Windows x64 CPython 3.10 wheels, from PyTorch's official CUDA 12.8 index
# (Blackwell/sm_120). Mac stays on the separately tested dependency pin.
# Direct, hashed references keep the rest of the resolver on PyPI.
CUDA_WHEELS = {
    "torch": "5174f02de8ca14df87c8e333c4c39cf3ce93a323c9d470d690301d110a053b3c",
    "torchaudio": "b1e56a999a06a5deaebfb991dc676aaa60d98139907d99badbc6dca6456637ee",
}
DEPS = (
    "numpy==1.26.4", "scipy==1.13.1", "librosa==0.10.2", "soundfile==0.13.1",
    "huggingface-hub==0.28.1", "transformers==4.46.3", "munch==4.0.0",
    "einops==0.8.0", "descript-audio-codec==1.0.0", "matplotlib==3.10.1",
    "pyyaml==6.0.2",
)
# The pinned CLI has no --device. Constrain its CUDA -> MPS -> CPU detection
# in this child, including a Windows auto probe; never modify upstream files.
DEVICE_BOOTSTRAP = """
import runpy, sys, torch
requested = sys.argv.pop(1)
script = sys.argv.pop(1)
if requested in ('auto', 'cuda'):
    try:
        if not torch.cuda.is_available():
            raise RuntimeError('CUDA is unavailable')
        # is_available() alone can succeed even on an unsupported SM.
        torch.ones(1, device='cuda').add_(1).item()
    except RuntimeError as exc:
        if requested == 'cuda':
            raise SystemExit(f'Seed-VC: CUDA requested but not usable: {exc}') from exc
        print(f'Seed-VC: CUDA not usable, falling back to CPU: {exc}', file=sys.stderr, flush=True)
        requested = 'cpu'
    else:
        if requested == 'auto':
            print(f'Seed-VC: using CUDA ({torch.cuda.get_device_name()})', flush=True)
if requested == 'mps' and not torch.backends.mps.is_available():
    raise SystemExit('Seed-VC: MPS requested but unavailable')
if requested in ('cpu', 'mps'):
    torch.cuda.is_available = lambda: False
if requested == 'cpu':
    torch.backends.mps.is_available = lambda: False
runpy.run_path(script, run_name='__main__')
"""
# Check lazy imports on the non-F0 path too, without fetching model assets.
CHECK = """
import torch, torchaudio, soundfile, yaml, librosa
from modules.flow_matching import CFM
from modules.length_regulator import InterpolateRegulator
from modules.audio import mel_spectrogram
from modules.campplus.DTDNN import CAMPPlus
from modules.bigvgan.bigvgan import BigVGAN
from transformers import AutoFeatureExtractor, WhisperModel
from pathlib import Path
import sys
root = Path(sys.argv[1])
wave = str(root / 'output.wav')
# Same path-based dispatcher and arguments as upstream, including on Windows.
torchaudio.save(wave, torch.zeros((1, 16)), 22050)
assert soundfile.info(wave).frames == 16
from modules.commons import load_checkpoint
net = torch.nn.Linear(1, 1)
weights = root / 'checkpoint.pt'
torch.save({'net': {'test': net.state_dict()}}, weights)
load_checkpoint({'test': net}, None, weights)
"""


def data_dir():
    # sys.executable retains the venv path (resolve() would follow its symlink).
    return Path(os.path.abspath(sys.executable)).parents[2].parent


def runtime(data):
    root = data / "seedvc"
    env = os.environ.copy()
    for name in ("PYTHONPATH", "PYTHONHOME"):
        env.pop(name, None)
    env.setdefault("PYTORCH_ENABLE_MPS_FALLBACK", "1")
    env.update(PYTHONNOUSERSITE="1", PYTHONDONTWRITEBYTECODE="1",
               HF_HOME=str(root / "hf"), HF_HUB_CACHE=str(root / "hf" / "hub"),
               MPLCONFIGDIR=str(root / "matplotlib"), NUMBA_CACHE_DIR=str(root / "numba"))
    return root / REV, env


def dependencies(windows):
    if not windows:
        return ("torch==2.5.1", "torchaudio==2.5.1", *DEPS)
    wheels = tuple(
        f"{name} @ https://download-r2.pytorch.org/whl/cu128/"
        f"{name}-2.7.1%2Bcu128-cp310-cp310-win_amd64.whl#sha256={digest}"
        for name, digest in CUDA_WHEELS.items()
    )
    return (*wheels, *DEPS)


def install(data, uv):
    repo, env = runtime(data)
    repo.mkdir(parents=True, exist_ok=True)
    git = ("git", "-C", str(repo))
    if not (repo / ".git").is_dir():
        if any(repo.iterdir()):
            raise ValueError(f"refusing to initialize a nonempty directory: {repo}")
        subprocess.run((*git, "init"), check=True)
    head = subprocess.run((*git, "rev-parse", "--verify", "HEAD"), text=True,
                          capture_output=True, check=False)
    if head.stdout.strip() != REV:
        subprocess.run((*git, "fetch", "--depth", "1", REPO, REV), check=True)
        subprocess.run((*git, "checkout", "--detach", REV), check=True)
    subprocess.run((*git, "diff", "--quiet", "HEAD", "--"), check=True)

    # Resolve the whole inference set together rather than letting a later
    # install move the explicitly pinned torch pair.
    subprocess.run((uv, "--no-config", "pip", "install", "--python", sys.executable,
                    "--exact", "--default-index", "https://pypi.org/simple", "-r", "-"),
                   input="\n".join(dependencies(sys.platform == "win32")) + "\n", text=True, check=True)
    subprocess.run((uv, "--no-config", "pip", "check", "--python", sys.executable), check=True)
    subprocess.run((*cli_command("auto"), "--help"), cwd=repo, env=env, check=True)
    with tempfile.TemporaryDirectory(prefix="check-", dir=repo.parent) as tmp:
        subprocess.run((sys.executable, "-c", CHECK, tmp), cwd=repo, env=env, check=True)


def cli_command(device):
    if device == "auto" and sys.platform != "win32":
        return (sys.executable, "inference.py")
    return (sys.executable, "-c", DEVICE_BOOTSTRAP, device, "inference.py")


def wav_info(path, sf):
    info = sf.info(str(path))
    if info.format not in {"WAV", "WAVEX", "RF64"} or min(info.frames, info.channels, info.samplerate) <= 0:
        raise ValueError(f"expected a nonempty WAV: {path}")
    return info


def convert(source, anchor, out, device, repo, env):
    import numpy as np
    import soundfile as sf

    if not (repo / "inference.py").is_file():
        raise ValueError(f"pinned Seed-VC CLI not installed: {repo}")
    for path in (source, anchor):
        if out == path or (out.exists() and out.samefile(path)):
            raise ValueError("output must not overwrite an input WAV")
        wav_info(path, sf)

    # Stable basenames avoid upstream's first-dot truncation, long names and
    # filename clashes. Temp storage at the destination also permits os.replace.
    with tempfile.TemporaryDirectory(prefix=".avt_seedvc-", dir=out.parent) as tmp:
        work = Path(tmp)
        staged_source, staged_anchor = work / "source.wav", work / "anchor.wav"
        shutil.copyfile(source, staged_source)
        shutil.copyfile(anchor, staged_anchor)
        results = work / "results"
        subprocess.run((*cli_command(device), "--source", str(staged_source), "--target", str(staged_anchor),
                        "--output", str(results), "--diffusion-steps", "30",
                        "--length-adjust", "1.0", "--inference-cfg-rate", "0.7",
                        "--f0-condition", "False", "--auto-f0-adjust", "False",
                        "--semi-tone-shift", "0", "--fp16", "False"),
                       cwd=repo, env=env, check=True)
        expected = results / "vc_source_anchor_1.0_30_0.7.wav"
        if not expected.is_file() or set(results.glob("*.wav")) != {expected}:
            raise ValueError("Seed-VC did not produce exactly the expected WAV")
        info = wav_info(expected, sf)
        if info.channels != 1 or info.samplerate != 22050:
            raise ValueError("expected Seed-VC v1 output to be mono at 22050 Hz")
        normalized = work / "publish.wav"
        frames = 0
        with sf.SoundFile(str(normalized), "w", info.samplerate, 1, format="WAV", subtype="PCM_16") as dst:
            for block in sf.blocks(str(expected), blocksize=65536, dtype="float32"):
                if not np.isfinite(block).all():
                    raise ValueError("Seed-VC output contains non-finite samples")
                dst.write(np.clip(block, -1.0, 1.0))
                frames += len(block)
        if frames != info.frames or wav_info(normalized, sf).frames != frames:
            raise ValueError("incomplete Seed-VC WAV")
        os.replace(normalized, out)


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "--install":
        install(Path(sys.argv[2]).resolve(), sys.argv[3])
        return
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("source_wav", "anchor_wav", "out_wav"):
        parser.add_argument(name, type=Path)
    parser.add_argument("device", choices=("auto", "cpu", "cuda", "mps"))
    args = parser.parse_args()
    repo, env = runtime(data_dir())
    convert(args.source_wav.resolve(), args.anchor_wav.resolve(),
            args.out_wav.absolute(), args.device, repo, env)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as exc:
        # Do not echo the entire Python bootstrap on failure.
        sys.exit(f"Seed-VC: command failed (exit {exc.returncode}): {exc.cmd[0]}; see output above")
    except (OSError, ValueError, RuntimeError, ImportError) as exc:
        sys.exit(f"Seed-VC: {exc}")
