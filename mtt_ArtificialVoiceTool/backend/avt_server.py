#!/usr/bin/env python3
"""Remote engine of mtt_ArtificialVoiceTool: runs RVC trainings for the REAPER
script on another computer (a PC with an NVIDIA GPU), reached on the home
network or through a VPN (WireGuard).

    python avt_server.py --config server.json

server.json: {"port": 8642, "token": "...", "data_dir": "...", "applio_dir": "...",
              "python": "...", "worker": "..."}

Every request carries the header "X-AVT-Token: <token>". One job at a time.

    GET  /status                   {"ok": true, "version": N, "gpu": "...", "busy": "<job id>" | null,
                                    "vram_free_mb": N, "vram_total_mb": N,
                                    "can_train": bool, "can_rvc": bool, "can_qwen3": bool,
                                    "can_voxcpm2": bool, "can_seedvc": bool, "can_openvoice": bool}
                                   can_X: the engine is installed here and the GPU has the VRAM it
                                   needs free right now (another program, e.g. an LLM server, may
                                   hold it); the script then works locally.
    POST /train?name=&sample_rate=&epochs=&save_every=&batch_size=&f0_method=&mode=
                                   body: a zip of .wav files (the dataset) -> job id (text);
                                   mode new | restart | continue (continue: no body, the
                                   training goes on with the audio it already has)
    GET  /trainings                the trainings in Applio's logs folder, one per line:
                                   name, epoch reached, epochs asked, finished (1/0), sample
                                   rate, index (1/0), saved models as epoch:file,... (tabs)
    GET  /trainings/<name>/<file>  one of a training's saved models or its index
    POST /trainings/<name>/delete  deletes that training's folder (refused while a job runs)
    POST /run                      body: a zip of job.json and its input files -> job id (text)
                                   job.json: {"steps": [{"engine": "qwen3" | "rvc" | "voxcpm2" | "seedvc" | "openvoice", "tasks": [...]}, ...]}
                                   with avt_worker.py's task fields; file fields (in, out,
                                   ref_audio, src_ref, pth, index, anchor) are bare file names in one work folder,
                                   so a step can read what the step before wrote.
    GET  /job/<id>/results         the last step's results, file names only
    GET  /job/<id>/outputs         a zip of the files the last step made
    GET  /job/<id>/status          "<epoch> <epochs> <message>" (the worker's status line)
    GET  /job/<id>/state           running | done | failed <message> | cancelled | paused <epoch>
    GET  /job/<id>/log?from=N      the job log from byte N
    GET  /job/<id>/model           the trained model (.pth)
    GET  /job/<id>/index           its index (.index), 404 when none was built
    POST /job/<id>/cancel          stops the training
    POST /job/<id>/pause           a training stops once its next checkpoint is saved
                                   (state "paused <epoch>"; it continues with mode=continue);
                                   a /run job after the line in progress (state "paused";
                                   /outputs then has the lines made)

The training itself is avt_worker.py's "train" job (Applio's scripts), the same
code the script runs locally on the Mac.
"""

import argparse
import hmac
import io
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

from avt_worker import seedvc_paths, seedvc_ready

VERSION = 4
MAX_UPLOAD = 8 * 1024 ** 3  # bytes
NAME_RE = re.compile(r"^[A-Za-z0-9_-]{1,48}$")
TRAINING_RE = re.compile(r"^/trainings/([A-Za-z0-9_-]{1,80})/([^/]+)$")
WEIGHTS_RE = re.compile(r"^(.+)_(\d+)e_(\d+)s(_best_epoch)?\.pth$")
JOB_RE = re.compile(r"^/job/([0-9a-f]{12})/(status|state|log|model|index|cancel|pause|results|outputs)$")
FILE_KEYS = ("in", "out", "ref_audio", "src_ref", "pth", "index", "anchor")
LIST_FILE_KEYS = ("cands",)  # lists of file names (a voice kit's candidate references)
RUN_ENGINES = ("qwen3", "rvc", "voxcpm2", "seedvc", "openvoice")
# VRAM a job needs free before it starts (MB); server.json "need_mb" overrides.
NEED_MB = {"train": 7000, "rvc": 3000, "qwen3": 7000, "voxcpm2": 8000, "seedvc": 4000, "openvoice": 4000}
JOB_KEEP_S = 24 * 3600  # finished jobs older than this are removed when a new one starts
IS_WIN = os.name == "nt"

