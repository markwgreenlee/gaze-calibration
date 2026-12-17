# Psychtoolbox version

`neck_vib_calibration_ptb.m` runs the clock-face gaze calibration in
[Psychtoolbox-3](https://psychtoolbox.org) under MATLAB or GNU Octave. It presents exactly the same
run as the PsychoPy script and the browser page: the same targets in the same order, the same red
flashes (it reproduces Python's random-number generator), 2000 ms per position, 404 s and
202 volumes by default. It writes the same four files: timing log, BIDS events file, configuration
with performance summary, and DeepMReye gaze labels (`.npy`).

**Timing.** Every change on screen (target onset, flash on, flash off) is one `Screen('Flip')`
scheduled for its due time, so each onset falls on a display refresh within half a frame of
schedule, and the log holds Psychtoolbox's own stimulus-onset timestamps. Key presses and the
scanner trigger come from `KbQueue`, timed on the same `GetSecs` clock, and time zero is the
trigger's own timestamp.

## Files

| File | Purpose |
|---|---|
| `neck_vib_calibration_ptb.m` | The experiment. Run it from this folder. |
| `calib_schedule.m` | Schedule, geometry, flashes, labels and output writers. No Psychtoolbox needed. |
| `tests/mock/` | A simulated Psychtoolbox used only by `../test_ptb.py`. Never put it on the path for a real run. |

## Requirements

- **MATLAB** (64-bit; Psychtoolbox currently recommends R2024b) or **GNU Octave 7.3.0** (64-bit,
  the version Psychtoolbox supports on Windows).
- **Psychtoolbox 3.0.22** or later, installed as described on
  [psychtoolbox.org/download](https://psychtoolbox.org/download.html). On Windows, install
  **GStreamer 1.22.5 or later, MSVC variant**, before Psychtoolbox.
- **Licence.** From version 3.0.20, Psychtoolbox on Windows and macOS needs a paid subscription
  licence, after a 14-day free trial on each computer. Linux needs none. Check whether the MRI
  computer is already licensed (ask the MRI staff, or look at the message Psychtoolbox prints when
  it starts) before buying one for a test computer.
- A desktop graphics card (NVIDIA or AMD) driving a single display gives reliable timing on
  Windows. Intel integrated graphics and hybrid-graphics laptops do not.

## Running it

In MATLAB or Octave, change to this folder, then:

```matlab
% 1. desk check: 96 s, one ring, in a window (timing not valid in a window)
neck_vib_calibration_ptb('Participant','TEST','Session','desk','Windowed',true, ...
    'DistanceMM',600,'Rings',7.5,'Revolutions',1,'LeadIn',0,'LeadOut',0)

% 2. timing check: full screen, full protocol, trigger simulated 1 s after the instructions
neck_vib_calibration_ptb('Participant','TEST','Session','timing','DistanceMM',600, ...
    'Scanner',true,'SimulateTrigger',true)

% 3. in the scanner: measure the visible image (mm) and the eye-to-screen distance first
neck_vib_calibration_ptb('Participant','P01','Session','scanner','Scanner',true, ...
    'ScreenMM',[400 225],'DistanceMM',1100,'TR',2.0,'Volumes',202,'Series','7')
```

- Without `Scanner` the run starts with space; with it, on the trigger key (`5`, number row or
  keypad). Responses: `1` or space. Esc aborts; the files are still written.
- `ScreenMM` and `DistanceMM` define the visual angles. The script refuses to start if a target
  would fall off the screen and prints the largest eccentricity that fits.
- `TargetDuration` (s, default 2) sets the time on each target and on the centre between targets;
  `LatencyMS` (default `[250 500]`) is the saccade-latency window. As in the Python version, the
  gaze labels keep the previous position before the minimum, are NaN between the two, and take
  the new position from the maximum on; red flashes start after the maximum. Example:
  `...,'TargetDuration',1,'LatencyMS',[250 500]`.
- `'Recentre',false` steps the dot directly from one clock position to the next instead of
  returning to the centre between targets, halving the target part of the run.
- All options are listed in `help neck_vib_calibration_ptb`.
- Outputs go to `./logs`: `sub-<P>_ses-<S>_run-<R>_<date-time>_` + `log.tsv`, `events.tsv`,
  `config.json`, `gazelabels.npy`.

## Two monitors

On Windows, Psychtoolbox's timing is reliable only on the **primary** display. With two monitors:

- In Windows *Settings → System → Display*, select the stimulus monitor and tick **Make this my
  main display**. Use *Extend these displays*, never *Duplicate*.
- Connect both monitors to the same (dedicated) graphics card and give them the same resolution
  and refresh rate if you can.
- The script then uses screen 1, the primary display, by default. To choose another screen, pass
  `'ScreenNumber', n` (on Windows, 0 is the whole desktop, 1 the primary and 2 the secondary
  display).
- The other monitor can show Octave or MATLAB and anything else; keep heavy programs closed while
  the run is going.

## Judging the timing

The summary printed at the end, also stored in `config.json` under `performance`, holds:

- `missed_flips`: changes shown later than one refresh after their due time. Should be 0.
- `onset_lag_ms`: target onsets relative to schedule. Expect a median near 0 and `max_abs` under
  half a frame (8.3 ms at 60 Hz). `first_epoch` is about one frame, because the first change is
  due at the trigger itself.
- `flash_lag_ms`: the same for the red flashes.
- `frame_interval_ms`: the measured refresh interval (16.67 ms at 60 Hz).

Psychtoolbox also runs its own synchronisation tests when the window opens. If it reports a sync
failure, fix that first (see below); the numbers above are not trustworthy until it passes.

## Testing on another computer than the scanner's

1. **Install** MATLAB or Octave 7.3.0, GStreamer and Psychtoolbox as above. In MATLAB, run
   `PsychtoolboxVersion` to confirm the installation.
2. **Check the display path.** Connect the monitor to the dedicated graphics card, use one
   display, 100 % Windows scaling if possible, and set the resolution and refresh rate the
   scanner's projector uses (for example 1920 × 1080 at 60 Hz), so the test matches the scanner.
3. **Run Psychtoolbox's own tests:** `VBLSyncTest` and `PerceptualVBLSyncTest`. Both should run
   without sync warnings.
4. **Run the timing check** (command 2 above): 404 s, full screen, simulated trigger. Look at
   `missed_flips`, `onset_lag_ms` and `flash_lag_ms`.
5. **Test the real keys,** if you can borrow them: the scanner's trigger converter and button box
   usually appear as a USB keyboard. Plug them in and run command 3 with `'SimulateTrigger',false`.
   Check that the run starts on the trigger and that the button presses count as hits.

At the scanner, a 15-minute slot without a participant is then enough: confirm the geometry
(screen size and distance), the trigger and buttons, and do one full timing run.

## Checking the code without Psychtoolbox

`python ../test_ptb.py` (from the repository root; needs GNU Octave or `--matlab`) compares
`calib_schedule.m` with `calib_schedule.py` for several protocols and screens, then runs the whole
experiment against the simulated Psychtoolbox in `tests/mock/` and checks the four output files.
It verifies the logic and the files, not the real screen timing.
