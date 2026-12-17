"""Check that the browser version (docs/run.html) builds exactly the same run as calib_schedule.py.

Runs the schedule code embedded in docs/run.html under Node.js and compares, for several protocols:
every epoch (timing, clock position, ring, degrees and pixels), the red-flash onsets, the BIDS
events file, the DeepMReye gaze labels and the response scoring.

    python test_run_html.py

Needs Node.js on the PATH (https://nodejs.org); nothing else beyond the standard library.
"""
from __future__ import annotations

import json
import math
import re
import shutil
import struct
import subprocess
import sys
import tempfile
from dataclasses import asdict
from pathlib import Path

import calib_schedule as cs

HERE = Path(__file__).resolve().parent

CASES = {
    "default": {},
    "desk check": {"eccentricities_deg": (7.5,), "revolutions": 1, "lead_in_s": 0.0,
                   "lead_out_s": 0.0, "n_flashes": 24},
    "blocked, three rings": {"eccentricities_deg": (7.5, 5.0, 2.5), "ring_order": "blocked",
                             "revolutions": 1, "n_flashes": 40},
    "short lead": {"lead_in_s": 4.0, "lead_out_s": 6.0, "n_flashes": 60},
    "1 s targets": {"eccentric_ms": 1000, "centre_ms": 1000, "n_flashes": 53},
    "4 s targets, latency 200-600": {"eccentric_ms": 4000, "centre_ms": 4000, "revolutions": 1,
                                     "saccade_latency_ms": (200, 600), "n_flashes": 100},
    "no re-centring": {"recentre": False, "n_flashes": 53},
    "no re-centring, 1 s, blocked": {"recentre": False, "eccentric_ms": 1000, "centre_ms": 1000,
                                     "ring_order": "blocked", "n_flashes": 29},
}
SCREENS = {"default": {}, "projector": {"width_px": 1920, "height_px": 1080, "width_mm": 420.0,
                                        "height_mm": 236.0, "distance_mm": 1000.0}}
RESPONSES = [0.3, 11.2, 13.9, 14.0, 52.5, 99.0, 150.25, 151.0, 200.0]

NODE_DRIVER = r"""
const fs = require("fs");
const html = fs.readFileSync(process.argv[2], "utf8");
const m = html.match(/<script id="calib-schedule">([\s\S]*?)<\/script>/);
new Function(m[1])();
const CS = globalThis.CS;
const cases = JSON.parse(fs.readFileSync(process.argv[3], "utf8"));
const out = {};
for (const [name, c] of Object.entries(cases)) {
  const p = Object.assign(CS.defaultProtocol(), c.proto);
  const sc = Object.assign(CS.defaultScreen(), c.screen);
  const ep = CS.buildSchedule(p, sc);
  const fl = CS.addFlashes(ep, p);
  const nvol = Math.ceil(CS.totalDurationS(p) / p.tr_s);
  out[name] = { epochs: ep, flashes: fl, events: CS.eventsTsv(ep),
                labels: CS.gazeTrace(ep, nvol + 3, p).map(r => r.map(xy => xy.map(v => isNaN(v) ? null : v))),
                score: CS.scoreResponses(fl, c.responses), duration: CS.totalDurationS(p) };
}
const r = new CS.PyRandom(12345);
out.__rng = { random: [r.random(), r.random()], uniform: r.uniform(400, 1600) };
const big = new CS.PyRandom(2 ** 40 + 7);
out.__rng_big = big.random();
out.__round = [0.5, 1.5, 2.5, 24.5, 25.5, 24.4, 24.6].map(CS.pyRound);
process.stdout.write(JSON.stringify(out));
"""


def python_side(proto_kw: dict, screen_kw: dict) -> dict:
    proto = cs.Protocol(**proto_kw)
    screen = cs.Screen(**screen_kw)
    ep = cs.build_schedule(proto, screen)
    fl = cs.add_flashes(ep, proto)
    nvol = math.ceil(cs.total_duration_s(proto) / proto.tr_s)
    with tempfile.TemporaryDirectory() as td:
        path = Path(td) / "events.tsv"
        cs.write_events_tsv(path, ep)
        events = path.read_text(encoding="utf-8")
    labels = [[[None if math.isnan(v) else v for v in xy] for xy in row]
              for row in cs.gaze_trace(ep, nvol + 3, proto)]
    return {"epochs": [asdict(e) for e in ep], "flashes": fl, "events": events, "labels": labels,
            "score": cs.score_responses(fl, RESPONSES), "duration": cs.total_duration_s(proto)}