CFG = {}
LOCK = threading.Lock()
JOBS = {}  # id -> dict(dir, proc, state, message, results)
CURRENT = {"id": None}


def log(*args):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), *args, flush=True)


def gpu_info():
    """(name, free MB, total MB) of the first GPU, from nvidia-smi; ("", 0, 0) without one."""
    try:
        out = subprocess.run(["nvidia-smi", "--query-gpu=name,memory.free,memory.total",
                              "--format=csv,noheader,nounits"], capture_output=True, text=True, timeout=10)
        name, free, total = [x.strip() for x in out.stdout.strip().splitlines()[0].split(",")]
        return name, int(float(free)), int(float(total))
    except Exception:
        return "", 0, 0


def envs():
    """Engine -> Python of its environment on this PC."""
    e = dict(CFG.get("envs") or {})
    e.setdefault("rvc", CFG["python"])
    e = {k: v for k, v in e.items() if v and os.path.isfile(v)}
    vox = e.get("voxcpm2")
    if vox and not os.path.isfile(os.path.join(os.path.dirname(vox), "..", ".avt_ok")):
        del e["voxcpm2"]
    openvoice = e.get("openvoice")
    if openvoice and not (os.path.isfile(os.path.join(os.path.dirname(openvoice), "..", ".avt_ok"))
                          and os.path.isfile(os.path.join(os.path.dirname(CFG["worker"]), "avt_openvoice_setup.py"))):
        del e["openvoice"]
    seed = seedvc_paths(CFG["python"], CFG["worker"])
    e.pop("seedvc", None)
    if seedvc_ready(seed):
        e["seedvc"] = seed[0]
    return e


def need_mb(kind):
    return int((CFG.get("need_mb") or {}).get(kind, NEED_MB[kind]))


def vram_refusal(kinds):
    """None when the GPU has the VRAM the job's engines need free now; else the reason."""
    name, free, _ = gpu_info()
    if not name:
        return None  # no NVIDIA GPU: the job runs on the CPU (slowly), VRAM does not matter
    need = max(need_mb(k) for k in kinds)
    if free < need:
        return "GPU busy: %.1f GB of VRAM free, %.1f GB needed (another program is using it)" % (
            free / 1024, need / 1024)
    return None


def keep_awake(on):
    """Windows: no sleep while a training runs (SetThreadExecutionState)."""
    if not IS_WIN:
        return
    try:
        import ctypes
        ES_CONTINUOUS, ES_SYSTEM_REQUIRED = 0x80000000, 0x00000001
        ctypes.windll.kernel32.SetThreadExecutionState(ES_CONTINUOUS | (ES_SYSTEM_REQUIRED if on else 0))
    except Exception as e:
        log("keep_awake:", e)


def read_text(path):
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            return f.read()
    except OSError:
        return ""


def results_of(job):
    """(model path, index path) from the worker's results file."""
    lines = read_text(os.path.join(job["dir"], "results.txt")).splitlines()
    model = lines[0][3:] if len(lines) > 0 and lines[0].startswith("ok\t") else ""
    index = lines[1][3:] if len(lines) > 1 and lines[1].startswith("ok\t") else ""
    return model, index


