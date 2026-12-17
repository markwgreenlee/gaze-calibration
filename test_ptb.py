"""Check the Psychtoolbox version (ptb/) against calib_schedule.py.

1. Runs ptb/calib_schedule.m under GNU Octave (or MATLAB) and compares, for several protocols and
   screens: every epoch, the red-flash onsets, the BIDS events file, the gaze labels and the
   response scoring.
2. Runs the whole Psychtoolbox script, neck_vib_calibration_ptb.m, against a simulated
   Psychtoolbox (ptb/tests/mock): no screen or Psychtoolbox needed. It checks the four output
   files against Python and the scoring against the simulated key presses.

    python test_ptb.py                 # uses octave-cli (or octave) on the PATH
    python test_ptb.py --matlab        # uses matlab -batch instead

This does not test real screen timing; for that, run the script itself (see ptb/README.md).
"""
from __future__ import annotations

import argparse
import json
import math
import shutil
import struct
import subprocess
import sys
import tempfile
from dataclasses import asdict
from pathlib import Path

import calib_schedule as cs

HERE = Path(__file__).resolve().parent
PTB = HERE / "ptb"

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


def m_literal(v):
    if isinstance(v, str):
        return "'" + v + "'"
    if isinstance(v, (list, tuple)):
        return "[" + " ".join(repr(float(x)) for x in v) + "]"
    if isinstance(v, bool):
        return "true" if v else "false"
    return repr(v)


def matlab_script(cases: dict, outfile: Path) -> str:
    lines = [f"addpath('{PTB.as_posix()}');", "CS = calib_schedule(); R = struct();"]
    for i, (key, c) in enumerate(cases.items()):
        lines.append("p = CS.default_protocol(); sc = CS.default_screen();")
        for k, v in c["proto"].items():
            lines.append(f"p.{k} = {m_literal(v)};")
        for k, v in c["screen"].items():
            lines.append(f"sc.{k} = {m_literal(v)};")
        lines += [
            "ep = CS.build_schedule(p, sc); [ep, fl] = CS.add_flashes(ep, p);",
            "nv = ceil(CS.total_duration_s(p) / p.tr_s); g = CS.gaze_trace(ep, nv + 3, p);",
            f"s = CS.score_responses(fl, {m_literal(RESPONSES)});",
            f"CS.write_npy_float32('{(outfile.parent / f'labels_{i}.npy').as_posix()}', g);",
            f"R.c{i} = struct('epochs', ep, 'flashes', fl, 'events', CS.events_tsv(ep), "
            "'score', s, 'duration', CS.total_duration_s(p));",
        ]
    lines += ["R.rng = CS.py_random(12345, 3); R.rng_big = CS.py_random(2^40 + 7, 1);",
              "R.round = arrayfun(CS.py_round, [0.5 1.5 2.5 24.5 25.5 24.4 24.6]);",
              f"fid = fopen('{outfile.as_posix()}', 'w'); fwrite(fid, jsonencode(R), 'char'); fclose(fid);"]
    return "\n".join(lines) + "\n"


def run_matlab(code: str, use_matlab: bool, cwd: Path) -> subprocess.CompletedProcess:
    script = cwd / "driver_script.m"
    script.write_text(code, encoding="utf-8")
    if use_matlab:
        cmd = ["matlab", "-batch", f"run('{script.as_posix()}')"]
    else:
        exe = shutil.which("octave-cli") or shutil.which("octave")
        if not exe:
            raise SystemExit("GNU Octave is not on the PATH (or use --matlab).")
        cmd = [exe, "--no-gui", "--quiet", "--no-window-system", str(script)]
    return subprocess.run(cmd, capture_output=True, text=True, cwd=cwd)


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
    return {"epochs": [asdict(e) for e in ep], "flashes": fl, "events": events,
            "labels": cs.gaze_trace(ep, nvol + 3, proto),
            "score": cs.score_responses(fl, RESPONSES), "duration": cs.total_duration_s(proto)}


def f32(v):
    return None if v is None or (isinstance(v, float) and math.isnan(v)) else \
        struct.unpack("<f", struct.pack("<f", v))[0]


def as_list(x):
    return x if isinstance(x, list) else [x]