def close(a, b, tol=1e-9) -> bool:
    if isinstance(a, float) or isinstance(b, float):
        return a is not None and b is not None and abs(a - b) <= tol * max(1.0, abs(a), abs(b))
    return a == b


def main() -> int:
    node = shutil.which("node")
    if not node:
        print("Node.js is not on the PATH; install it from https://nodejs.org to run this check.")
        return 1
    html = HERE / "docs" / "run.html"
    cases, expected = {}, {}
    for cname, ckw in CASES.items():
        for sname, skw in SCREENS.items():
            key = f"{cname} / {sname} screen"
            cases[key] = {"proto": {k: list(v) if isinstance(v, tuple) else v for k, v in ckw.items()},
                          "screen": skw, "responses": RESPONSES}
            expected[key] = python_side(ckw, skw)
    with tempfile.TemporaryDirectory() as td:
        cfile = Path(td) / "cases.json"
        cfile.write_text(json.dumps(cases), encoding="utf-8")
        drv = Path(td) / "driver.js"
        drv.write_text(NODE_DRIVER, encoding="utf-8")
        res = subprocess.run([node, str(drv), str(html), str(cfile)], capture_output=True, text=True)
    if res.returncode:
        print(res.stderr)
        return 1
    got = json.loads(res.stdout)

    failures = []
    import random
    r = random.Random(12345)
    want = {"random": [r.random(), r.random()], "uniform": r.uniform(400, 1600)}
    if got["__rng"] != want:
        failures.append(f"random generator differs: {got['__rng']} vs {want}")
    if got["__rng_big"] != random.Random(2 ** 40 + 7).random():
        failures.append("random generator differs for a seed above 2**32")
    if got["__round"] != [round(x) for x in [0.5, 1.5, 2.5, 24.5, 25.5, 24.4, 24.6]]:
        failures.append(f"rounding differs: {got['__round']}")

    for key, exp in expected.items():
        g = got[key]
        if len(g["epochs"]) != len(exp["epochs"]):
            failures.append(f"{key}: {len(g['epochs'])} epochs vs {len(exp['epochs'])}")
            continue
        for ge, pe in zip(g["epochs"], exp["epochs"]):
            for f, pv in pe.items():
                if not close(ge.get(f), pv):
                    failures.append(f"{key}: epoch {pe['index']} field {f}: {ge.get(f)!r} vs {pv!r}")
                    break
        if len(g["flashes"]) != len(exp["flashes"]) or not all(
                close(a, b) for a, b in zip(g["flashes"], exp["flashes"])):
            failures.append(f"{key}: flash onsets differ")
        if g["events"] != exp["events"]:
            failures.append(f"{key}: events file differs")
        # The label file is float32. JavaScript's Math.sin and the C library's sin() may differ
        # in the last bit of a double (about 1e-15 deg), which float32 cannot represent, so the
        # labels are compared as they are saved.
        f32 = lambda v: None if v is None else struct.unpack("<f", struct.pack("<f", v))[0]
        if len(g["labels"]) != len(exp["labels"]) or any(
                [f32(v) for xy in a for v in xy] != [f32(v) for xy in b for v in xy]
                for a, b in zip(g["labels"], exp["labels"])):
            failures.append(f"{key}: gaze labels differ")
        if g["score"] != exp["score"]:
            failures.append(f"{key}: scoring differs: {g['score']} vs {exp['score']}")
        if not close(g["duration"], exp["duration"]):
            failures.append(f"{key}: duration differs")

    for f in failures[:20]:
        print("FAIL", f)
    n = len(expected)
    print(f"{n} protocol x screen combinations compared: "
          + ("all identical" if not failures else f"{len(failures)} differences"))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
