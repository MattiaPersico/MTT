"""Install the OpenVoice converter in the current Python 3.10 venv.

Usage: python avt_openvoice_setup.py <uv executable> [--cuda]
Then run avt_worker.py --fetch openvoice and --check openvoice in the same venv.
The caller owns .avt_ok and must only write it after all three commands pass.
"""

import argparse
import hashlib
from pathlib import Path
import subprocess
import sys
import tempfile
import time
from urllib.error import HTTPError, URLError
from urllib.request import urlopen


OPENVOICE_REV = "74a1d147b17a8c3092dd5430504bd83ef6c7eb23"
OPENVOICE_CODE = f"https://codeload.github.com/myshell-ai/OpenVoice/tar.gz/{OPENVOICE_REV}"
TORCH_VERSION = "2.7.1"


def sha256(path):
    digest = hashlib.sha256()
    with open(path, "rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def download_verified(url, path, digest):
    for attempt in range(3):
        try:
            with urlopen(url, timeout=60) as source, open(path, "wb") as dest:
                for chunk in iter(lambda: source.read(1024 * 1024), b""):
                    dest.write(chunk)
            if sha256(path) != digest:
                raise RuntimeError(f"SHA-256 mismatch: {url}")
            return
        except (URLError, TimeoutError, ConnectionError) as error:
            if attempt == 2 or (isinstance(error, HTTPError) and error.code not in (429, 500, 502, 503, 504)):
                raise
            print(f"Retrying {url}: {error}", file=sys.stderr, flush=True)
            time.sleep(attempt + 1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("uv", help="path to the uv executable")
    parser.add_argument("--cuda", action="store_true", help="install CUDA 12.8 (Blackwell / sm_120)")
    args = parser.parse_args()
    if sys.version_info[:2] != (3, 10) or sys.prefix == sys.base_prefix:
        parser.error("run with the dedicated OpenVoice Python 3.10 virtual environment")
    if args.cuda and sys.platform not in ("win32", "linux"):
        parser.error("CUDA wheels are supported only on Windows and Linux")

    uv = [args.uv, "pip", "install", "--python", sys.executable]
    if args.cuda:
        torch = [f"torch=={TORCH_VERSION}+cu128", "--index-url", "https://download.pytorch.org/whl/cu128"]
    elif sys.platform == "darwin":
        torch = [f"torch=={TORCH_VERSION}"]
    else:
        torch = [f"torch=={TORCH_VERSION}+cpu", "--index-url", "https://download.pytorch.org/whl/cpu"]
    subprocess.run([*uv, *torch], check=True)
    subprocess.run([*uv, "numpy==1.26.4", "scipy==1.13.1", "librosa==0.10.2.post1",
                    "soundfile==0.12.1", "numba==0.60.0", "wavmark==0.0.3",
                    "huggingface-hub==0.30.2", "eng-to-ipa==0.0.2", "inflect==7.0.0",
                    "unidecode==1.3.7", "pypinyin==0.50.0", "cn2an==0.5.22", "jieba==0.42.1"],
                   check=True)
    # Upstream's package metadata also requires its demo, transcription and TTS stack.
    with tempfile.TemporaryDirectory(prefix="avt-openvoice-") as temp:
        archive = Path(temp) / f"OpenVoice-{OPENVOICE_REV}.tar.gz"
        download_verified(OPENVOICE_CODE, archive,
                          "a0bc7e5b2968ab7f8898d237b2b36f7de46710cbc3901f97dff29781eeae8abd")
        subprocess.run([*uv, "--no-deps", "--reinstall", str(archive)], check=True)


if __name__ == "__main__":
    main()