def same(a, b, tol=1e-9):
    if a is None or (isinstance(a, float) and math.isnan(a)):
        return b is None or (isinstance(b, float) and math.isnan(b))
    if b is None:
        return False
    if isinstance(a, (int, float)) and isinstance(b, (int, float)):
        return abs(a - b) <= tol * max(1.0, abs(a), abs(b))
    return a == b


def check_schedule(use_matlab: bool) -> list[str]:
    cases, expected = {}, {}
    for cname, ckw in CASES.items():
        for sname, skw in SCREENS.items():
            key = f"{cname} / {sname} screen"
            cases[key] = {"proto": ckw, "screen": skw}
            expected[key] = python_side(ckw, skw)
    failures = []
    with tempfile.TemporaryDirectory() as td:
        out = Path(td) / "out.json"
        res = run_matlab(matlab_script(cases, out), use_matlab, Path(td))
        if res.returncode or not out.exists():
            return [f"Octave/MATLAB failed:\n{res.stdout}\n{res.stderr}"]
        got = json.loads(out.read_text(encoding="utf-8"))
        import numpy as np
        labels = {i: np.load(Path(td) / f"labels_{i}.npy") for i in range(len(cases))}

    import random
    r = random.Random(12345)
    if not all(same(a, b, 0) for a, b in zip(as_list(got["rng"]), [r.random() for _ in range(3)])):
        failures.append(f"random generator differs: {got['rng']}")
    if not same(got["rng_big"], random.Random(2 ** 40 + 7).random(), 0):
        failures.append("random generator differs for a seed above 2**32")
    if as_list(got["round"]) != [round(x) for x in [0.5, 1.5, 2.5, 24.5, 25.5, 24.4, 24.6]]:
        failures.append(f"rounding differs: {got['round']}")

    for i, (key, exp) in enumerate(expected.items()):
        g = got[f"c{i}"]
        gep = as_list(g["epochs"])
        if len(gep) != len(exp["epochs"]):
            failures.append(f"{key}: {len(gep)} epochs vs {len(exp['epochs'])}")
            continue
        for ge, pe in zip(gep, exp["epochs"]):
            for f, pv in pe.items():
                if not same(pv, ge.get(f)):
                    failures.append(f"{key}: epoch {pe['index']} field {f}: {ge.get(f)!r} vs {pv!r}")
                    break
        gfl = as_list(g["flashes"])
        if len(gfl) != len(exp["flashes"]) or not all(same(a, b) for a, b in zip(gfl, exp["flashes"])):
            failures.append(f"{key}: flash onsets differ")
        if g["events"] != exp["events"]:
            failures.append(f"{key}: events file differs")
        # labels as saved: float32 .npy written by the MATLAB code itself (jsonencode would round
        # tiny values such as 1.5e-16 to 0)
        ref = np.asarray(exp["labels"], dtype="float32")
        if labels[i].shape != ref.shape or not np.array_equal(labels[i], ref, equal_nan=True):
            failures.append(f"{key}: gaze labels differ")
        gs = {k: (None if isinstance(v, float) and math.isnan(v) else v) for k, v in g["score"].items()}
        if any(not same(exp["score"][k], gs.get(k)) for k in exp["score"]):
            failures.append(f"{key}: scoring differs: {gs} vs {exp['score']}")
        if not same(g["duration"], exp["duration"]):
            failures.append(f"{key}: duration differs")
    print(f"schedule: {len(expected)} protocol x screen combinations compared: "
          + ("all identical" if not failures else f"{len(failures)} differences"))
    return failures


