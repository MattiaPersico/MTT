#!/usr/bin/env python3
"""Backend worker of mtt_ArtificialVoiceTool (REAPER script).

Runs one job file written by the Lua script, inside the virtual environment of
the job's engine (each engine has its own, see avt_install.sh):

    python avt_worker.py JOB.json          run the job's tasks
    python avt_worker.py --check ENGINE    import the engine (installer smoke test)
    python avt_worker.py --fetch ENGINE    prefetch pinned weights (voxcpm2, openvoice)

JOB.json:
    {
      "engine": "kokoro" | "qwen3" | "rvc" | "whisper" | "voxcpm2" | "seedvc" | "openvoice" | "train",
      "device": "auto" | "cpu",
      "status_path": "...",   # "<done> <total> <message>", rewritten per step
      "results_path": "...",  # one line per task: "ok<TAB>path" or "err<TAB>message"
      "applio_dir": "...",    # rvc only
      "pause_path": "...",    # optional: when this file appears, stop after the task in progress
      "tasks": [ {...}, ... ]
    }

Pausing: the worker checks pause_path before each task. When it is there, the
worker renames it to pause_path + "d" ("paused"), writes "todo" for the tasks
not done and exits 75. A later step of the same job (e.g. RVC after TTS) then
finishes the tasks whose input exists, writes "todo" for the others and exits 75
too, so a paused job ends with every started line complete. Each output file is
written whole (through a ".part" file): a file there is a finished one.

Task fields per engine (all paths absolute, "out" is always a WAV file):
    kokoro: text, voice, lang (Kokoro lang code, default the voice's first letter), speed
    qwen3:  text, mode (preset | design | clone), size (0.6B | 1.7B), language,
            speaker (preset), instruct (preset style / design description),
            ref_audio + ref_text (clone; without ref_text only the timbre is used)
    voxcpm2: mode=kit_vox, text, instruct, anchor, vocal, optional max_s;
             also accepts kit_guide tasks (see seedvc)
    seedvc: mode=kit_guide, in (source), anchor (target)
    openvoice: in (performance), ref_audio (target speech: one WAV path, or a list
            of them whose embeddings are averaged), optional src_ref (clean source speech),
            tau (optional, default 0.3)
    rvc:    in, pth, index (may be ""), pitch, f0_method, index_rate, protect,
            volume_envelope
    whisper: in, language ("" = detect), model (tiny ... large-v3, turbo);
            "out" is a UTF-8 text file with the transcript

A "train" job has no tasks: it trains one RVC voice with Applio's training
scripts (preprocess, extract, train, index) and writes two result lines, the
final model (.pth) and its index (.index):
    {"engine": "train", "applio_dir", "model_name", "dataset_dir", "sample_rate",
     "epochs", "save_every", "batch_size", "f0_method", "cpu_cores", "pretrained",
     "status_path", "results_path"}
The status file then counts epochs: "<epoch> <epochs> <phase>".

Everything a person may need to read when something fails goes to stderr: the
Lua script runs this with stderr appended to the job's log.
"""

import glob
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import traceback

SAMPLE_RATE_KOKORO = 24000
VOXCPM2_VERSION = "2.0.3"
VOXCPM2_REPO = "openbmb/VoxCPM2"
VOXCPM2_REVISION = "7936080b41163874f38610f46f438e2c0757f9fd"


def log(*args):
    print(*args, file=sys.stderr, flush=True)


def write_atomic(path, text):
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(text)
    os.replace(tmp, path)


def one_line(text):
    return " ".join(str(text).split())[:400]


def local_snapshot(repo_id):
    """The folder of a complete local copy of a Hugging Face model, or None."""
    try:
        from huggingface_hub import snapshot_download
        path = snapshot_download(repo_id, local_files_only=True)
    except Exception:
        return None
    if not (path and os.path.isfile(os.path.join(path, "config.json"))):
        return None
    if not glob.glob(os.path.join(glob.escape(path), "*.safetensors")):
        return None  # only part of it was fetched
    st = os.path.join(path, "speech_tokenizer")
    if os.path.isdir(st) and not glob.glob(os.path.join(glob.escape(st), "*.safetensors")):
        return None
    return path


class DownloadWatch:
    """While a model loads: reports how much has been downloaded so far, so a
    first use shows progress instead of a long silence. Counted: the Hugging
    Face cache folders whose name starts with `prefix`, plus hf_xet's chunk
    cache (Xet downloads land there first, then become the model's files),
    growth over the smallest size seen (a stale partial file may be dropped)."""

    def __init__(self, prefix, say, label, device):
        self.prefix, self.say, self.label, self.device = prefix, say, label, device
        self.stop = threading.Event()

    def size(self):
        home = os.environ.get("HF_HOME") or os.path.join(os.path.expanduser("~"), ".cache", "huggingface")
        hub = os.environ.get("HF_HUB_CACHE") or os.path.join(home, "hub")
        dirs = glob.glob(os.path.join(glob.escape(hub), self.prefix + "*"))
        dirs.append(os.environ.get("HF_XET_CACHE") or os.path.join(home, "xet"))
        total = 0
        for d in dirs:
            for root, _, files in os.walk(d):
                for f in files:
                    try:
                        total += os.lstat(os.path.join(root, f)).st_size
                    except OSError:
                        pass
        return total

    def run(self):
        base = last = self.size()
        t0 = grew = time.time()
        while not self.stop.wait(2):
            now = self.size()
            if now < base:
                base, t0 = now, time.time()
            if now > last:
                grew = time.time()
            last = now
            mb = (now - base) / 1048576
            quiet = time.time() - grew
            if mb > 0 and quiet < 30:
                rate = mb / max(1e-6, time.time() - t0)
                self.say("downloading %s: %.0f MB so far (%.1f MB/s), then loading on %s"
                         % (self.label, mb, rate, self.device))
            elif quiet >= 30:
                # Loading into memory, or a download that stopped: say both.
                self.say("loading %s on %s, or its download is stuck (no new data for %d s%s)"
                         % (self.label, self.device, quiet, (", %.0f MB came" % mb) if mb > 0 else ""))

    def __enter__(self):
        if self.say:
            threading.Thread(target=self.run, daemon=True).start()
        return self

    def __exit__(self, *exc):
        self.stop.set()
        return False


def pick_device(pref):
    """'cpu', or the best accelerator torch offers ('cuda', 'mps', else 'cpu')."""
    if pref == "cpu":
        return "cpu"
    import torch
    if torch.cuda.is_available():
        return "cuda"
    mps = getattr(torch.backends, "mps", None)
    if mps is not None and mps.is_available():
        return "mps"
    return "cpu"


def call_with_known_kwargs(fn, **kwargs):
    """Calls fn with the kwargs its signature takes (all of them when it takes **kwargs).
    The engines' APIs move between versions; an unknown optional argument is dropped
    instead of failing the whole job."""
    import inspect
    try:
        sig = inspect.signature(fn)
    except (TypeError, ValueError):
        return fn(**kwargs)
    params = sig.parameters
    if any(p.kind == p.VAR_KEYWORD for p in params.values()):
        return fn(**kwargs)
    dropped = [k for k in kwargs if k not in params]
    if dropped:
        log("note: %s does not take %s" % (getattr(fn, "__name__", "call"), ", ".join(dropped)))
    return fn(**{k: v for k, v in kwargs.items() if k in params})


def write_wav(path, audio, sr):
    import numpy as np
    import soundfile as sf
    a = np.asarray(audio, dtype=np.float32).reshape(-1)
    if a.size == 0:
        raise RuntimeError("the engine returned no audio")
    sf.write(path, a, int(sr), subtype="FLOAT")


def to_numpy(x):
    if hasattr(x, "detach"):
        # .float(): numpy has no bfloat16 (the models run in it on CUDA).
        x = x.detach().float().cpu().numpy()
    import numpy as np
    return np.asarray(x, dtype=np.float32).reshape(-1)


