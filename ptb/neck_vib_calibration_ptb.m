function summary = neck_vib_calibration_ptb(varargin)
% NECK_VIB_CALIBRATION_PTB  Clock-face gaze calibration for DeepMReye, Psychtoolbox version.
%
% A dot steps through the 12 clock positions on a 7.5 deg and a 3.75 deg ring, clockwise and then
% anticlockwise, returning to the centre between positions: 2000 ms per position (one TR) by
% default ('TargetDuration' changes it), with
% 10 s of central fixation at each end. 404 s in total, 202 volumes at TR 2 s. The participant
% presses a key whenever the dot briefly turns red. Same schedule, flashes, timing log, events file
% and DeepMReye gaze labels as neck_vib_calibration.py (PsychoPy) and docs/run.html (browser).
%
% Each change on screen (target onset, flash on, flash off) is shown by one Screen('Flip') timed
% to its scheduled time, so onsets are locked to the display refresh and logged with Psychtoolbox's
% stimulus-onset timestamps. Key presses come from KbQueue, timed on the same GetSecs clock.
%
% Usage (from MATLAB or Octave, in this folder):
%
%   % desk check: 96 s, one ring, in a window (timing not valid in a window)
%   neck_vib_calibration_ptb('Participant','TEST','Session','desk','Windowed',true, ...
%       'DistanceMM',600,'Rings',7.5,'Revolutions',1,'LeadIn',0,'LeadOut',0)
%
%   % timing check on this computer, full screen, simulated scanner trigger
%   neck_vib_calibration_ptb('Participant','TEST','Session','timing','DistanceMM',600, ...
%       'Scanner',true,'SimulateTrigger',true)
%
%   % in the scanner (measure the visible image and the eye-to-screen distance first)
%   neck_vib_calibration_ptb('Participant','P01','Session','scanner','Scanner',true, ...
%       'ScreenMM',[400 225],'DistanceMM',1100,'TR',2.0,'Volumes',202,'Series','7')
%
% Options (name, value):
%   Participant, Session, Run, Series   names used in the output files
%   ScreenMM [w h]      visible image size in mm, as the participant sees it   (default [597 336])
%   DistanceMM          eye-to-screen distance in mm                           (default 1200)
%   Rings               ring eccentricities in deg                             (default [7.5 3.75])
%   Revolutions         per ring and direction                                 (default 2)
%   RingOrder           'interleaved' or 'blocked'
%   LeadIn, LeadOut     central fixation at start and end, s                   (default 10, 10)
%   TargetDuration      s on each target and on the centre between targets    (default 2)
%   Recentre            true: return to the centre between targets (default); false: step
%                       directly from one clock position to the next (halves the target part)
%   LatencyMS [min max] saccade latency: labels keep the previous position before min, are NaN
%                       from min to max, take the new one from max; flashes start after max
%                                                                          (default [250 500])
%   Flashes             number of red flashes (default 96; ~1 per 4 s if Revolutions or
%                       TargetDuration is given, or Recentre is false)
%   Scanner             wait for the trigger key instead of space              (default false)
%   TriggerKey          '5';   ResponseKeys  {'space','1'}
%   TR, Volumes, LeadVolumes   for the gaze-label file (Volumes default: run length)
%   SimulateTrigger     start by itself 1 s after the instructions (testing without a scanner)
%   Windowed            open an 1280 x 720 window instead of full screen (timing not valid)
%   ScreenNumber        default: on Windows with 2+ monitors 1 (the primary display, where
%                       Psychtoolbox's timing is reliable); otherwise the highest-numbered screen
%   SkipSyncTests       default false (true only for a quick look; timing not valid)
%   OutDir              default ./logs
%
% Esc aborts; the files are still written. Outputs in OutDir, named
% sub-<P>_ses-<S>_run-<R>_<yyyymmdd-HHMMSS>_{log.tsv, events.tsv, config.json, gazelabels.npy}.

o = parse_options(varargin);
CS = calib_schedule();

% ---------------------------------------------------------------------- protocol and geometry
p = CS.default_protocol();
p.eccentricities_deg = o.Rings(:)';
p.ring_order = o.RingOrder;
p.revolutions = o.Revolutions;
p.lead_in_s = o.LeadIn; p.lead_out_s = o.LeadOut;
p.tr_s = o.TR;
p = CS.set_target_duration(p, o.TargetDuration);
p.recentre = logical(o.Recentre);
p.saccade_latency_ms = round(o.LatencyMS(:)');
msg = CS.timing_error(p);
if ~isempty(msg), error(msg); end
p.wait_for_trigger = logical(o.Scanner);
p.trigger_key = o.TriggerKey;
p.response_keys = cellstr(o.ResponseKeys);
if ~isempty(o.Flashes)
    p.n_flashes = o.Flashes;
elseif o.given.Revolutions || o.given.TargetDuration || ~p.recentre   % as in the PsychoPy script
    p.n_flashes = max(1, CS.py_round(CS.total_duration_s(p) / 4));
end

AssertOpenGL;
KbName('UnifyKeyNames');
if isempty(o.ScreenNumber)
    % Windows: with two or more monitors, Psychtoolbox's timing is only reliable on the primary
    % display (screen 1; screen 0 is the whole desktop), so make the stimulus monitor the Windows
    % main display. Elsewhere: the highest-numbered screen, as in Psychtoolbox's own demos.
    scr = Screen('Screens');
    if ispc && numel(scr) > 1, o.ScreenNumber = 1; else, o.ScreenNumber = max(scr); end
end
srect = Screen('Rect', o.ScreenNumber);           % physical pixels of the display
sc = CS.default_screen();
sc.name = 'Psychtoolbox display';
sc.width_px = srect(3) - srect(1); sc.height_px = srect(4) - srect(2);
sc.width_mm = o.ScreenMM(1); sc.height_mm = o.ScreenMM(2);
sc.distance_mm = o.DistanceMM;

epochs = CS.build_schedule(p, sc);
off = arrayfun(@(e) ~CS.fits(sc, e.x_deg, e.y_deg, 5.0), epochs);
if any(off)
    me = CS.max_eccentricity_deg(sc);
    error(['%d target positions fall off this screen (rings %s deg). Largest eccentricity that ' ...
           'fits: %.2f deg horizontal, %.2f deg vertical. Check ScreenMM and DistanceMM.'], ...
          sum(off), mat2str(unique([epochs(off).ring_deg])), me.horizontal, me.vertical);
end
[epochs, flash_onsets] = CS.add_flashes(epochs, p);
duration = CS.total_duration_s(p);
dot_px = CS.deg_to_px_size(sc, p.dot_diameter_deg);

% what changes on screen, and when: target onsets, flash on, flash off, and the end of the run
ch = struct('t', {}, 'epoch', {}, 'red', {}, 'what', {});
for k = 1:numel(epochs)
    e = epochs(k);
    ch(end + 1) = struct('t', e.onset_s, 'epoch', k, 'red', false, 'what', 'epoch_onset'); %#ok<AGROW>
    if ~isnan(e.flash_onset_s)
        ch(end + 1) = struct('t', e.flash_onset_s, 'epoch', k, 'red', true, 'what', 'flash_onset'); %#ok<AGROW>
        ch(end + 1) = struct('t', e.flash_onset_s + p.flash_ms / 1000, 'epoch', k, 'red', false, 'what', 'flash_offset'); %#ok<AGROW>
    end
end
ch(end + 1) = struct('t', duration, 'epoch', 0, 'red', false, 'what', 'run_end');

if ~exist(o.OutDir, 'dir'), mkdir(o.OutDir); end
stamp = datestr(now, 'yyyymmdd-HHMMSS');
base = fullfile(o.OutDir, sprintf('sub-%s_ses-%s_run-%s_%s', o.Participant, o.Session, o.Run, stamp));

% ---------------------------------------------------------------------- keys
esc = key_codes('escape');
resp = []; for k = 1:numel(p.response_keys), resp = [resp, key_codes(p.response_keys{k})]; end %#ok<AGROW>
trig = key_codes(p.trigger_key);
space = key_codes('space');
klist = zeros(1, 256); klist([esc, resp, trig, space]) = 1;

% ---------------------------------------------------------------------- run
logrows = {};
onset_actual = NaN(1, numel(ch)); missed = zeros(1, numel(ch));
aborted = false; abort_reason = ''; t0 = NaN; ifi = NaN; win = [];
try
    if o.Windowed || o.SkipSyncTests
        Screen('Preference', 'SkipSyncTests', 1);
    else
        Screen('Preference', 'SkipSyncTests', 0);
    end
    if o.Windowed
        [win, wrect] = Screen('OpenWindow', o.ScreenNumber, 0, [50 50 1330 770]);
    else
        [win, wrect] = Screen('OpenWindow', o.ScreenNumber, 0);
        HideCursor(o.ScreenNumber);
    end
    ifi = Screen('GetFlipInterval', win);
    cx = (wrect(3) - wrect(1)) / 2; cy = (wrect(4) - wrect(2)) / 2;
    Priority(MaxPriority(win));
    try, ListenChar(-1); catch, end %#ok<NOCOM>
    KbQueueCreate([], klist);
    KbQueueStart([]);

    Screen('TextSize', win, 28);
    if p.wait_for_trigger && ~o.SimulateTrigger
        go = 'Waiting for the scanner trigger ...';
    elseif o.SimulateTrigger
        go = 'Starting in a moment (simulated trigger) ...';
    else
        go = 'Press space to begin.';
    end
    DrawFormattedText(win, sprintf(['Look straight at the dot wherever it appears.\n\n' ...
        'Press the response key every time it briefly turns red.\n\n%s'], go), 'center', 'center', 255);
    Screen('Flip', win);

    % wait for the start: trigger (scanner), space, or a simulated trigger 1 s from now
    if o.SimulateTrigger
        t0 = GetSecs + 1.0;
        while GetSecs < t0 - 0.002
            [~, first] = KbQueueCheck([]);
            if any(first(esc)), aborted = true; abort_reason = 'escape before start'; break; end
            WaitSecs(0.001);
        end
    else
        if p.wait_for_trigger, startk = trig; else, startk = space; end
        while true
            [~, first] = KbQueueCheck([]);
            if any(first(esc)), aborted = true; abort_reason = 'escape before start'; break; end
            if any(first(startk))
                ft = first(startk); t0 = min(ft(ft > 0)); break;
            end
            WaitSecs(0.001);
        end
    end

    if ~aborted
        logrows{end + 1} = logrow(0, 'run_start', struct('detail', ternary(p.wait_for_trigger && ~o.SimulateTrigger, 'trigger', ternary(o.SimulateTrigger, 'simulated trigger', 'keypress'))));
        for c = 1:numel(ch)
            % draw what should be on screen from this change on
            if strcmp(ch(c).what, 'run_end')
                Screen('FillRect', win, 0);
            else
                e = epochs(ch(c).epoch);
                if ch(c).red, col = [255 0 0]; else, col = [255 255 255]; end
                Screen('DrawDots', win, [cx + e.x_px; cy - e.y_px], dot_px, col, [], 2);
            end
            % wait, watching for Esc, until just before the change is due
            due = t0 + ch(c).t;
            while GetSecs < due - 3 * ifi
                [~, first] = KbQueueCheck([]);
                if any(first(esc)), aborted = true; abort_reason = 'escape'; break; end
                WaitSecs(min(0.005, max(0, due - 3 * ifi - GetSecs)));
            end
            if aborted, break; end
            % flip at the first refresh after due - ifi/2, so the onset lands within half a
            % frame of the scheduled time
            [~, onset, ~, miss] = Screen('Flip', win, due - 0.5 * ifi);
            onset_actual(c) = onset - t0; missed(c) = miss > 0;
            if strcmp(ch(c).what, 'run_end'), break; end
            e = epochs(ch(c).epoch);
            if strcmp(ch(c).what, 'epoch_onset')
                logrows{end + 1} = logrow(onset - t0, 'epoch_onset', struct('epoch', e.index, ...
                    'kind', e.kind, 'direction', e.direction, 'revolution', e.revolution, ...
                    'clock_pos', e.clock_pos, 'ring_deg', e.ring_deg, 'x_deg', round(e.x_deg * 1000) / 1000, ...
                    'y_deg', round(e.y_deg * 1000) / 1000, 'x_px', round(e.x_px * 10) / 10, ...
                    'y_px', round(e.y_px * 10) / 10, 'intended_onset_s', ch(c).t, 'missed', missed(c))); %#ok<AGROW>
            else
                logrows{end + 1} = logrow(onset - t0, ch(c).what, struct('epoch', e.index, ...
                    'clock_pos', e.clock_pos, 'intended_onset_s', ch(c).t, 'missed', missed(c))); %#ok<AGROW>
            end
        end
    end

    % every key press of the run, with its own timestamp
    presses = []; codes = []; key_error = '';
    try
        while KbEventAvail([]) > 0
            ev = KbEventGet([]);
            if ev.Pressed, presses(end + 1) = ev.Time; codes(end + 1) = ev.Keycode; end %#ok<AGROW>
        end
    catch kerr                                   % never lose the run's files over the key log
        key_error = kerr.message;
        warning('could not read the key presses: %s', key_error);
    end
    cleanup(win);
catch err
    cleanup(win);
    rethrow(err);
end

% ---------------------------------------------------------------------- scoring and outputs
t_end = onset_actual(find(~isnan(onset_actual), 1, 'last'));
if isempty(t_end), t_end = 0; end
response_times = [];
if ~isnan(t0)
    for k = 1:numel(presses)
        t = presses(k) - t0;
        if ismember(codes(k), resp) && t > 0.001 && t <= t_end + 0.001
            response_times(end + 1) = t; %#ok<AGROW>
            logrows{end + 1} = logrow(t, 'response', struct('key', KbName(codes(k)))); %#ok<AGROW>
        elseif ismember(codes(k), trig) && t > 0.001 && t <= t_end + 0.001
            logrows{end + 1} = logrow(t, 'trigger', struct()); %#ok<AGROW>
        end
    end
end
logrows{end + 1} = logrow(t_end, 'run_end', struct('aborted', aborted, 'detail', abort_reason));

summary = CS.score_responses(flash_onsets, response_times);
is_ep = strcmp({ch.what}, 'epoch_onset') & ~isnan(onset_actual);
lag = 1000 * (onset_actual(is_ep) - [ch(is_ep).t]);
is_fl = strcmp({ch.what}, 'flash_onset') & ~isnan(onset_actual);
flag = 1000 * (onset_actual(is_fl) - [ch(is_fl).t]);
r2 = @(x) round(x * 100) / 100;
summary.flips = sum(~isnan(onset_actual));
% the first target is due at the trigger itself, so it can only appear on the next refresh; it is
% reported as onset_lag_ms.first_epoch and not counted as a missed flip
summary.missed_flips = sum(missed(2:end));
summary.frame_interval_ms = r2(1000 * ifi);
summary.run_duration_s = round(t_end * 1000) / 1000;
summary.aborted = aborted;
summary.abort_reason = abort_reason;
if ~isempty(key_error), summary.key_log_error = key_error; end
if numel(lag) > 1, steady = sort(lag(2:end)); else, steady = sort(lag); end
if ~isempty(steady)
    summary.onset_lag_ms = struct('median', r2(median(steady)), 'p95', r2(steady(max(1, ceil(0.95 * numel(steady))))), ...
        'max_abs', r2(max(abs(steady))), 'first_epoch', r2(lag(1)));
end
if ~isempty(flag)
    summary.flash_lag_ms = struct('median', r2(median(flag)), 'max_abs', r2(max(abs(flag))));
end

% timing log
cols = {'t_s', 'event', 'epoch', 'kind', 'direction', 'revolution', 'clock_pos', 'ring_deg', 'x_deg', ...
        'y_deg', 'x_px', 'y_px', 'intended_onset_s', 'missed', 'key', 'aborted', 'detail'};
tvals = cellfun(@(r) r.t_s, logrows);
[~, order] = sort(tvals);
fid = fopen([base '_log.tsv'], 'w');
fprintf(fid, '%s\n', strjoin(cols, sprintf('\t')));
for k = order
    r = logrows{k}; cells = cell(1, numel(cols));
    for c = 1:numel(cols), cells{c} = cellval(r, cols{c}); end
    fprintf(fid, '%s\n', strjoin(cells, sprintf('\t')));
end
fclose(fid);

% events and gaze labels: identical to the PsychoPy and browser versions
CS.write_events_tsv([base '_events.tsv'], epochs);
n_sched = ceil(duration / p.tr_s);
labels = cat(1, NaN(o.LeadVolumes, p.subtr_per_tr, 2), CS.gaze_trace(epochs, n_sched, p));
if isempty(o.Volumes), nvol = size(labels, 1); else, nvol = o.Volumes; end
if size(labels, 1) < nvol, labels = cat(1, labels, NaN(nvol - size(labels, 1), p.subtr_per_tr, 2)); end
labels = labels(1:nvol, :, :);
CS.write_npy_float32([base '_gazelabels.npy'], labels);

% configuration and performance
me = CS.max_eccentricity_deg(sc);
cfg = struct('screen', sc, 'protocol', p, 'participant', o.Participant, 'session', o.Session, ...
    'run', o.Run, 'started', stamp, 'performance', summary);
cfg.derived = struct('total_duration_s', duration, 'n_volumes_at_tr', duration / p.tr_s, ...
    'n_epochs', numel(epochs), 'target_duration_s', p.eccentric_ms / 1000, ...
    'flash_window_ms', CS.flash_window(p), 'dot_diameter_px', dot_px, 'max_eccentricity_deg', me);
cfg.psychtoolbox = struct('flip_interval_ms', 1000 * ifi, 'windowed', logical(o.Windowed), ...
    'skip_sync_tests', logical(o.Windowed || o.SkipSyncTests), 'simulated_trigger', logical(o.SimulateTrigger), ...
    'timing', 'Screen(''Flip'') stimulus-onset timestamps and KbQueue key times, one GetSecs clock');
try, v = Screen('Version'); cfg.psychtoolbox.version = v.version; catch, end %#ok<NOCOM>
cfg.gaze_labels = struct('file', [base '_gazelabels.npy'], 'shape', [nvol p.subtr_per_tr 2], ...
    'lead_volumes_nan', o.LeadVolumes, 'tr_s', p.tr_s, 'units', 'degrees of visual angle at the eye', ...
    'origin', 'screen centre = (0, 0)', ...
    'axes', 'index 0 = horizontal, positive right; index 1 = vertical, positive UP', ...
    'time_zero', ternary(p.wait_for_trigger && ~o.SimulateTrigger, 'trigger', 'run start'), ...
    'sampling', 'centre of each sub-TR bin; row i is series volume i', ...
    'saccade_latency_ms', p.saccade_latency_ms, ...
    'latency_rule', sprintf(['after each jump of the dot: samples < %d ms carry the previous ' ...
        'position, %d-%d ms are NaN, >= %d ms carry the new one'], p.saccade_latency_ms(1), ...
        p.saccade_latency_ms(1), p.saccade_latency_ms(2), p.saccade_latency_ms(2)), ...
    'nan_meaning', ['no scheduled gaze position for that bin (before or after the run), or the ' ...
        'bin falls in the saccade-latency window after a jump; drop NaN samples when fine-tuning'], ...
    'note', 'DeepMReye''s own calibration loader flips the vertical axis for its screen; check the sign before fine-tuning.', ...
    'scanner_series', o.Series);
try
    js = jsonencode(cfg, 'PrettyPrint', true);
catch
    js = jsonencode(cfg);
end
fid = fopen([base '_config.json'], 'w'); fwrite(fid, js, 'char'); fclose(fid);

fprintf('\n%s\n', jsonencode(summary));
fprintf('files: %s_{log.tsv, events.tsv, config.json, gazelabels.npy}\n', base);
if o.Windowed || o.SkipSyncTests
    fprintf('NOTE: sync tests were skipped (window or SkipSyncTests); the timing numbers are not valid.\n');
end
end

% ====================================================================== helpers
function o = parse_options(args)
o = struct('Participant', 'TEST', 'Session', 'lab', 'Run', '1', 'Series', '', ...
    'ScreenMM', [597 336], 'DistanceMM', 1200, 'Rings', [7.5 3.75], 'Revolutions', 2, ...
    'RingOrder', 'interleaved', 'LeadIn', 10, 'LeadOut', 10, 'TargetDuration', 2.0, ...
    'LatencyMS', [250 500], 'Recentre', true, 'Flashes', [], 'Scanner', false, ...
    'TriggerKey', '5', 'ResponseKeys', {{'space', '1'}}, 'TR', 2.0, 'Volumes', [], 'LeadVolumes', 0, ...
    'ScreenNumber', [], 'Windowed', false, 'SkipSyncTests', false, 'SimulateTrigger', false, ...
    'OutDir', fullfile(pwd, 'logs'));
names = fieldnames(o);
o.given = struct();
for k = 1:numel(names), o.given.(names{k}) = false; end
if mod(numel(args), 2), error('options come in name, value pairs'); end
for k = 1:2:numel(args)
    hit = strcmpi(names, args{k});
    if ~any(hit), error('unknown option ''%s''. Options: %s', args{k}, strjoin(names', ', ')); end
    n = names{hit}; v = args{k + 1};
    if isnumeric(v) && any(strcmp(n, {'Run', 'Series'})), v = num2str(v); end
    o.(n) = v; o.given.(n) = true;
end
if ischar(o.ResponseKeys), o.ResponseKeys = {o.ResponseKeys}; end
end

function codes = key_codes(name)
% all key codes whose (unified) name means this key: '5' matches '5%' (top row) and keypad '5'
names = KbName('KeyNames'); codes = [];
for c = 1:numel(names)
    n = names{c};
    if ~ischar(n) || isempty(n), continue; end
    if strcmpi(n, name) || (numel(name) == 1 && numel(n) == 2 && n(1) == name && ~isstrprop(n(2), 'alphanum')) ...
            || strcmpi(n, ['numpad' name]) || strcmpi(n, ['keypad' name])
        codes(end + 1) = c; %#ok<AGROW>
    end
end
if isempty(codes), error('no key called ''%s'' on this keyboard', name); end
end

function r = logrow(t, event, extra)
r = extra; r.t_s = round(t * 1e4) / 1e4; r.event = event;
end

function s = cellval(r, f)
if ~isfield(r, f), s = 'n/a'; return; end
v = r.(f);
if ischar(v)
    s = v; if isempty(s), s = 'n/a'; end
elseif islogical(v)
    if v, s = 'True'; else, s = 'False'; end
elseif isnan(v)
    s = 'n/a';
elseif v == round(v) && abs(v) < 1e9
    s = sprintf('%d', v);
else
    s = sprintf('%.4f', v); s = regexprep(s, '0+$', ''); s = regexprep(s, '\.$', '');
end
end

function v = ternary(c, a, b)
if c, v = a; else, v = b; end
end

function cleanup(win)
try, KbQueueRelease([]); catch, end %#ok<NOCOM>
try, ListenChar(0); catch, end %#ok<NOCOM>
try, Priority(0); catch, end %#ok<NOCOM>
try, ShowCursor; catch, end %#ok<NOCOM>
if ~isempty(win)
    try, Screen('Close', win); catch, end %#ok<NOCOM>
end
try, sca; catch, end %#ok<NOCOM>
end