def trainings():
    """[(name, epoch, epochs, finished, sample_rate, has_index, [(epoch, file)])] of Applio's logs.
    The epoch comes from the tool's avt_training.json; for older trainings, from the saved models."""
    logs = os.path.join(CFG["applio_dir"], "logs")
    out = []
    for name in sorted(os.listdir(logs) if os.path.isdir(logs) else [], key=str.lower):
        d = os.path.join(logs, name)
        if not os.path.isdir(d) or not re.match(r"^[A-Za-z0-9_-]{1,80}$", name):
            continue
        # A training set aside by "start over" keeps its files' original name.
        base = name.split("_old_")[0]
        models = []
        for f in os.listdir(d):
            m = WEIGHTS_RE.match(f)
            if m and m.group(1) == base:
                models.append((int(m.group(2)), f))
        models.sort(reverse=True)
        try:
            with open(os.path.join(d, "avt_training.json"), encoding="utf-8") as f:
                info = json.load(f)
        except (OSError, ValueError):
            info = {}
        has_ckpt = any(f.startswith("G_") and f.endswith(".pth") for f in os.listdir(d))
        if not (models or has_ckpt or info):
            continue
        epoch = int(info.get("epoch") or (models[0][0] if models else 0))
        out.append((name, epoch, int(info.get("epochs") or 0), bool(info.get("finished")),
                    int(info.get("sample_rate") or 0), os.path.isfile(os.path.join(d, base + ".index")), models))
    return out


def prune_jobs():
    """Removes the folders of finished jobs older than a day (all made by this server)."""
    root = os.path.join(CFG["data_dir"], "remote_jobs")
    now = time.time()
    for jid in list(JOBS):
        job = JOBS[jid]
        if job["state"] != "running" and now - job.get("t0", now) > JOB_KEEP_S:
            shutil.rmtree(job["dir"], ignore_errors=True)
            del JOBS[jid]
    for name in os.listdir(root):
        path = os.path.join(root, name)
        if name not in JOBS and os.path.isdir(path) and now - os.path.getmtime(path) > JOB_KEEP_S:
            shutil.rmtree(path, ignore_errors=True)


def run_steps(job_id):
    """Runs a /run job's steps one after the other in its work folder."""
    job = JOBS[job_id]
    for i, step_json in enumerate(job["steps"]):
        with LOCK:
            if job["state"] != "running":
                break
            job["step"] = i
            logf = open(os.path.join(job["dir"], "log.txt"), "ab")
            kw = {"creationflags": subprocess.CREATE_NEW_PROCESS_GROUP} if IS_WIN else {"start_new_session": True}
            job["proc"] = subprocess.Popen([job["pythons"][i], "-u", CFG["worker"], step_json], cwd=job["dir"],
                                           env=job["env"], stdout=logf, stderr=subprocess.STDOUT, **kw)
            logf.close()
        code = job["proc"].wait()
        if code == 75:
            # Paused: the next steps still finish the lines already made, then stop too.
            job["paused"] = True
            continue
        if code != 0:
            with LOCK:
                if job["state"] == "running":
                    tail = [l for l in read_text(os.path.join(job["dir"], "log.txt")).splitlines() if l.strip()][-3:]
                    job["state"], job["message"] = "failed", "step %d exit %d: %s" % (i + 1, code, " | ".join(tail))
            break
    with LOCK:
        if job["state"] == "running":
            job["state"] = "paused" if job.get("paused") else "done"
        CURRENT["id"] = None
    # Inputs are not needed any more; outputs stay until the job is pruned.
    for path in job["inputs"]:
        try:
            os.remove(path)
        except OSError:
            pass
    keep_awake(False)
    log("job", job_id, job["state"], job.get("message", ""))


def last_results(job):
    """[(kind, file name or message)] of the last step that ran; kind ok | err | todo (paused)."""
    i = job.get("step", 0)
    out = []
    for line in read_text(os.path.join(job["dir"], "results%d.txt" % (i + 1))).splitlines():
        kind, _, rest = line.partition("\t")
        if kind == "ok":
            out.append((kind, os.path.basename(rest)))
        elif kind in ("err", "todo"):
            out.append((kind, rest))
    return out


def watch(job_id):
    """Waits for the worker, then records the outcome and removes the dataset."""
    job = JOBS[job_id]
    code = job["proc"].wait()
    with LOCK:
        if job["state"] == "running":
            model, _ = results_of(job)
            first = (read_text(os.path.join(job["dir"], "results.txt")).splitlines() or [""])[0]
            if code == 75 and first.startswith("paused\t"):
                job["state"] = "paused " + first.split("\t", 1)[1].strip()
            elif code == 0 and model and os.path.isfile(model):
                job["state"] = "done"
            else:
                tail = [l for l in read_text(os.path.join(job["dir"], "log.txt")).splitlines() if l.strip()][-3:]
                job["state"], job["message"] = "failed", "exit %d: %s" % (code, " | ".join(tail))
        CURRENT["id"] = None
    # The dataset: exactly the files the upload wrote, then its folder.
    for path in job["dataset_files"]:
        try:
            os.remove(path)
        except OSError:
            pass
    try:
        os.rmdir(os.path.join(job["dir"], "dataset"))
    except OSError:
        pass
    keep_awake(False)
    log("job", job_id, job["state"], job.get("message", ""))