# ---------------------------------------------------------------------------
# Engines: each loads its model(s) once and runs task after task.
# ---------------------------------------------------------------------------

class Kokoro:
    """Kokoro-82M (hexgrad, Apache-2.0). 24 kHz mono."""

    def __init__(self, job):
        from kokoro import KPipeline
        self.KPipeline = KPipeline
        # 82M parameters: the CPU is fast enough and has no MPS fallbacks to hit;
        # CUDA when there is one and the settings allow it.
        self.device = pick_device(job.get("device", "auto"))
        if self.device == "mps":
            self.device = "cpu"
        self.pipelines = {}

    def pipeline(self, lang):
        if lang not in self.pipelines:
            self.pipelines[lang] = call_with_known_kwargs(
                self.KPipeline, lang_code=lang, repo_id="hexgrad/Kokoro-82M", device=self.device)
        return self.pipelines[lang]

    def run(self, t):
        import numpy as np
        voice = t["voice"]
        lang = t.get("lang") or voice[0]
        pipe = self.pipeline(lang)
        chunks = []
        # Blank lines split the text into paragraphs; a short pause joins them.
        pause = np.zeros(int(SAMPLE_RATE_KOKORO * 0.25), dtype=np.float32)
        for res in pipe(t["text"], voice=voice, speed=float(t.get("speed", 1.0)), split_pattern=r"\n\s*\n"):
            audio = getattr(res, "audio", None)
            if audio is None:
                audio = res[2]
            if audio is None:
                continue
            if chunks:
                chunks.append(pause)
            chunks.append(to_numpy(audio))
        if not chunks:
            raise RuntimeError("Kokoro produced no audio (empty text, or a voice/language mismatch)")
        write_wav(t["out"], np.concatenate(chunks), SAMPLE_RATE_KOKORO)


