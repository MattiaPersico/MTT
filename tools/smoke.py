#!/usr/bin/env python3
"""Smoke run of a ReaScript outside REAPER.

Runs the script against a fake `reaper` table built from the Lua signatures of
the ai-docs corpus (reaper-lua): every reaper.* / ImGui call checks its
arguments at run time - too many for an ImGui function, a required one missing
(nil), a number where a number is due - and returns plausible values, then
drives the script's defer loop for a few frames. It finds what argcheck cannot
see because it only reads the source: a nil colour reaching DrawList_AddRect,
two return values passed where one argument goes (GetStyleVar inside
SetCursorPosX).

    tools/smoke.py SCRIPT.lua [FRAMES]      (default 30 frames)

Exit code 1 on the first error, with the Lua traceback. It is a smoke test: a
pass means no call broke on the paths these fake values took, not that the
script works in REAPER.
"""
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

AI_DOCS = Path(os.environ.get("AI_DOCS", Path.home() / ".hermes/ai-docs"))
CORPUS = AI_DOCS / "corpora/reaper-lua"
RUNNER = Path(__file__).with_name("smoke_runner.lua")


def parse_signature(text):
    m = re.search(r"```lua\n(.*?)\n```", text, re.S)
    if not m:
        return None
    line = m.group(1).strip().splitlines()[0]
    if "reaper." not in line:
        return None
    left, _, call = line.rpartition("reaper.")
    # "boolean retval, optional string buf = " or "integer " (type only)
    rets, ret_names = [], set()
    for r in left.split("=")[0].split(","):
        words = [w for w in r.strip().split() if w != "optional"]
        if words:
            rets.append(words[0])
            if len(words) > 1:
                ret_names.add(words[1])
    name = call.split("(")[0].strip()
    inside = call[call.find("(") + 1: call.rfind(")")]
    params = []
    for p in [x.strip() for x in inside.split(",") if x.strip()]:
        words = p.split()
        optional = words[0] == "optional"
        if optional:
            words = words[1:]
        ptype = words[0] if len(words) >= 2 else "any"
        # an in/out parameter that comes back as a return value (CalcTextSize's
        # w, h; a widget's v): Lua callers often leave it out
        if len(words) >= 2 and words[1] in ret_names and not words[1].startswith("p_"):
            optional = True
        params.append((ptype, optional))
    return name, params, rets


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    script = Path(sys.argv[1]).resolve()
    frames = int(sys.argv[2]) if len(sys.argv) > 2 else 30
    if not CORPUS.is_dir():
        sys.exit(f"corpus not found: {CORPUS} (set AI_DOCS)")
    out = ["return {"]
    for md in sorted(CORPUS.glob("*.md")):
        sig = parse_signature(md.read_text(encoding="utf-8", errors="replace"))
        if not sig:
            continue
        name, params, rets = sig
        ps = ",".join("{" + lua_str(t) + "," + ("true" if o else "false") + "}" for t, o in params)
        rs = ",".join(lua_str(r) for r in rets)
        out.append(f"[{lua_str(name)}]={{p={{{ps}}},r={{{rs}}}}},")
    out.append("}")
    with tempfile.TemporaryDirectory() as tmp:
        sigs = Path(tmp) / "sigs.lua"
        sigs.write_text("\n".join(out), encoding="utf-8")
        # A resource folder whose Scripts/MTT is this repository, as on the
        # user's machine (scripts that load files from <resource>/Scripts/MTT).
        root = next((p for p in script.parents if (p / "index.xml").exists()), script.parent)
        resource = Path(tmp) / "resource"
        (resource / "Scripts").mkdir(parents=True)
        (resource / "Scripts" / "MTT").symlink_to(root)
        env = dict(os.environ, SMOKE_RESOURCE=str(resource))
        r = subprocess.run(["lua", str(RUNNER), str(sigs), str(script), str(frames)],
                           cwd=str(script.parent), env=env)
        sys.exit(r.returncode)


if __name__ == "__main__":
    main()