def check_dry_run(use_matlab: bool) -> list[str]:
    """The full script against the simulated Psychtoolbox: desk-check protocol, scripted responses."""
    import numpy as np
    proto = cs.Protocol(eccentricities_deg=(7.5,), revolutions=1, lead_in_s=0.0, lead_out_s=0.0,
                        n_flashes=24)
    screen = cs.Screen(width_px=1920, height_px=1080, width_mm=597.0, height_mm=336.0,
                       distance_mm=600.0)
    ep = cs.build_schedule(proto, screen)
    fl = cs.add_flashes(ep, proto)
    responses = sorted([f + 0.45 for i, f in enumerate(fl) if i != 2] + [30.0])
    failures = []
    with tempfile.TemporaryDirectory() as td:
        td = Path(td)
        code = "\n".join([
            f"addpath('{PTB.as_posix()}'); addpath('{(PTB / 'tests' / 'mock').as_posix()}');",
            "global MOCK; MOCK = struct('t', 1000, 'ifi', 1/60, 'rect', [0 0 1920 1080], "
            f"'responses', {m_literal(responses)}, 'trigger_after', 0.5, 'flips', 0, 'whens', []);",
            "neck_vib_calibration_ptb('Participant', 'MOCK', 'Session', 'dry', 'ScreenMM', [597 336], "
            "'DistanceMM', 600, 'Rings', 7.5, 'Revolutions', 1, 'LeadIn', 0, 'LeadOut', 0, "
            f"'Scanner', true, 'Volumes', 50, 'OutDir', '{(td / 'logs').as_posix()}');",
        ]) + "\n"
        res = run_matlab(code, use_matlab, td)
        if res.returncode:
            return [f"dry run failed:\n{res.stdout}\n{res.stderr}"]
        files = sorted((td / "logs").glob("*"))
        names = [f.name for f in files]
        need = ["_log.tsv", "_events.tsv", "_config.json", "_gazelabels.npy"]
        for suffix in need:
            if not any(n.endswith(suffix) for n in names):
                failures.append(f"dry run: no *{suffix} written ({names})")
        if failures:
            return failures
        get = lambda s: next(f for f in files if f.name.endswith(s))
        with tempfile.TemporaryDirectory() as td2:
            p = Path(td2) / "e.tsv"
            cs.write_events_tsv(p, ep)
            if p.read_text(encoding="utf-8") != get("_events.tsv").read_text(encoding="utf-8"):
                failures.append("dry run: events file differs from Python")
        lab = np.load(get("_gazelabels.npy"))
        ref = np.full((50, proto.subtr_per_tr, 2), np.nan, dtype="float32")
        ref[:math.ceil(cs.total_duration_s(proto) / proto.tr_s)] = np.asarray(
            cs.gaze_trace(ep, math.ceil(cs.total_duration_s(proto) / proto.tr_s), proto), dtype="float32")
        if lab.shape != ref.shape or not np.array_equal(lab, ref, equal_nan=True):
            failures.append(f"dry run: gaze labels differ (shape {lab.shape})")
        cfg = json.loads(get("_config.json").read_text(encoding="utf-8"))
        perf = cfg["performance"]
        want = {"n_flashes": 24, "hits": 23, "misses": 1, "false_alarms": 1}
        if any(perf.get(k) != v for k, v in want.items()):
            failures.append(f"dry run: scoring {perf} differs from the simulated responses {want}")
        log = get("_log.tsv").read_text(encoding="utf-8").splitlines()
        n_epoch = sum(1 for line in log if "\tepoch_onset\t" in line)
        if n_epoch != len(ep):
            failures.append(f"dry run: {n_epoch} epoch onsets logged, {len(ep)} expected")
        print(f"dry run: {len(names)} files, {perf['hits']} hits / {perf['misses']} miss / "
              f"{perf['false_alarms']} false alarm, onset lag median {perf['onset_lag_ms']['median']} ms, "
              f"missed flips {perf['missed_flips']}")
    return failures


# Psychtoolbox functions the script may call, by their real names (Psychtoolbox 3.0.22). The
# simulated Psychtoolbox must provide only these, so a misspelt or invented name fails here
# instead of on the stimulus computer.
REAL_PTB = {"AssertOpenGL", "DrawFormattedText", "GetSecs", "HideCursor", "KbEventAvail",
            "KbEventGet", "KbName", "KbQueueCheck", "KbQueueCreate", "KbQueueFlush",
            "KbQueueRelease", "KbQueueStart", "KbQueueStop", "ListenChar", "MaxPriority",
            "Priority", "Screen", "ShowCursor", "WaitSecs", "sca"}
MOCK_HELPERS = {"mock_fill_queue"}


def check_mock_names() -> list[str]:
    names = {f.stem for f in (PTB / "tests" / "mock").glob("*.m")} - MOCK_HELPERS
    bad = sorted(names - REAL_PTB)
    return [f"simulated Psychtoolbox defines {n}, which is not a Psychtoolbox function" for n in bad]


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--matlab", action="store_true", help="use matlab -batch instead of Octave")
    a = ap.parse_args()
    failures = check_mock_names() + check_schedule(a.matlab) + check_dry_run(a.matlab)
    for f in failures[:20]:
        print("FAIL", f)
    print("all checks passed" if not failures else f"{len(failures)} checks failed")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