class Qwen3:
    """Qwen3-TTS (Alibaba Qwen, Apache-2.0): preset speakers, voice design, cloning."""

    MODELS = {
        "preset": "Qwen/Qwen3-TTS-12Hz-{size}-CustomVoice",
        "design": "Qwen/Qwen3-TTS-12Hz-1.7B-VoiceDesign",  # only released at 1.7B
        "clone": "Qwen/Qwen3-TTS-12Hz-{size}-Base",
    }

    def __init__(self, job):
        import torch
        from qwen_tts import Qwen3TTSModel
        self.cls = Qwen3TTSModel
        self.device = pick_device(job.get("device", "auto"))
        # bfloat16 on CUDA; float32 elsewhere (MPS cloning is unreliable in half precision).
        self.dtype = torch.bfloat16 if self.device == "cuda" else torch.float32
        self.models = {}

    def model(self, model_id):
        if model_id not in self.models:
            # One model in memory at a time: the 1.7B ones are large.
            self.models.clear()
            log("loading %s on %s" % (model_id, self.device))
            say = getattr(self, "on_status", None)
            short = model_id.split("/")[-1]
            if say:
                say("loading %s on %s" % (short, self.device))
            device_map = "cuda:0" if self.device == "cuda" else self.device
            # A model already downloaded loads from its folder: given the repo
            # name, qwen-tts asks Hugging Face again on every load (for its
            # speech tokenizer), which hangs where the engine's session reaches
            # the network badly (a PC's SYSTEM service).
            source = local_snapshot(model_id) or model_id
            log("loading from %s" % ("the local copy" if source != model_id else "Hugging Face"))
            with DownloadWatch("models--Qwen--Qwen3-TTS", say, short, self.device):
                self.models[model_id] = self.cls.from_pretrained(source, device_map=device_map, dtype=self.dtype)
        return self.models[model_id]

    @staticmethod
    def limit(text, max_s=None):
        """Generation kwargs capping the audio to what the text can need: the model
        sometimes does not stop and runs to its default of 2048 tokens (about
        170 s of audio, many minutes on a Mac), and the line cannot be paused
        meanwhile. About 1 s per word plus 4 s, at least 8 s; 12.5 tokens a second."""
        secs = max(8.0, len(text.split()) * 1.0 + 4.0)
        if max_s:
            secs = min(secs, float(max_s))
        return {"max_new_tokens": int(min(secs, 90.0) * 12.5) + 8}

    @staticmethod
    def language(model, wanted):
        """The model's own spelling of the language (its list is case-sensitive)."""
        wanted = (wanted or "Auto").strip()
        get = getattr(model, "get_supported_languages", None)
        if get is None:
            return wanted
        try:
            langs = list(get())
        except Exception:
            return wanted
        for name in langs:
            if str(name).lower() == wanted.lower():
                return name
        return wanted

    # --- Generation, one task or a batch of them ------------------------------
    # The model makes speech a step at a time, so one line leaves much of a GPU
    # idle: tasks that share a model and its conditioning (the same reference,
    # speaker or description) are generated together, `batch_size()` at a time
    # (run_job groups them by `batch_key`). A batch shares one max_new_tokens
    # (the largest of its lines'); each line is still checked against its own.

    def batch_size(self):
        if self.device == "cuda":
            return 8
        if self.device == "mps":
            return 4
        return 1

    @staticmethod
    def batch_key(t):
        mode = t.get("mode", "preset")
        lang = t.get("language") or "Auto"
        if mode == "kit_pick":
            return None
        if mode == "kit_cand":
            return ("kit_cand", t["instruct"], t["text"], lang)
        if mode == "kit_line":
            return ("kit_line", t["ref_audio"], t["ref_text"], lang, t.get("size", "1.7B"))
        if mode == "clone":
            return ("clone", t.get("ref_audio") or "", (t.get("ref_text") or "").strip(), lang, t.get("size", "1.7B"))
        if mode == "design":
            return ("design", (t.get("instruct") or "").strip(), lang)
        return ("preset", t.get("speaker") or "Vivian", (t.get("instruct") or "").strip(), lang, t.get("size", "1.7B"))

    def clone_prompt(self, m, ref, ref_text):
        """The reference's voice-clone prompt, made once per reference and model (ICL with
        its transcript; timbre only without one)."""
        key = (id(m), ref, os.path.getmtime(ref), ref_text)
        cache = self.__dict__.setdefault("prompt_cache", {})
        if key not in cache:
            if len(cache) > 32:
                cache.clear()
            if ref_text:
                cache[key] = m.create_voice_clone_prompt(ref_audio=ref, ref_text=ref_text)
            else:
                cache[key] = m.create_voice_clone_prompt(ref_audio=ref, x_vector_only_mode=True)
        return cache[key]

    def run(self, t):
        if t.get("mode") == "kit_pick":
            return self.kit_pick(t)
        err = self.run_batch([t])[0]
        if err:
            raise RuntimeError(err)

    def run_batch(self, tasks):
        """Generates the tasks (same batch_key) in one call. Returns an error
        message (or None) per task; each output written to its task's "out"."""
        t0 = tasks[0]
        mode = t0.get("mode", "preset")
        say = getattr(self, "on_status", None)
        texts = [t["text"] for t in tasks]
        kit_line = mode == "kit_line"
        caps = [self.limit(t["text"], t.get("max_s") if kit_line else None)["max_new_tokens"] for t in tasks]
        kw = {"max_new_tokens": max(caps)}
        if mode in ("kit_cand", "design"):
            m = self.model(self.MODELS["design"])
            instruct = (t0.get("instruct") or "").strip()
            if not instruct:
                raise RuntimeError("voice design needs a description of the voice")
            if say:
                say(("acting style \"%s\": candidate references" % t0.get("style", "")) if mode == "kit_cand"
                    else "generating")
            wavs, sr = m.generate_voice_design(text=texts, language=self.language(m, t0.get("language")),
                                               instruct=instruct, **kw)
        elif mode in ("kit_line", "clone"):
            m = self.kit_base(t0) if kit_line else self.model(self.MODELS["clone"].format(size=t0.get("size", "1.7B")))
            ref = t0.get("ref_audio") or ""
            if not os.path.isfile(ref):
                raise RuntimeError(("the style's reference is missing: %s" if kit_line else "reference clip not found: %s")
                                   % ref)
            if kit_line and not os.path.isfile(t0["anchor"]):
                raise RuntimeError("the voice's reference clip is missing: %s" % t0["anchor"])
            prompt = self.clone_prompt(m, ref, (t0.get("ref_text") or "").strip())
            if say:
                say("generating")
            wavs, sr = m.generate_voice_clone(text=texts, language=self.language(m, t0.get("language")),
                                              voice_clone_prompt=prompt, **kw)
        else:
            m = self.model(self.MODELS["preset"].format(size=t0.get("size", "1.7B")))
            if say:
                say("generating")
            extra = {"instruct": t0["instruct"].strip()} if (t0.get("instruct") or "").strip() else {}
            wavs, sr = m.generate_custom_voice(text=texts, language=self.language(m, t0.get("language")),
                                               speaker=t0.get("speaker") or "Vivian", **extra, **kw)
        wavs = list(wavs) if isinstance(wavs, (list, tuple)) else [wavs]
        if len(wavs) != len(tasks):
            raise RuntimeError("the model returned %d clips for %d lines" % (len(wavs), len(tasks)))
        errors = []
        for t, wav, cap in zip(tasks, wavs, caps):
            try:
                self.finish_one(t, to_numpy(wav), sr, (cap - 8) / 12.5)
                errors.append(None)
            except Exception as e:  # one bad line must not lose the others
                if os.path.exists(t["out"]):
                    os.remove(t["out"])
                errors.append(one_line("%s: %s" % (type(e).__name__, e)))
        return errors

    def finish_one(self, t, raw, sr, cap_s):
        mode = t.get("mode", "preset")
        if mode == "kit_cand":
            write_wav(t["out"], self.kit_clean(raw, sr), sr)
            return
        if mode != "kit_line":
            write_wav(t["out"], raw, sr)
            return
        if len(raw) / float(sr) >= 0.95 * cap_s:
            raise RuntimeError("the model did not stop (%.0f s for this line): dropped" % (len(raw) / float(sr)))
        write_wav(t["out"], self.kit_clean(raw, sr), sr)
        # Short reactions (grunts, gasps) are too short and too noisy for the
        # speaker embedding: only spoken lines are checked.
        if not t.get("vocal"):
            sim = self.kit_similarity(t, t["anchor"], t["out"])
            if sim < float(t.get("min_line", 0.55)):
                os.remove(t["out"])
                raise RuntimeError("timbre drifted from the voice (similarity %.2f): dropped" % sim)

    # --- Voice kit: the material for an RVC voice from one Qwen3-TTS voice -----
    # Three kinds of task, run in this order within a job:
    #   kit_cand  one candidate reference of an acting style: VoiceDesign with the
    #             voice's description plus the style (Qwen3's cloning takes no
    #             emotion instruction: the emotion comes from the reference);
    #   kit_pick  the style's reference: the candidate closest in timbre to the
    #             anchor (the voice chosen), by the Base model's speaker embedding;
    #             none close enough: the style's sample line cloned from the anchor;
    #   kit_line  a dataset line cloned from its style's reference, trimmed,
    #             normalized, and dropped when its timbre drifted from the anchor.

    def kit_base(self, t):
        return self.model(self.MODELS["clone"].format(size=t.get("size", "1.7B")))

    def kit_embedding(self, t, path):
        """Unit-length speaker embedding of a clip (cached by path and file time)."""
        import numpy as np
        import librosa
        key = (path, os.path.getmtime(path))
        cache = self.__dict__.setdefault("emb_cache", {})
        if key not in cache:
            wav, _ = librosa.load(path, sr=24000, mono=True)
            m = self.kit_base(t)
            e = to_numpy(m.model.extract_speaker_embedding(audio=wav.astype(np.float32), sr=24000))
            cache[key] = e / max(1e-9, float(np.linalg.norm(e)))
        return cache[key]

    def kit_similarity(self, t, a, b):
        import numpy as np
        return float(np.dot(self.kit_embedding(t, a), self.kit_embedding(t, b)))

    @staticmethod
    def kit_clean(audio, sr, trim=True):
        """Peak at -1 dBFS; optionally trim silence at both ends (40 dB under peak, 50 ms kept)."""
        import numpy as np
        a = np.asarray(audio, dtype=np.float32).reshape(-1)
        peak = float(np.max(np.abs(a))) if a.size else 0.0
        if peak < 1e-4:
            raise RuntimeError("silent output")
        if not trim:
            return a * (0.891 / peak)
        hop = max(1, sr // 100)
        frames = np.abs(a[: len(a) // hop * hop]).reshape(-1, hop).max(axis=1)
        loud = np.nonzero(frames > peak * 0.01)[0]
        pad = sr // 20
        start = max(0, loud[0] * hop - pad)
        end = min(len(a), (loud[-1] + 1) * hop + pad)
        a = a[start:end]
        return a * (0.891 / peak)

    def kit_pick(self, t):
        say = getattr(self, "on_status", None)
        if not os.path.isfile(t["anchor"]):
            raise RuntimeError("the voice's reference clip is missing: %s" % t["anchor"])
        m = self.kit_base(t)
        if say:
            say("acting style \"%s\": choosing the reference closest to the voice" % t.get("style", ""))
        best, best_sim = None, -1.0
        for c in t.get("cands") or []:
            if os.path.isfile(c):
                sim = self.kit_similarity(t, t["anchor"], c)
                log("style %s: %s similarity %.3f" % (t.get("style"), os.path.basename(c), sim))
                if sim > best_sim:
                    best, best_sim = c, sim
        if best and best_sim >= float(t.get("min_pick", 0.70)):
            shutil.copyfile(best, t["out"])
            log("style %s: reference %s (%.3f)" % (t.get("style"), os.path.basename(best), best_sim))
            return
        # No candidate kept the timbre: the style's sample line in the anchor's voice.
        log("style %s: no candidate close enough (best %.3f): cloned from the voice instead" % (t.get("style"), best_sim))
        wavs, sr = m.generate_voice_clone(text=t["text"], language=self.language(m, t.get("language")),
                                          voice_clone_prompt=self.clone_prompt(m, t["anchor"], t["anchor_text"]),
                                          **self.limit(t["text"]))
        audio = wavs[0] if isinstance(wavs, (list, tuple)) else wavs
        write_wav(t["out"], self.kit_clean(to_numpy(audio), sr), sr)


def voxcpm2_snapshot():
    from huggingface_hub import snapshot_download
    from huggingface_hub.errors import LocalEntryNotFoundError
    try:
        path = snapshot_download(VOXCPM2_REPO, revision=VOXCPM2_REVISION, local_files_only=True)
        if all(os.path.isfile(os.path.join(path, name)) for name in (
                "config.json", "tokenizer.json", "tokenizer_config.json", "audiovae.pth", "model.safetensors")):
            return path
    except LocalEntryNotFoundError:
        pass
    return snapshot_download(VOXCPM2_REPO, revision=VOXCPM2_REVISION)


def kit_audio_info(path, label):
    import soundfile as sf
    if not path or not os.path.isfile(path):
        raise RuntimeError("%s is missing: %s" % (label, path))
    info = sf.info(path)
    if info.frames <= 0 or info.samplerate <= 0:
        raise RuntimeError("%s is empty: %s" % (label, path))
    return info


def seedvc_paths(python, worker):
    # Do not resolve the python symlink: on POSIX it points outside the venv.
    envs = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(python))))
    root = os.path.join(envs, "seedvc")
    executable = os.path.join(root, "Scripts", "python.exe") if os.name == "nt" else os.path.join(root, "bin", "python")
    return executable, os.path.join(os.path.dirname(os.path.abspath(worker)), "avt_seedvc.py"), os.path.join(root, ".avt_ok")


def seedvc_ready(paths):
    return all(os.path.isfile(path) for path in paths)