def kill_tree(proc):
    if proc.poll() is not None:
        return
    if IS_WIN:
        subprocess.run(["taskkill", "/PID", str(proc.pid), "/T", "/F"], capture_output=True)
    else:
        import signal
        try:
            os.killpg(proc.pid, signal.SIGTERM)
        except OSError:
            proc.terminate()


class Handler(BaseHTTPRequestHandler):
    server_version = "avt/%d" % VERSION

    def log_message(self, fmt, *args):
        log("%s %s" % (self.client_address[0], fmt % args))

    def send(self, code, body=b"", ctype="text/plain; charset=utf-8"):
        if isinstance(body, str):
            body = body.encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def send_file(self, path):
        if not path or not os.path.isfile(path):
            return self.send(404, "not found")
        self.send_response(200)
        self.send_header("Content-Type", "application/octet-stream")
        self.send_header("Content-Length", str(os.path.getsize(path)))
        self.end_headers()
        with open(path, "rb") as f:
            shutil.copyfileobj(f, self.wfile, 1 << 20)

    def authorized(self):
        token = self.headers.get("X-AVT-Token", "")
        if hmac.compare_digest(token.encode(), CFG["token"].encode()):
            return True
        self.send(401, "bad token")
        return False

    def read_upload(self, path):
        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0 or length > MAX_UPLOAD:
            raise IOError("upload missing or too large")
        with open(path, "wb") as f:
            left = length
            while left > 0:
                block = self.rfile.read(min(left, 1 << 20))
                if not block:
                    raise IOError("upload cut short")
                f.write(block)
                left -= len(block)

    def post_run(self):
        have = envs()
        with LOCK:
            if CURRENT["id"]:
                return self.send(409, "busy with job " + CURRENT["id"])
            job_id = os.urandom(6).hex()
            CURRENT["id"] = job_id
            prune_jobs()
        job_dir = os.path.join(CFG["data_dir"], "remote_jobs", job_id)
        work = os.path.join(job_dir, "work")
        os.makedirs(work)

        def refuse(code, msg):
            with LOCK:
                CURRENT["id"] = None
            shutil.rmtree(job_dir, ignore_errors=True)  # the folder this request just made
            return self.send(code, msg)

        try:
            zip_path = os.path.join(job_dir, "upload.zip")
            self.read_upload(zip_path)
            spec, inputs = None, []
            with zipfile.ZipFile(zip_path) as z:
                for info in z.infolist():
                    base = os.path.basename(info.filename)
                    if info.is_dir() or not base or base != info.filename:
                        continue  # flat files only
                    if base == "job.json":
                        spec = json.loads(z.read(info).decode("utf-8"))
                        continue
                    dest = os.path.join(work, base)
                    with z.open(info) as src, open(dest, "wb") as out:
                        shutil.copyfileobj(src, out, 1 << 20)
                    inputs.append(dest)
            os.remove(zip_path)
            steps = spec["steps"]
            if not steps or any(st.get("engine") not in RUN_ENGINES for st in steps):
                return refuse(400, "engines must be among: " + ", ".join(RUN_ENGINES))
            missing, kinds = set(), set()
            for st in steps:
                engine = st["engine"]
                if engine not in have:
                    missing.add(engine)
                if engine != "voxcpm2":
                    kinds.add(engine)
                    continue
                modes = {t.get("mode") for t in (st.get("tasks") or [])}
                if modes - {"kit_vox", "kit_guide"}:
                    return refuse(400, "voxcpm2 tasks must be kit_vox or kit_guide")
                if "kit_vox" in modes or not modes:
                    kinds.add("voxcpm2")
                if "kit_guide" in modes:
                    kinds.add("seedvc")
                    if engine in have and not seedvc_ready(seedvc_paths(have[engine], CFG["worker"])):
                        missing.add("seedvc (required by kit_guide)")
            if missing:
                return refuse(503, "not installed on the remote PC: " + ", ".join(sorted(missing)))
        except Exception as e:
            return refuse(400, "bad job: %s" % e)
        refusal = vram_refusal(kinds)
        if refusal:
            return refuse(503, refusal)

        step_files, pythons = [], []
        for i, st in enumerate(steps):
            tasks = []
            for t in st.get("tasks") or []:
                t = dict(t)
                for k in FILE_KEYS:
                    if t.get(k):
                        t[k] = os.path.join(work, os.path.basename(str(t[k])))
                for k in LIST_FILE_KEYS:
                    if isinstance(t.get(k), list):
                        t[k] = [os.path.join(work, os.path.basename(str(v))) for v in t[k]]
                tasks.append(t)
            sj = os.path.join(job_dir, "step%d.json" % (i + 1))
            with open(sj, "w", encoding="utf-8") as f:
                json.dump(dict(engine=st["engine"], device="auto", tasks=tasks, applio_dir=CFG["applio_dir"],
                               status_path=os.path.join(job_dir, "status%d.txt" % (i + 1)),
                               results_path=os.path.join(job_dir, "results%d.txt" % (i + 1)),
                               pause_path=os.path.join(job_dir, "pause")), f)
            step_files.append(sj)
            pythons.append(have[st["engine"]])
        env = dict(os.environ, PYTHONUNBUFFERED="1", PYTHONIOENCODING="utf-8", PYTHONUTF8="1",
                   HF_HOME=os.path.join(CFG["data_dir"], "hf"), TOKENIZERS_PARALLELISM="false")
        JOBS[job_id] = dict(dir=job_dir, proc=None, state="running", message="", steps=step_files,
                            pythons=pythons, env=env, inputs=inputs, step=0, t0=time.time(), kind="run")
        keep_awake(True)
        threading.Thread(target=run_steps, args=(job_id,), daemon=True).start()
        log("job", job_id, "run:", " > ".join(st["engine"] for st in steps), "%d input files" % len(inputs))
        return self.send(200, job_id)

    def delete_training(self, name):
        logs = os.path.join(CFG["applio_dir"], "logs")
        path = os.path.join(logs, name)
        if not os.path.isdir(path) or os.path.dirname(os.path.abspath(path)) != os.path.abspath(logs):
            return self.send(404, "no such training")
        with LOCK:
            if CURRENT["id"] is not None:
                return self.send(409, "busy with job %s" % CURRENT["id"])
            shutil.rmtree(path, ignore_errors=True)
        if os.path.exists(path):
            return self.send(500, "could not delete every file of %s" % name)
        log("training", name, "deleted")
        return self.send(200, "deleted")

    def do_GET(self):
        if not self.authorized():
            return
        url = urlparse(self.path)
        if url.path == "/trainings":
            lines = ["\t".join([n, str(e), str(t), "1" if fin else "0", str(sr), "1" if idx else "0",
                                 ",".join("%d:%s" % m for m in models)])
                     for n, e, t, fin, sr, idx, models in trainings()]
            return self.send(200, "".join(l + "\n" for l in lines))
        tm = TRAINING_RE.match(url.path)
        if tm:
            for n, _, _, _, _, _, models in trainings():
                if n == tm.group(1):
                    files = [f for _, f in models] + [n.split("_old_")[0] + ".index"]
                    if tm.group(2) in files:
                        return self.send_file(os.path.join(CFG["applio_dir"], "logs", n, tm.group(2)))
            return self.send(404, "no such file")
        if url.path == "/status":
            name, free, total = gpu_info()
            have = envs()
            idle = CURRENT["id"] is None

            def can(kind, engine):
                return bool(idle and engine in have and (not name or free >= need_mb(kind)))
            return self.send(200, json.dumps({
                "ok": True, "version": VERSION, "gpu": name, "busy": CURRENT["id"],
                "vram_free_mb": free, "vram_total_mb": total,
                "can_train": can("train", "rvc"), "can_rvc": can("rvc", "rvc"),
                "can_qwen3": can("qwen3", "qwen3"), "can_voxcpm2": can("voxcpm2", "voxcpm2"),
                "can_seedvc": can("seedvc", "seedvc"), "can_openvoice": can("openvoice", "openvoice")}),
                "application/json")
        m = JOB_RE.match(url.path)
        if not m or m.group(1) not in JOBS:
            return self.send(404, "no such job")
        job, what = JOBS[m.group(1)], m.group(2)
        if what == "status":
            name = "status%d.txt" % (job.get("step", 0) + 1) if job.get("kind") == "run" else "status.txt"
            return self.send(200, read_text(os.path.join(job["dir"], name)) or "0 1 starting\n")
        if what == "state":
            return self.send(200, job["state"] + ((" " + job["message"]) if job.get("message") else ""))
        if what == "log":
            start = int((parse_qs(url.query).get("from") or ["0"])[0] or 0)
            try:
                with open(os.path.join(job["dir"], "log.txt"), "rb") as f:
                    f.seek(max(0, start))
                    data = f.read(256 * 1024)
            except OSError:
                data = b""
            return self.send(200, data, "application/octet-stream")
        if what in ("model", "index"):
            model, index = results_of(job)
            return self.send_file(model if what == "model" else index)
        if what == "results":
            return self.send(200, "".join("%s\t%s\n" % (kind, v) for kind, v in last_results(job)))
        if what == "outputs":
            if job["state"] not in ("done", "paused"):
                return self.send(409, job["state"])
            buf = io.BytesIO()
            with zipfile.ZipFile(buf, "w", zipfile.ZIP_STORED) as z:
                for kind, name in last_results(job):
                    path = os.path.join(job["dir"], "work", name)
                    if kind == "ok" and os.path.isfile(path):
                        z.write(path, name)
            return self.send(200, buf.getvalue(), "application/zip")
        return self.send(405, "use POST")

    def do_POST(self):
        if not self.authorized():
            return
        url = urlparse(self.path)
        m = JOB_RE.match(url.path)
        if m and m.group(2) == "cancel":
            job = JOBS.get(m.group(1))
            if not job:
                return self.send(404, "no such job")
            with LOCK:
                if job["state"] == "running":
                    job["state"] = "cancelled"
                    if job.get("proc") is not None:
                        kill_tree(job["proc"])
            return self.send(200, job["state"])
        if m and m.group(2) == "pause":
            job = JOBS.get(m.group(1))
            if not job:
                return self.send(404, "no such job")
            if job["state"] == "running":
                open(os.path.join(job["dir"], "pause"), "w").close()
            return self.send(200, job["state"])
        if url.path == "/run":
            return self.post_run()
        tm = TRAINING_RE.match(url.path)
        if tm and tm.group(2) == "delete":
            return self.delete_training(tm.group(1))
        if url.path != "/train":
            return self.send(404, "not found")
        q = {k: v[0] for k, v in parse_qs(url.query).items()}
        name = q.get("name", "")
        if not NAME_RE.match(name):
            return self.send(400, "bad name")
        try:
            params = {k: int(q[k]) for k in ("sample_rate", "epochs", "save_every", "batch_size")}
        except (KeyError, ValueError):
            return self.send(400, "bad numbers")
        if params["sample_rate"] not in (32000, 40000, 48000) or not (1 <= params["epochs"] <= 10000):
            return self.send(400, "bad sample rate or epochs")
        f0 = q.get("f0_method", "rmvpe")
        if f0 not in ("rmvpe", "fcpe", "crepe"):
            return self.send(400, "bad f0 method")
        mode = q.get("mode", "new")
        if mode not in ("new", "restart", "continue", "export"):
            return self.send(400, "bad mode")
        length = int(self.headers.get("Content-Length") or 0)
        if mode not in ("continue", "export") and (length <= 0 or length > MAX_UPLOAD):
            return self.send(413, "dataset missing or too large")
        refusal = vram_refusal(["train"])
        if refusal:
            return self.send(503, refusal)
        with LOCK:
            if CURRENT["id"]:
                return self.send(409, "busy with job " + CURRENT["id"])
            job_id = os.urandom(6).hex()
            CURRENT["id"] = job_id
            prune_jobs()
        job_dir = os.path.join(CFG["data_dir"], "remote_jobs", job_id)
        ds = os.path.join(job_dir, "dataset")
        os.makedirs(ds)
        zip_path = os.path.join(job_dir, "dataset.zip")
        try:
            files = []
            if mode not in ("continue", "export"):
                with open(zip_path, "wb") as f:
                    left = length
                    while left > 0:
                        block = self.rfile.read(min(left, 1 << 20))
                        if not block:
                            raise IOError("upload cut short")
                        f.write(block)
                        left -= len(block)
                with zipfile.ZipFile(zip_path) as z:
                    for info in z.infolist():
                        base = os.path.basename(info.filename)
                        # Flat .wav files only: no folders, no paths out of the dataset.
                        if info.is_dir() or not base.lower().endswith(".wav") or base != info.filename.lstrip("./"):
                            continue
                        dest = os.path.join(ds, base)
                        with z.open(info) as src, open(dest, "wb") as out:
                            shutil.copyfileobj(src, out, 1 << 20)
                        files.append(dest)
                os.remove(zip_path)
                if not files:
                    raise IOError("no .wav file in the upload")
        except Exception as e:
            with LOCK:
                CURRENT["id"] = None
            shutil.rmtree(job_dir, ignore_errors=True)  # the folder this request just made
            return self.send(400, "upload failed: %s" % e)

        job_json = os.path.join(job_dir, "job.json")
        with open(job_json, "w", encoding="utf-8") as f:
            json.dump(dict(engine="train", device="auto", applio_dir=CFG["applio_dir"], model_name=name,
                           dataset_dir=ds, f0_method=f0, pretrained=True, mode=mode,
                           status_path=os.path.join(job_dir, "status.txt"),
                           results_path=os.path.join(job_dir, "results.txt"),
                           pause_path=os.path.join(job_dir, "pause"), **params), f)
        env = dict(os.environ, PYTHONUNBUFFERED="1", PYTHONIOENCODING="utf-8", PYTHONUTF8="1",
                   HF_HOME=os.path.join(CFG["data_dir"], "hf"), PYTORCH_ENABLE_MPS_FALLBACK="1")
        logf = open(os.path.join(job_dir, "log.txt"), "ab")
        kw = {"creationflags": subprocess.CREATE_NEW_PROCESS_GROUP} if IS_WIN else {"start_new_session": True}
        proc = subprocess.Popen([CFG["python"], "-u", CFG["worker"], job_json], cwd=job_dir, env=env,
                                stdout=logf, stderr=subprocess.STDOUT, **kw)
        logf.close()
        JOBS[job_id] = dict(dir=job_dir, proc=proc, state="running", message="", dataset_files=files,
                            t0=time.time())
        keep_awake(True)
        threading.Thread(target=watch, args=(job_id,), daemon=True).start()
        log("job", job_id, "started:", name, mode, params, f0, "%d files" % len(files))
        return self.send(200, job_id)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--config", required=True)
    args = ap.parse_args()
    with open(args.config, encoding="utf-8") as f:
        CFG.update(json.load(f))
    for key in ("port", "token", "data_dir", "applio_dir", "python", "worker"):
        if not CFG.get(key):
            sys.exit("server.json: '%s' is missing" % key)
    if len(CFG["token"]) < 16:
        sys.exit("server.json: the token is too short")
    CFG["gpu"] = gpu_info()[0]
    os.makedirs(os.path.join(CFG["data_dir"], "remote_jobs"), exist_ok=True)
    srv = ThreadingHTTPServer(("0.0.0.0", int(CFG["port"])), Handler)
    log("avt_server %d on port %s, GPU: %s" % (VERSION, CFG["port"], CFG["gpu"] or "none found"))
    srv.serve_forever()


if __name__ == "__main__":
    main()