class SeedVC:
    def __init__(self, job):
        self.pref = job.get("device", "auto")

    def run(self, t):
        if t.get("mode") != "kit_guide":
            raise ValueError("Seed-VC requires a kit_guide task")
        paths = seedvc_paths(sys.executable, __file__)
        if not seedvc_ready(paths):
            raise RuntimeError("Seed-VC is not installed (missing adapter or ready environment); install Seed-VC first")
        python, adapter, _ = paths
        source, anchor = t.get("in"), t.get("anchor")
        kit_audio_info(source, "guide source")
        kit_audio_info(anchor, "voice anchor")
        # Let the adapter's own PyTorch choose its device, not the caller's environment.
        signal.signal(signal.SIGTERM, _on_term)
        out = os.path.abspath(t["out"])
        run_step([python, adapter, os.path.abspath(source), os.path.abspath(anchor),
                  out, self.pref], os.path.dirname(adapter))
        kit_audio_info(out, "Seed-VC output")


class VoxCPM2:
    def __init__(self, job):
        self.device = pick_device(job.get("device", "auto"))
        self.model = None
        self.guide = SeedVC(job)

    def run(self, t):
        import math
        import numpy as np
        mode = t.get("mode")
        if mode == "kit_guide":
            return self.guide.run(t)
        if mode != "kit_vox":
            raise ValueError("VoxCPM2 requires a kit_vox or kit_guide task")
        anchor = t.get("anchor")
        kit_audio_info(anchor, "voice anchor")
        text, instruct = t["text"].strip(), t["instruct"].strip()
        if not text or not instruct:
            raise ValueError("VoxCPM2 requires both text and an acting instruction")
        spoken = not t.get("vocal", False)  # starred script lines are short reactions, not spoken dialogue
        min_len = 2 if spoken else 0
        seconds = max(8.0, len(text.split()) + 4.0)
        if t.get("max_s") is not None:
            limit = float(t["max_s"])
            # Upstream accepts an EOS only at i > min_len. Leave one more patch
            # before the hard cap so a valid early stop is not rejected as truncated.
            minimum = (min_len + 3) / 6.25
            if not math.isfinite(limit) or limit < minimum:
                raise ValueError("VoxCPM2 duration limit must be at least %.2f seconds" % minimum)
            seconds = min(seconds, limit)
        max_len = int(min(seconds, 90.0) * 6.25)  # VoxCPM2 patches per second
        if self.model is None:
            from voxcpm import VoxCPM
            self.on_status("loading VoxCPM2 (downloads on first use)")
            self.model = VoxCPM.from_pretrained(voxcpm2_snapshot(), load_denoiser=False,
                                               optimize=False, device=self.device)
        # Upstream controllable cloning: keep the actual anchor, and prepend the
        # acting instruction to every utterance, including non-verbal reactions.
        # Do not let upstream's text-ratio cap stop short of the checked max_len.
        raw = to_numpy(self.model.generate(text="(%s)%s" % (instruct, text), reference_wav_path=anchor,
                                           min_len=min_len, max_len=max_len, retry_badcase=False,
                                           retry_badcase_ratio_threshold=max_len))
        sr = self.model.tts_model.sample_rate
        if not np.isfinite(raw).all():
            raise RuntimeError("VoxCPM2 returned non-finite audio")
        if len(raw) / float(sr) >= max_len / 6.25:
            raise RuntimeError("VoxCPM2 reached the duration limit (%.2f s): dropped" % (max_len / 6.25))
        write_wav(t["out"], Qwen3.kit_clean(raw, sr, trim=spoken), sr)


class Rvc:
    """RVC voice conversion through Applio's inference code (MIT)."""

    def __init__(self, job):
        applio = job["applio_dir"]
        # Applio resolves its models (rmvpe, contentvec) from its own folder.
        os.chdir(applio)
        sys.path.insert(0, applio)
        os.environ.setdefault("PYTORCH_ENABLE_MPS_FALLBACK", "1")
        if sys.platform == "darwin":
            # faiss (the voice index) and PyTorch each bring an OpenMP runtime on
            # macOS; two of them in one process crash (SIGSEGV in an OpenMP
            # thread, seen right after "Loading weights"). One thread for faiss's
            # OpenMP, and the duplicate runtime tolerated.
            os.environ.setdefault("KMP_DUPLICATE_LIB_OK", "TRUE")
            os.environ.setdefault("OMP_NUM_THREADS", "1")
        if job.get("device") == "cpu":
            os.environ["CUDA_VISIBLE_DEVICES"] = ""
        if sys.platform == "darwin":
            try:
                import faiss  # first, before torch loads its own OpenMP
                faiss.omp_set_num_threads(1)
            except Exception:
                pass
        from rvc.infer.infer import VoiceConverter
        self.vc = VoiceConverter()

    def run(self, t):
        src, out = t["in"], t["out"]
        if not os.path.isfile(src):
            raise RuntimeError("input audio not found (the step before failed?): %s" % src)
        if not os.path.isfile(t["pth"]):
            raise RuntimeError("voice model not found: %s" % t["pth"])
        if os.path.exists(out):
            os.remove(out)
        call_with_known_kwargs(
            self.vc.convert_audio,
            audio_input_path=src,
            audio_output_path=out,
            model_path=t["pth"],
            index_path=t.get("index") or "",
            pitch=int(t.get("pitch", 0)),
            f0_method=t.get("f0_method") or "rmvpe",
            index_rate=float(t.get("index_rate", 0.5)),
            volume_envelope=float(t.get("volume_envelope", 1.0)),
            protect=float(t.get("protect", 0.33)),
            export_format="WAV",
            embedder_model="contentvec",
        )
        # Applio reports some failures on the console and returns normally.
        if not os.path.isfile(out) or os.path.getsize(out) < 100:
            raise RuntimeError("Applio wrote no output (see the log above)")


class Whisper:
    """Transcription with faster-whisper (MIT; OpenAI Whisper weights, MIT). Multilingual."""

    def __init__(self, job):
        from faster_whisper import WhisperModel
        self.cls = WhisperModel
        # CTranslate2 has no Metal backend: CPU (int8) on a Mac, float16 on CUDA.
        dev = "cpu"
        if job.get("device") != "cpu":
            try:
                import ctranslate2
                if ctranslate2.get_cuda_device_count() > 0:
                    dev = "cuda"
            except Exception:
                pass
        self.device = dev
        self.models = {}

    def model(self, name):
        if name not in self.models:
            self.models.clear()
            log("loading Whisper %s on %s" % (name, self.device))
            self.models[name] = self.cls(name, device=self.device,
                                         compute_type="float16" if self.device == "cuda" else "int8")
        return self.models[name]

    def run(self, t):
        m = self.model(t.get("model") or "turbo")
        segments, info = m.transcribe(t["in"], language=(t.get("language") or None), beam_size=5,
                                      vad_filter=True)
        text = " ".join(seg.text.strip() for seg in segments).strip()
        log("language %s (%.2f): %s" % (info.language, info.language_probability, text[:200]))
        with open(t["out"], "w", encoding="utf-8") as f:
            f.write(text + "\n")


OPENVOICE_MODELS = "https://huggingface.co/myshell-ai/OpenVoiceV2/resolve/f36e7edfe1684461a8343844af60babc2efbb727"
WAVMARK_MODELS = "https://huggingface.co/M4869/WavMark/resolve/0ad3c7b74f641bddb61f6b85cdf2de0d93a5bfef"
WAVMARK_FILE = "step59000_snr39.99_pesq4.35_BERP_none0.30_mean1.81_std1.81.model.pkl"
OPENVOICE_ASSETS = {
    "converter/config.json": (OPENVOICE_MODELS, "9dfff60350b8c63f2c664efd92a61b2516efb22671466960f0e5dfebd881fa47"),
    "converter/checkpoint.pth": (OPENVOICE_MODELS, "9652c27e92b6b2a91632590ac9962ef7ae2b712e5c5b7f4c34ec55ee2b37ab9e"),
    WAVMARK_FILE: (WAVMARK_MODELS, "7a3d873d115c2c644685fb4cf109bdb299718296b88c871d3cf1c8e4cbc13144"),
}


def openvoice_assets(fetch=False):
    from pathlib import Path
    from tempfile import NamedTemporaryFile
    from avt_openvoice_setup import download_verified, sha256

    root = Path(sys.prefix) / "openvoice-assets"
    for name, (base_url, digest) in OPENVOICE_ASSETS.items():
        path = root / name
        if path.is_file() and sha256(path) == digest:
            continue
        if not fetch:
            raise RuntimeError(f"Missing or corrupt OpenVoice asset: {path}; run --fetch openvoice")
        path.parent.mkdir(parents=True, exist_ok=True)
        with NamedTemporaryFile(dir=path.parent, suffix=".part", delete=False) as f:
            temp = Path(f.name)
        try:
            url = f"{base_url}/{name}"
            log(f"Fetching {url} -> {path}")
            download_verified(url, temp, digest)
            temp.replace(path)
        finally:
            temp.unlink(missing_ok=True)
    return root


class OpenVoice:
    def __init__(self, job):
        import torch
        import wavmark
        from openvoice.api import ToneColorConverter
        from unittest.mock import patch

        assets = openvoice_assets()
        pref = job.get("device") or "auto"
        if pref not in ("auto", "cpu", "cuda"):
            raise ValueError(f"Unsupported OpenVoice device: {pref} (use auto, cpu or cuda)")
        if pref == "cuda" or (pref == "auto" and torch.version.cuda is not None):
            if not torch.cuda.is_available():
                raise RuntimeError("OpenVoice CUDA is unavailable; check the NVIDIA driver or request cpu")
            capability = torch.cuda.get_device_capability()
            if capability >= (12, 0) and "sm_120" not in torch.cuda.get_arch_list():
                raise RuntimeError("OpenVoice Blackwell requires a PyTorch build with sm_120; reinstall with --cuda")
            # Execute a kernel; CUDA availability alone does not establish wheel/GPU compatibility.
            (torch.ones(1, device="cuda") + 1).item()
            self.device = "cuda:0"
        else:
            self.device = "cpu"

        # Keep upstream watermarking enabled; redirect its default loader to the pinned local file.
        load_model = wavmark.load_model
        with patch.object(wavmark, "load_model", lambda: load_model(str(assets / WAVMARK_FILE))):
            self.converter = ToneColorConverter(str(assets / "converter/config.json"), device=self.device)
        self.converter.load_ckpt(str(assets / "converter/checkpoint.pth"))
        if self.converter.version != "v2" or self.converter.watermark_model is None:
            raise RuntimeError("OpenVoice V2 with WavMark was not initialized")
        self.audio = self.converter.hps.data
        self.embedding_shape = (1, self.converter.hps.model.gin_channels, 1)
        self.embeddings = {}

    @staticmethod
    def audio_info(path, label, reference=True):
        import numpy as np
        import soundfile as sf

        if not path or not os.path.isfile(path):
            raise ValueError(f"Missing {label} WAV: {path}")
        with sf.SoundFile(path) as wav:
            if wav.format not in ("WAV", "WAVEX", "RF64") or wav.samplerate <= 0:
                raise ValueError(f"Invalid {label} WAV: {path}")
            # Dedicated speech references keep the existing minimum; a grunt used as
            # its own source reference only needs to meet the converter's STFT minimum.
            if reference and wav.frames * 4 < wav.samplerate:
                raise ValueError(f"{label} WAV must be at least 0.25 seconds: {path}")
            has_signal = False
            frames = 0
            for block in wav.blocks(blocksize=65536, dtype="float32", always_2d=True):
                if not np.isfinite(block).all():
                    raise ValueError(f"Non-finite samples in {label} WAV: {path}")
                has_signal |= bool(np.any(block.mean(axis=1)))  # upstream mixes to mono
                frames += len(block)
            if not has_signal or frames != wav.frames:
                raise ValueError(f"Silent or incomplete {label} WAV: {path}")
            return frames, wav.samplerate

    def embedding(self, path, label, validated=False):
        import torch

        if isinstance(path, (list, tuple)):
            # A voice library reference: upstream extract_se accepts a list and
            # averages the per-file embeddings.
            paths = [os.path.normcase(os.path.realpath(p)) for p in path]
            if not paths:
                raise ValueError(f"No {label} WAVs")
            key = tuple((p, os.stat(p).st_size, os.stat(p).st_mtime_ns) for p in paths)
            cached = self.embeddings.get(tuple(paths))
            if cached is not None and cached[0] == key:
                return cached[1]
            if not validated:
                for p in paths:
                    self.audio_info(p, label)
            se = self.converter.extract_se(paths)
            if tuple(se.shape) != self.embedding_shape or not torch.isfinite(se).all().item():
                raise ValueError(f"Invalid {label} embedding: {paths}")
            self.embeddings[tuple(paths)] = (key, se)
            return se

        path = os.path.normcase(os.path.realpath(path))
        stat = os.stat(path)
        key = (stat.st_size, stat.st_mtime_ns, stat.st_ctime_ns, stat.st_ino)
        cached = self.embeddings.get(path)
        if cached is not None and cached[0] == key:
            return cached[1]
        if not validated:
            self.audio_info(path, label)
        se = self.converter.extract_se(path)
        if tuple(se.shape) != self.embedding_shape or not torch.isfinite(se).all().item():
            raise ValueError(f"Invalid {label} embedding: {path}")
        self.embeddings[path] = (key, se)
        return se

    def run(self, t):
        from math import ceil
        from tempfile import NamedTemporaryFile
        import numpy as np
        import soundfile as sf

        src, ref, out = t["in"], t["ref_audio"], t["out"]
        src_ref = t.get("src_ref") or src
        refs = ref if isinstance(ref, list) else [ref]
        if any(os.path.normcase(os.path.realpath(out)) == os.path.normcase(os.path.realpath(p))
               or (os.path.exists(out) and os.path.exists(p) and os.path.samefile(out, p))
               for p in [src, src_ref] + refs):
            raise ValueError("OpenVoice output must not overwrite an input WAV")
        frames, rate = self.audio_info(src, "performance", reference=False)
        model_rate, hop, fft = self.audio.sampling_rate, self.audio.hop_length, self.audio.filter_length
        # Match librosa's resampling length and OpenVoice's uncentered STFT. Reflect
        # padding requires more samples than one pad width (385 samples for V2).
        samples = ceil(frames * (model_rate / rate))
        pad = (fft - hop) // 2
        minimum = max(pad + 1, fft - 2 * pad)
        if samples < minimum:
            raise ValueError(f"Performance WAV is too short for OpenVoice: {samples} samples at "
                             f"{model_rate} Hz after resampling; need at least {minimum}: {src}")
        src_se = self.embedding(src_ref, "source reference", validated=src_ref == src)
        tgt_se = self.embedding(ref, "target reference")
        # tau scales the encoder's noise: low = faithful and stable, high = more variation, more artifacts.
        wave = np.asarray(self.converter.convert(src, src_se, tgt_se, tau=float(t.get("tau", 0.3))))
        expected = (1 + (samples + 2 * pad - fft) // hop) * hop
        if (wave.ndim != 1 or wave.size != expected
                or not np.isfinite(wave).all() or not np.any(wave)):
            raise RuntimeError("OpenVoice returned invalid or incomplete audio")
        with NamedTemporaryFile(dir=os.path.dirname(os.path.abspath(out)), suffix=".part", delete=False) as f:
            part = f.name
        try:
            sf.write(part, wave, self.audio.sampling_rate, format="WAV")
            info = sf.info(part)
            if info.frames != wave.size or info.channels != 1 or info.samplerate != self.audio.sampling_rate:
                raise RuntimeError("OpenVoice WAV was not written completely")
            os.replace(part, out)
        finally:
            if os.path.exists(part):
                os.unlink(part)


ENGINES = {"kokoro": Kokoro, "qwen3": Qwen3, "rvc": Rvc, "whisper": Whisper,
           "voxcpm2": VoxCPM2, "seedvc": SeedVC, "openvoice": OpenVoice}


# ---------------------------------------------------------------------------
# RVC training (Applio 3.6.3's scripts, called with the arguments its core.py
# passes them; core.py itself is not used because it gives no way to stop a
# training: here each step runs in its own process group, killed on SIGTERM).
# ---------------------------------------------------------------------------

_child = None
PAUSED_EXIT = 75  # the training stopped at a checkpoint on request; it continues later


def kill_child(child):
    """Stops a step and everything it started (Applio trains in child processes)."""
    if child is None or child.poll() is not None:
        return
    if os.name == "nt":
        subprocess.run(["taskkill", "/PID", str(child.pid), "/T", "/F"], capture_output=True)
    else:
        try:
            os.killpg(child.pid, signal.SIGTERM)
        except OSError:
            child.terminate()


def _on_term(signum, frame):
    # POSIX: the step's whole process group. (On Windows the remote server stops
    # the worker's process tree itself, with taskkill /T.)
    if _child is not None and _child.poll() is None and hasattr(os, "killpg"):
        try:
            os.killpg(_child.pid, signal.SIGTERM)
        except OSError:
            pass
    sys.exit(143)


def run_step(cmd, cwd, on_line=None):
    """Runs cmd, copying its output to stderr (the job log) line by line."""
    global _child
    log("$ " + " ".join(cmd))
    env = dict(os.environ, PYTHONUNBUFFERED="1", PYTHONIOENCODING="utf-8")
    kw = {} if os.name == "nt" else {"start_new_session": True}
    _child = subprocess.Popen(cmd, cwd=cwd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              text=True, encoding="utf-8", errors="replace", bufsize=1, **kw)
    tail = []
    for line in _child.stdout:
        sys.stderr.write(line)
        if line.strip():
            tail = (tail + [line.strip()])[-3:]
        if on_line:
            on_line(line)
    code = _child.wait()
    _child = None
    if code != 0:
        # The step's last words go into the message the script shows.
        raise RuntimeError("%s failed (exit %d): %s" % (os.path.basename(cmd[1]), code, " | ".join(tail)))
    return tail


PRETRAINED_URL = "https://huggingface.co/IAHispano/Applio/resolve/main/Resources/pretrained_v2/"


def download(url, dest, say, attempts=6):
    """Downloads url to dest (through dest.part), reporting MB done. A dropped
    connection (Hugging Face's CDN resets some) is retried, resuming where it
    stopped (HTTP Range), up to `attempts` times with a growing pause."""
    import urllib.request
    import urllib.error
    part = dest + ".part"
    log("downloading %s" % url)
    total = 0
    for attempt in range(1, attempts + 1):
        have = os.path.getsize(part) if os.path.exists(part) else 0
        req = urllib.request.Request(url, headers={"User-Agent": "mtt_ArtificialVoiceTool"})
        if have:
            req.add_header("Range", "bytes=%d-" % have)
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                if have and r.status != 206:  # the server ignored the range: start over
                    have = 0
                size = int(r.headers.get("Content-Length") or 0)
                total = have + size if size else 0
                done, last = have, 0.0
                with open(part, "ab" if have else "wb") as f:
                    while True:
                        block = r.read(1 << 20)
                        if not block:
                            break
                        f.write(block)
                        done += len(block)
                        if time.time() - last > 1:
                            last = time.time()
                            say("downloading %s: %d of %d MB" % (os.path.basename(dest), done >> 20, total >> 20))
            if total and done != total:
                raise IOError("incomplete (%d of %d bytes)" % (done, total))
            os.replace(part, dest)
            return
        except (urllib.error.URLError, OSError, IOError) as e:
            if isinstance(e, urllib.error.HTTPError) and e.code == 416 and have:
                os.remove(part)  # the part was complete or bad: from scratch
            if attempt == attempts:
                raise RuntimeError("download of %s failed after %d attempts: %s" % (os.path.basename(dest), attempts, e))
            wait = 5 * attempt
            log("download of %s interrupted (%s): retrying in %d s" % (os.path.basename(dest), e, wait))
            say("download of %s interrupted, retrying in %d s (%d of %d)" % (os.path.basename(dest), wait, attempt + 1,
                                                                             attempts))
            time.sleep(wait)


EPOCH_RE = re.compile(r"\| epoch=(\d+) \|")


# Applio's training reads assets/config.json, which only its app writes (from
# config_template.json) on first launch: without it, every model export at a
# saved epoch fails ("No such file or directory: .../assets/config.json") and a
# training leaves only checkpoints. Its "precision" also turns on fp16 on CUDA.
def ensure_applio_config(applio):
    cfg = os.path.join(applio, "assets", "config.json")
    tpl = os.path.join(applio, "assets", "config_template.json")
    if not os.path.isfile(cfg) and os.path.isfile(tpl):
        shutil.copyfile(tpl, cfg)
        log("created %s from the template" % cfg)


# Makes the small model (what RVC uses) from a training's last checkpoint, the
# way Applio does at each saved epoch: for a training whose exports failed.
EXPORT_PY = r"""
import glob, json, os, sys
import torch
sys.path.insert(0, os.getcwd())
from rvc.train.utils import HParams
from rvc.train.process.extract_model import extract_model
exp, name = sys.argv[1], sys.argv[2]
g = max(glob.glob(os.path.join(glob.escape(exp), "G_*.pth")), key=os.path.getmtime)
data = torch.load(g, map_location="cpu", weights_only=False)
with open(os.path.join(exp, "config.json"), encoding="utf-8") as f:
    hps = HParams(**json.load(f))
epoch = int(data.get("iteration", 0))
path = os.path.join(exp, "%s_%de_%ds.pth" % (name, epoch, 0))
extract_model(ckpt=data["model"], sr=hps.data.sample_rate, name=name, model_path=path, epoch=epoch,
              step=0, hps=hps, overtrain_info="", vocoder="HiFi-GAN")
print("exported " + path if os.path.isfile(path) else "export failed")
"""


def run_train(job, status):
    applio = job["applio_dir"]
    model = job["model_name"]
    sr = int(job["sample_rate"])
    epochs = int(job["epochs"])
    py = sys.executable
    exp_dir = os.path.join(applio, "logs", model)
    cores = str(int(job.get("cpu_cores") or max(1, (os.cpu_count() or 2) - 1)))
    signal.signal(signal.SIGTERM, _on_term)
    ensure_applio_config(applio)

    def st(done, msg):
        status(done, epochs, msg)

    # mode: "new" (the name must be free), "continue" (more epochs on the audio
    # the training already has: no dataset) or "restart" (the old training is
    # set aside as NAME_old_<time>, then a new one). Applio itself always
    # continues from a folder's last checkpoint.
    mode = job.get("mode") or "new"
    if mode == "restart" and os.path.isdir(exp_dir):
        aside = "%s_old_%s" % (exp_dir, time.strftime("%Y%m%d-%H%M%S"))
        os.rename(exp_dir, aside)
        print("old training set aside: " + aside, flush=True)
    done_epoch = checkpoint_epoch(exp_dir)
    if mode == "export":
        # Only the model of the last checkpoint (and the index): see EXPORT_PY.
        if not done_epoch:
            raise RuntimeError("'%s' has no checkpoint to make a model from" % model)
        epochs = done_epoch
        info = dict(read_training_info(exp_dir), name=model, epoch=done_epoch)
        return finish_training(job, py, applio, exp_dir, model, info, epochs, st, [])
    if mode == "continue":
        if not done_epoch:
            raise RuntimeError("'%s' has no checkpoint to continue from" % model)
        if not os.path.isdir(os.path.join(exp_dir, "extracted")):
            raise RuntimeError("'%s' has no extracted features (its first run stopped before training)" % model)
        info = read_training_info(exp_dir)
        sr = int(info.get("sample_rate") or sr)
    elif done_epoch:
        raise RuntimeError("a training named '%s' already exists (epoch %d): continue it, start it over, "
                           "or use another name" % (model, done_epoch))
    if done_epoch >= epochs:
        raise RuntimeError("'%s' is already trained to epoch %d: set more than %d epochs to continue it"
                           % (model, done_epoch, done_epoch))
    info = dict(read_training_info(exp_dir), name=model, sample_rate=sr, epochs=epochs, epoch=done_epoch,
                finished=False, paused=False, f0_method=job.get("f0_method") or "rmvpe")

    pretrained = bool(job.get("pretrained", True))
    pg = pd = ""
    if pretrained:
        base = os.path.join(applio, "rvc", "models", "pretraineds", "hifi-gan")
        pg = os.path.join(base, "f0G%sk.pth" % str(sr)[:2])
        pd = os.path.join(base, "f0D%sk.pth" % str(sr)[:2])
        # Only the two base models of this sample rate (Applio's own helper fetches
        # every rate and failed here once with no message).
        os.makedirs(base, exist_ok=True)
        for path in (pg, pd):
            if not os.path.isfile(path):
                download(PRETRAINED_URL + os.path.basename(path), path, lambda m: st(0, m))
        if not (os.path.isfile(pg) and os.path.isfile(pd)):
            raise RuntimeError("pretrained base models missing: %s" % pg)

    if mode != "continue":
        st(0, "preprocessing the dataset")
        run_step([py, os.path.join("rvc", "train", "preprocess", "preprocess.py"), exp_dir,
                  job["dataset_dir"], str(sr), cores, "Automatic", "False", "False", "0.7",
                  "3.0", "0.3", "none"], applio)
        write_training_info(exp_dir, info)

    # Feature extraction on the GPU when there is a CUDA one ("0"), else the CPU ("-").
    try:
        import torch
        gpus = "0" if torch.cuda.is_available() else "-"
    except Exception:
        gpus = "-"
    if mode != "continue":
        st(0, "extracting pitch and features")
        run_step([py, os.path.join("rvc", "train", "extract", "extract.py"), exp_dir,
                  job.get("f0_method") or "rmvpe", cores, gpus, str(sr), "contentvec", "None", "2"], applio)
    write_training_info(exp_dir, info)
    save_every = max(1, int(job["save_every"]))
    # Pause: the script writes pause_path; the training stops once its next
    # checkpoint is on disk (Applio prints an epoch's line, then saves), so it
    # continues from there later with nothing lost.
    pause = {"at": None, "done": False, "epoch": done_epoch}
    pause_path = job.get("pause_path") or ""  # (in this job's own folder: a request may come early)

    def saved(e):
        """The files that make epoch e resumable: its model, then the checkpoints (empty: not yet)."""
        model_files = [f for f in glob.glob(os.path.join(glob.escape(exp_dir), "%s_%de_*s.pth" % (glob.escape(model), e)))]
        if not model_files:
            return []
        return model_files + glob.glob(os.path.join(glob.escape(exp_dir), "[GD]_*.pth"))

    def pause_watch():
        sizes = None
        while not pause["done"]:
            time.sleep(2)
            child = _child
            if child is None or child.poll() is not None:
                if pause["epoch"] > done_epoch or not os.path.exists(exp_dir):
                    return
                continue
            if pause["at"] is None:
                if not (pause_path and os.path.exists(pause_path)):
                    continue
                e = pause["epoch"]
                at = e if (e % save_every == 0 and e > done_epoch) else (e // save_every + 1) * save_every
                if at >= epochs:
                    st(e, "the training ends at its next saved epoch anyway (%d): finishing" % epochs)
                    os.remove(pause_path)
                    continue
                pause["at"] = at
                st(e, "pausing at epoch %d (the next one saved)" % at)
                log("pause asked: stopping after epoch %d is saved" % at)
            else:
                # The model of that epoch is written after its checkpoints: wait until they stop growing.
                files = saved(pause["at"])
                if not files:
                    continue
                cur = sorted((f, os.path.getsize(f)) for f in files)
                if cur == sizes:
                    pause["done"] = True
                    log("epoch %d saved: pausing" % pause["at"])
                    kill_child(child)
                    return
                sizes = cur

    def on_line(line):
        m = EPOCH_RE.search(line)
        if m:
            e = int(m.group(1))
            pause["epoch"] = e
            if pause["at"] is None:
                st(min(e, epochs), "training, epoch %d of %d" % (e, epochs))
            # Applio keeps a checkpoint every save_every epochs: that is where a
            # stopped training continues from.
            if e % save_every == 0 or e >= epochs:
                info["epoch"] = e
                write_training_info(exp_dir, info)

    # train.py trains in a child process and exits 0 whatever that child did: what
    # the training printed is all there is to tell a failure.
    train_lines = []

    def on_train_line(line):
        on_line(line)
        if line.strip():
            train_lines[:] = (train_lines + [line.strip()])[-200:]

    st(done_epoch, "training")
    threading.Thread(target=pause_watch, daemon=True).start()
    # train.py: model_name save_every total pretrainG pretrainD gpus batch sr save_only_latest
    # save_every_weights cache_in_gpu overtraining_detector overtraining_threshold cleanup
    # vocoder checkpointing
    try:
        run_step([py, os.path.join("rvc", "train", "train.py"), model, str(int(job["save_every"])),
                  str(epochs), pg, pd, "0", str(int(job["batch_size"])), str(sr), "True", "True",
                  "False", "False", "50", "False", "HiFi-GAN", "False"], applio, on_train_line)
    except RuntimeError:
        if not pause["done"]:
            raise
    if pause["done"]:
        info["epoch"], info["paused"] = pause["at"], True
        write_training_info(exp_dir, info)
        if pause_path and os.path.exists(pause_path):
            os.remove(pause_path)
        write_atomic(job["results_path"], "paused\t%d\n" % pause["at"])
        st(pause["at"], "paused at epoch %d of %d" % (pause["at"], epochs))
        return PAUSED_EXIT
    pause["done"] = True
    if any("Not enough data present in the training set" in l for l in train_lines):
        raise RuntimeError("too little audio for Applio to train on: it needs at least 3 batches of 3-second "
                           "slices (with batch size %s, roughly a minute or more of speech; a few minutes is "
                           "the useful minimum)" % job["batch_size"])

    return finish_training(job, py, applio, exp_dir, model, info, epochs, st, train_lines)


def finish_training(job, py, applio, exp_dir, model, info, epochs, st, train_lines):
    """After the epochs: the newest small model (made from the last checkpoint
    when Applio's own exports failed), the index, the results."""
    pth = latest_weights(exp_dir, model)
    if (not pth or job.get("mode") == "export") and checkpoint_epoch(exp_dir):
        st(epochs, "making the model from the last checkpoint")
        run_step([py, "-c", EXPORT_PY, exp_dir, model], applio)
        pth = latest_weights(exp_dir, model)
    if not pth:
        hints = [l for l in train_lines if re.search(r"error|exception|not enough|mismatch|out of memory", l, re.I)]
        raise RuntimeError("training ended without a model file in %s: %s"
                           % (exp_dir, " | ".join((hints or train_lines)[-3:]) or "no output"))

    info["epoch"] = max(info.get("epoch") or 0, epochs)
    info["finished"] = info["epoch"] >= int(info.get("epochs") or epochs)
    write_training_info(exp_dir, info)
    st(epochs, "building the index")
    run_step([py, os.path.join("rvc", "train", "process", "extract_index.py"), exp_dir, "Auto"], applio)
    index = os.path.join(exp_dir, model + ".index")
    lines = ["ok\t" + pth, ("ok\t" + index) if os.path.isfile(index) else "err\tno index was built"]
    write_atomic(job["results_path"], "\n".join(lines) + "\n")
    st(epochs, "done")
    return 0


TRAINING_INFO = "avt_training.json"


def read_training_info(exp_dir):
    """This tool's record of a training: name, sample_rate, epochs (asked), epoch (reached), finished."""
    try:
        with open(os.path.join(exp_dir, TRAINING_INFO), encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def write_training_info(exp_dir, info):
    if os.path.isdir(exp_dir):
        info["updated"] = time.strftime("%Y-%m-%d %H:%M")
        write_atomic(os.path.join(exp_dir, TRAINING_INFO), json.dumps(info))


def checkpoint_epoch(exp_dir):
    """The epoch of the training checkpoint Applio would continue from (0: none)."""
    ckpts = glob.glob(os.path.join(glob.escape(exp_dir), "G_*.pth"))
    if not ckpts:
        return 0
    # Applio's latest_checkpoint_path: the name with the largest number.
    last = max(ckpts, key=lambda f: int("".join(filter(str.isdigit, os.path.basename(f))) or 0))
    import torch
    try:
        data = torch.load(last, map_location="cpu", weights_only=True)
    except Exception:
        data = torch.load(last, map_location="cpu", weights_only=False)
    return int(data.get("iteration", 0)) if isinstance(data, dict) else 0


def latest_weights(exp_dir, model):
    """The small model of the highest epoch (not the G_/D_ checkpoints, not *_best_epoch)."""
    best, best_epoch = None, -1
    for p in glob.glob(os.path.join(exp_dir, "%s_*e_*s.pth" % glob.escape(model))):
        m = re.search(r"_(\d+)e_(\d+)s\.pth$", p)
        if m and int(m.group(1)) > best_epoch:
            best, best_epoch = p, int(m.group(1))
    return best

CHECK_IMPORTS = {
    "kokoro": ["kokoro", "soundfile", "torch"],
    "qwen3": ["qwen_tts", "soundfile", "torch"],
    "rvc": ["soundfile", "torch", "faiss", "librosa"],
    "whisper": ["faster_whisper", "ctranslate2"],
    "voxcpm2": ["voxcpm", "soundfile", "torch"],
}


# ---------------------------------------------------------------------------

def run_job(path):
    with open(path, encoding="utf-8") as f:
        job = json.load(f)
    tasks = job.get("tasks") or []
    status_path = job["status_path"]
    total = len(tasks)

    if job["engine"] == "train":
        def train_status(done, of, message):
            write_atomic(status_path, "%d %d %s\n" % (done, of, one_line(message)))
        return run_train(job, train_status)

    def status(done, message):
        write_atomic(status_path, "%d %d %s\n" % (done, total, one_line(message)))

    status(0, "loading %s" % job["engine"])
    t0 = time.time()
    engine = ENGINES[job["engine"]](job)
    log("%s ready in %.1f s" % (job["engine"], time.time() - t0))

    results, ok_count = [], 0
    device = getattr(engine, "device", "")
    pause_path = job.get("pause_path") or ""
    paused_mark = pause_path + "d" if pause_path else ""
    paused = bool(paused_mark) and os.path.exists(paused_mark)  # an earlier step paused
    # Engines that can (Qwen3-TTS) take consecutive tasks with the same batch_key
    # together; the job's "batch" or AVT_BATCH overrides the engine's own size
    # (1: one by one).
    batch_max = (int(job.get("batch") or os.environ.get("AVT_BATCH") or 0)
                 or (engine.batch_size() if hasattr(engine, "run_batch") else 1))
    batch_max = max(1, batch_max) if hasattr(engine, "run_batch") else 1

    def one(task):
        """Runs one task; its error message or None."""
        try:
            engine.run(task)
            return None
        except Exception as e:  # one failed line must not lose the others
            traceback.print_exc()
            return one_line("%s: %s" % (type(e).__name__, e))

    i = 0
    while i < total:
        task = tasks[i]
        if pause_path and os.path.exists(pause_path):
            os.replace(pause_path, paused_mark)
            paused = True
            log("paused before task %d of %d" % (i + 1, total))
            results.extend(["todo\t"] * (total - i))
            break
        src = task.get("in")
        if paused and src and not os.path.exists(src):
            results.append("todo\t")  # its line was not made before the pause
            i += 1
            continue
        group = [i]
        key = engine.batch_key(task) if batch_max > 1 else None
        if key is not None:
            while (group[-1] + 1 < total and len(group) < batch_max
                   and engine.batch_key(tasks[group[-1] + 1]) == key):
                group.append(group[-1] + 1)
        span = ("%d" % (i + 1)) if len(group) == 1 else ("%d-%d" % (i + 1, group[-1] + 1))
        label = "%s %s/%d%s" % (job["engine"], span, total, (" on " + device) if device else "")
        engine.on_status = lambda m, i=i, label=label: status(i, "%s: %s" % (label, m))
        status(i, label)
        t0 = time.time()
        outs = [tasks[k]["out"] for k in group]
        for k, out in zip(group, outs):
            root, ext = os.path.splitext(out)
            tasks[k]["out"] = root + ".part" + ext
        try:
            if len(group) == 1:
                errs = [one(task)]
            else:
                try:
                    errs = engine.run_batch([tasks[k] for k in group])
                except Exception as e:
                    # The batch as a whole failed (e.g. out of memory): one at a time.
                    traceback.print_exc()
                    log("batch of %d failed (%s): one line at a time" % (len(group), one_line(str(e))))
                    errs = [one(tasks[k]) for k in group]
            for k, out, err in zip(group, outs, errs):
                part = tasks[k]["out"]
                if err is None and os.path.isfile(part):
                    os.replace(part, out)
                    results.append("ok\t%s" % out)
                    ok_count += 1
                else:
                    results.append("err\t%s" % (err or "no output"))
                    if os.path.exists(part):
                        os.remove(part)
            log("task%s %s done in %.1f s (%d ok)" % ("" if len(group) == 1 else "s", span, time.time() - t0,
                                                     sum(1 for e in errs if e is None)))
        finally:
            for k, out in zip(group, outs):
                tasks[k]["out"] = out
        i = group[-1] + 1
    write_atomic(job["results_path"], "\n".join(results) + "\n")
    if paused:
        status(ok_count, "paused")
        return 75
    status(total, "done")
    return 0 if ok_count > 0 or total == 0 else 1


def check(engine):
    if engine == "openvoice":
        converter = OpenVoice({})
        print(f"OpenVoice V2 + WavMark ready on {converter.device} ({converter.audio.sampling_rate} Hz)")
        return 0
    import importlib
    if engine == "voxcpm2":
        from importlib.metadata import version
        if version("voxcpm") != VOXCPM2_VERSION:
            raise RuntimeError("VoxCPM2 requires voxcpm==" + VOXCPM2_VERSION)
    for name in CHECK_IMPORTS[engine]:
        mod = importlib.import_module(name)
        print("%s %s" % (name, getattr(mod, "__version__", "")))
    if engine == "whisper":
        return 0  # no torch in this environment
    if engine == "rvc":
        applio = os.environ.get("AVT_APPLIO_DIR", "")
        if applio:
            os.chdir(applio)
            sys.path.insert(0, applio)
            importlib.import_module("rvc.infer.infer")
            print("applio rvc.infer.infer ok")
    import torch
    mps = getattr(torch.backends, "mps", None)
    print("devices: cuda=%s mps=%s" % (torch.cuda.is_available(), bool(mps and mps.is_available())))
    return 0


def main(argv):
    if argv[1:] == ["--fetch", "openvoice"]:
        print(openvoice_assets(fetch=True))
        return 0
    if argv[1:] == ["--fetch", "voxcpm2"]:
        print(voxcpm2_snapshot())
        return 0
    if len(argv) >= 3 and argv[1] == "--check":
        return check(argv[2])
    if len(argv) == 2:
        return run_job(argv[1])
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
