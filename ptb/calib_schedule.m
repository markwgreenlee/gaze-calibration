function CS = calib_schedule()
% CALIB_SCHEDULE  Schedule, geometry, flashes and labels of the clock-face gaze calibration.
%
%   CS = calib_schedule();   returns a struct of functions:
%
%     p   = CS.default_protocol();          protocol (same fields and defaults as calib_schedule.py)
%     sc  = CS.default_screen();            screen geometry
%     ep  = CS.build_schedule(p, sc);       struct array of epochs
%     [ep, onsets] = CS.add_flashes(ep, p); red-flash onsets (same as Python: same random numbers)
%     d   = CS.total_duration_s(p);
%     p   = CS.set_target_duration(p, s);   eccentric and centre epochs both s seconds
%     w   = CS.flash_window(p);             [lo hi] ms after epoch onset for a flash to start
%     msg = CS.timing_error(p);             '' if target duration and latency fit, else why not
%     g   = CS.gaze_trace(ep, nVolumes, p); nVolumes x subtr x 2 labels, NaN outside the run
%     s   = CS.score_responses(onsets, responseTimes);
%     CS.write_events_tsv(file, ep);         BIDS events file, byte-identical to Python's
%     CS.write_npy_float32(file, array);     NumPy .npy file
%     [x_px, y_px] = CS.deg_to_px(sc, x_deg, y_deg);
%
%   A direct port of calib_schedule.py. Pure MATLAB/Octave, no Psychtoolbox, so it can be tested
%   anywhere (test_ptb.py compares it with the Python module).

CS.default_protocol = @default_protocol;
CS.default_screen = @default_screen;
CS.deg_to_px = @deg_to_px;
CS.deg_to_px_size = @deg_to_px_size;
CS.fits = @fits;
CS.max_eccentricity_deg = @max_eccentricity_deg;
CS.clock_position = @clock_position;
CS.build_schedule = @build_schedule;
CS.add_flashes = @add_flashes;
CS.total_duration_s = @total_duration_s;
CS.set_target_duration = @set_target_duration;
CS.flash_window = @flash_window;
CS.timing_error = @timing_error;
CS.gaze_trace = @gaze_trace;
CS.score_responses = @score_responses;
CS.events_tsv = @events_tsv;
CS.write_events_tsv = @write_events_tsv;
CS.write_npy_float32 = @write_npy_float32;
CS.py_round = @py_round;
CS.py_random = @py_random_demo;
end

% ------------------------------------------------------------------------------------ configuration
function p = default_protocol()
p = struct('eccentricities_deg', [7.5 3.75], 'ring_order', 'interleaved', 'n_positions', 12, ...
    'revolutions', 2, 'eccentric_ms', 2000, 'centre_ms', 2000, ...
    'saccade_latency_ms', [250 500], 'recentre', true, 'lead_in_s', 10.0, ...
    'lead_out_s', 10.0, 'dot_diameter_deg', 0.35, 'flash_ms', 100, 'n_flashes', 96, ...
    'flash_min_gap_s', 2.0, 'flash_window_ms', [], 'flash_end_margin_ms', 200, ...
    'flash_on_centre_epochs', true, ...
    'rng_seed', 20261023, 'trigger_key', '5', 'wait_for_trigger', false, 'tr_s', 2.0, ...
    'subtr_per_tr', 10);
p.directions = {'cw', 'ccw'};
p.response_keys = {'space', '1'};
end

function sc = default_screen()
sc = struct('name', 'DELL P2723QE', 'width_px', 3840, 'height_px', 2160, 'width_mm', 597.0, ...
    'height_mm', 336.0, 'refresh_hz', 60.0, 'distance_mm', 1200.0);
end

% ------------------------------------------------------------------------------------ geometry
function [mx, my] = mm_per_px(sc)
mx = sc.width_mm / sc.width_px;
my = sc.height_mm / sc.height_px;
end

function [x, y] = deg_to_px(sc, dx, dy)
[mx, my] = mm_per_px(sc);
x = sc.distance_mm * tan(dx * pi / 180) / mx;
y = sc.distance_mm * tan(dy * pi / 180) / my;
end

function s = deg_to_px_size(sc, size_deg)
mx = mm_per_px(sc);
s = 2 * sc.distance_mm * tan(size_deg / 2 * pi / 180) / mx;
end

function ok = fits(sc, dx, dy, margin_mm)
[x, y] = deg_to_px(sc, dx, dy);
[mx, my] = mm_per_px(sc);
ok = abs(x * mx) <= sc.width_mm / 2 - margin_mm && abs(y * my) <= sc.height_mm / 2 - margin_mm;
end

function m = max_eccentricity_deg(sc)
m.horizontal = atan((sc.width_mm / 2) / sc.distance_mm) * 180 / pi;
m.vertical = atan((sc.height_mm / 2) / sc.distance_mm) * 180 / pi;
end

% ------------------------------------------------------------------------------------ schedule
function [x, y] = clock_position(hour, ecc, direction)
if strcmp(direction, 'cw'), sgn = 1.0; else, sgn = -1.0; end
th = sgn * hour * 30.0 * pi / 180;
x = ecc * sin(th);
y = ecc * cos(th);
end

function e = make_epoch(index, direction, revolution, hour, clock_pos, ring_deg, kind, onset_s, ...
                        duration_s, x_deg, y_deg, x_px, y_px)
e = struct('index', index, 'direction', direction, 'revolution', revolution, 'hour', hour, ...
    'clock_pos', clock_pos, 'ring_deg', ring_deg, 'kind', kind, 'onset_s', onset_s, ...
    'duration_s', duration_s, 'x_deg', x_deg, 'y_deg', y_deg, 'x_px', x_px, 'y_px', y_px, ...
    'flash_onset_s', NaN);
end

function out = build_schedule(p, sc)
% hour and clock_pos are NaN where Python has None
out = struct([]);
t = 0.0; idx = 0;
if p.lead_in_s > 0
    out = [out, make_epoch(idx, 'n/a', -1, NaN, NaN, 0.0, 'centre', 0.0, p.lead_in_s, 0.0, 0.0, 0.0, 0.0)];
    t = t + p.lead_in_s; idx = idx + 1;
end
rings = p.eccentricities_deg; nr = numel(rings);
plan = {};
switch p.ring_order
    case 'interleaved'
        for i = 1:numel(p.directions)
            for r = 0:(p.revolutions * nr - 1)
                plan(end + 1, :) = {p.directions{i}, rings(mod(r + i - 1, nr) + 1), floor(r / nr)}; %#ok<AGROW>
            end
        end
    case 'blocked'
        for ri = 1:nr
            for i = 1:numel(p.directions)
                for r = 0:(p.revolutions - 1)
                    plan(end + 1, :) = {p.directions{i}, rings(ri), r}; %#ok<AGROW>
                end
            end
        end
    otherwise
        error('ring_order must be ''interleaved'' or ''blocked''');
end
for k = 1:size(plan, 1)
    direction = plan{k, 1}; ring = plan{k, 2}; rev = plan{k, 3};
    for h = 0:(p.n_positions - 1)
        [x, y] = clock_position(h, ring, direction);
        if h == 0, disp_pos = 12; elseif strcmp(direction, 'cw'), disp_pos = h; else, disp_pos = 12 - h; end
        [px, py] = deg_to_px(sc, x, y);
        out = [out, make_epoch(idx, direction, rev, h, disp_pos, ring, 'eccentric', t, ...
                               p.eccentric_ms / 1000.0, x, y, px, py)]; %#ok<AGROW>
        t = t + p.eccentric_ms / 1000.0; idx = idx + 1;
        if p.recentre                                % else straight on to the next position
            [px, py] = deg_to_px(sc, 0.0, 0.0);
            out = [out, make_epoch(idx, direction, rev, NaN, NaN, 0.0, 'centre', t, ...
                                   p.centre_ms / 1000.0, 0.0, 0.0, px, py)]; %#ok<AGROW>
            t = t + p.centre_ms / 1000.0; idx = idx + 1;
        end
    end
end
if p.lead_out_s > 0
    out = [out, make_epoch(idx, 'n/a', -1, NaN, NaN, 0.0, 'centre', t, p.lead_out_s, 0.0, 0.0, 0.0, 0.0)];
end
end

function d = total_duration_s(p)
per_rev = p.n_positions * (p.eccentric_ms + p.recentre * p.centre_ms);
n_rev = p.revolutions * numel(p.eccentricities_deg) * numel(p.directions);
d = n_rev * per_rev / 1000.0 + p.lead_in_s + p.lead_out_s;
end

% ------------------------------------------------------------------------------------ timing
function p = set_target_duration(p, seconds)
% eccentric and centre epochs both last this long
p.eccentric_ms = py_round(seconds * 1000);
p.centre_ms = p.eccentric_ms;
end

function w = flash_window(p)
% [lo hi] in ms after epoch onset: from the upper saccade latency to margin + flash before the end
if ~isempty(p.flash_window_ms), w = p.flash_window_ms; return; end
shortest = min(p.eccentric_ms, p.centre_ms);
w = [p.saccade_latency_ms(2), shortest - p.flash_ms - p.flash_end_margin_ms];
end

function msg = timing_error(p)
lat = p.saccade_latency_ms; shortest = min(p.eccentric_ms, p.centre_ms); msg = '';
if ~(lat(1) >= 0 && lat(1) <= lat(2))
    msg = sprintf('saccade latency must satisfy 0 <= min <= max, got %g-%g ms', lat(1), lat(2));
elseif lat(2) >= shortest
    msg = sprintf(['maximum saccade latency (%g ms) must be shorter than the target duration ' ...
                   '(%g ms)'], lat(2), shortest);
else
    w = flash_window(p);
    if w(1) > w(2) || w(2) + p.flash_ms > shortest
        msg = sprintf(['no room for a red flash: it must start after %g ms and end %g ms before ' ...
                       'a %g ms target ends. Lengthen the target duration or shorten the latency.'], ...
                      w(1), p.flash_end_margin_ms, shortest);
    end
end
end

% ------------------------------------------------------------------------------------ flashes
function [epochs, onsets] = add_flashes(epochs, p)
msg = timing_error(p);
if ~isempty(msg), error(msg); end
rng = pyr_seed(p.rng_seed);
w = flash_window(p); lo = w(1); hi = w(2);
pool = [];
for k = 1:numel(epochs)
    if (p.flash_on_centre_epochs || strcmp(epochs(k).kind, 'eccentric')) && epochs(k).index > 0
        pool(end + 1) = k; %#ok<AGROW>
    end
end
[rng, pool] = pyr_shuffle(rng, pool);
onsets = [];
for k = pool
    if numel(onsets) == p.n_flashes, break; end
    [rng, u] = pyr_uniform(rng, lo, hi);
    t = epochs(k).onset_s + u / 1000.0;
    if all(abs(t - onsets) >= p.flash_min_gap_s)
        epochs(k).flash_onset_s = t;
        onsets(end + 1) = t; %#ok<AGROW>
    end
end
onsets = sort(onsets);
end

% ------------------------------------------------------------------------------------ labels
function g = gaze_trace(epochs, n_volumes, p, t_zero)
if nargin < 4, t_zero = 0.0; end
dt = p.tr_s / p.subtr_per_tr;
starts = [epochs.onset_s];
endt = epochs(end).onset_s + epochs(end).duration_s;
lat_lo = p.saccade_latency_ms(1); lat_hi = p.saccade_latency_ms(2); eps_ms = 1e-6;
g = NaN(n_volumes, p.subtr_per_tr, 2);
for v = 0:(n_volumes - 1)
    for s = 0:(p.subtr_per_tr - 1)
        t = t_zero + v * p.tr_s + (s + 0.5) * dt;
        if t < starts(1) || t >= endt, continue; end
        i = find(starts <= t, 1, 'last');            % bisect_right(starts, t) - 1
        x = epochs(i).x_deg; y = epochs(i).y_deg;
        if i > 1 && (epochs(i - 1).x_deg ~= x || epochs(i - 1).y_deg ~= y)
            % saccade latency: previous position, then NaN, then the new one
            since_ms = (t - epochs(i).onset_s) * 1000.0;
            if since_ms + eps_ms < lat_lo
                x = epochs(i - 1).x_deg; y = epochs(i - 1).y_deg;
            elseif since_ms + eps_ms < lat_hi
                continue;                             % stays NaN
            end
        end
        g(v + 1, s + 1, 1) = x;
        g(v + 1, s + 1, 2) = y;
    end
end
end

% ------------------------------------------------------------------------------------ scoring
function s = score_responses(flash_onsets, response_times, win)
if nargin < 3, win = [0.10 1.20]; end
used = false(size(response_times)); rts = [];
[~, order] = sort(response_times);
for onset = sort(flash_onsets(:)')
    for i = order(:)'
        if used(i), continue; end
        d = response_times(i) - onset;
        if win(1) <= d && d <= win(2)
            used(i) = true; rts(end + 1) = d; break; %#ok<AGROW>
        end
    end
end
rts = sort(rts);
n = numel(flash_onsets); h = sum(used);
r3 = @(x) round(x * 1000) / 1000;
s = struct('n_flashes', n, 'hits', h, 'misses', n - h, 'false_alarms', numel(response_times) - h);
if n, s.hit_rate = r3(h / n); else, s.hit_rate = NaN; end
if ~isempty(rts)
    s.median_rt_s = r3(rts(floor(numel(rts) / 2) + 1));
    s.mean_rt_s = r3(mean(rts));
else
    s.median_rt_s = NaN; s.mean_rt_s = NaN;
end
end

% ------------------------------------------------------------------------------------ files
function s = f3(x)
% Python's format(x, '.3f'): keeps the minus sign of -0.0 and of values that round to zero
s = sprintf('%.3f', abs(x));
if x < 0 || (x == 0 && 1 / x < 0), s = ['-' s]; end
end

function s = cpos(e)
if isnan(e.clock_pos), s = 'n/a'; else, s = sprintf('%d', e.clock_pos); end
end

function txt = events_tsv(epochs)
rows = {}; keys = [];
for k = 1:numel(epochs)
    e = epochs(k);
    if strcmp(e.kind, 'eccentric')
        tt = sprintf('ring%s_%s', sprintf('%g', e.ring_deg), e.direction);
    else
        tt = 'centre';
    end
    rows{end + 1} = strjoin({f3(e.onset_s), f3(e.duration_s), tt, cpos(e), sprintf('%g', e.ring_deg), ...
                             e.direction, f3(e.x_deg), f3(e.y_deg)}, sprintf('\t')); %#ok<AGROW>
end
for k = 1:numel(epochs)
    e = epochs(k);
    if ~isnan(e.flash_onset_s)
        rows{end + 1} = strjoin({f3(e.flash_onset_s), f3(0.1), 'target_flash', cpos(e), ...
                                 sprintf('%g', e.ring_deg), e.direction, f3(e.x_deg), f3(e.y_deg)}, sprintf('\t')); %#ok<AGROW>
    end
end
for k = 1:numel(rows)
    parts = strsplit(rows{k}, sprintf('\t')); keys(k) = str2double(parts{1}); %#ok<AGROW>
end
[~, order] = sort(keys);                       % stable, as Python's list.sort
head = strjoin({'onset', 'duration', 'trial_type', 'clock_pos', 'ring_deg', 'direction', 'x_deg', 'y_deg'}, sprintf('\t'));
txt = [head sprintf('\n') strjoin(rows(order), sprintf('\n')) sprintf('\n')];
end

function write_events_tsv(file, epochs)
fid = fopen(file, 'w');
fwrite(fid, events_tsv(epochs), 'char');
fclose(fid);
end

function write_npy_float32(file, a)
% NumPy format 1.0, little-endian float32, C order
shp = size(a);
if numel(shp) == 2 && shp(2) == 1, shp = shp(1); end
sh = sprintf('%d, ', shp);
if numel(shp) == 1, sh = sprintf('%d,', shp); else, sh = sh(1:end - 2); end
header = sprintf('{''descr'': ''<f4'', ''fortran_order'': False, ''shape'': (%s), }', sh);
pad = mod(64 - mod(10 + numel(header) + 1, 64), 64);
header = [header repmat(' ', 1, pad) sprintf('\n')];
data = permute(single(a), ndims(a):-1:1);          % C order
fid = fopen(file, 'w', 'ieee-le');
fwrite(fid, uint8([147, double('NUMPY'), 1, 0]), 'uint8');
fwrite(fid, numel(header), 'uint16');
fwrite(fid, header, 'char');
fwrite(fid, data(:), 'single');
fclose(fid);
end

function r = py_round(x)
% Python's round(): halves go to the even neighbour
f = floor(x); d = x - f;
if d > 0.5, r = f + 1; elseif d < 0.5, r = f; elseif mod(f, 2) == 0, r = f; else, r = f + 1; end
end

function v = py_random_demo(seed, n)
% first n values of Python's random.Random(seed).random(), for testing the generator
rng = pyr_seed(seed); v = zeros(1, n);
for k = 1:n, [rng, v(k)] = pyr_random(rng); end
end

% ------------------------------------------------------------------------------------ Python's random
% MT19937 seeded exactly as CPython's random.seed(int), with random(), uniform() and shuffle()
% drawing the same numbers in the same order. 32-bit words are held as doubles; products are
% split so they stay exact below 2^53.
function c = mulmod32(a, b)
blo = mod(b, 65536); bhi = floor(b / 65536);
c = mod(a * blo + mod(a * bhi, 65536) * 65536, 4294967296);
end

function rng = pyr_seed(seed)
s = abs(fix(seed)); key = [];
if s == 0, key = 0; end
while s > 0, key(end + 1) = mod(s, 4294967296); s = floor(s / 4294967296); end %#ok<AGROW>
mt = zeros(1, 624);
mt(1) = 19650218;
for i = 2:624
    p = bitxor(mt(i - 1), floor(mt(i - 1) / 2^30));
    mt(i) = mod(mulmod32(1812433253, p) + (i - 1), 4294967296);
end
i = 1; j = 0; n = numel(key);                  % i is Python's index (0-based)
for k = max(624, n):-1:1
    p = bitxor(mt(i), floor(mt(i) / 2^30));
    mt(i + 1) = mod(bitxor(mt(i + 1), mulmod32(p, 1664525)) + key(j + 1) + j, 4294967296);
    i = i + 1; j = j + 1;
    if i >= 624, mt(1) = mt(624); i = 1; end
    if j >= n, j = 0; end
end
for k = 623:-1:1
    p = bitxor(mt(i), floor(mt(i) / 2^30));
    mt(i + 1) = mod(bitxor(mt(i + 1), mulmod32(p, 1566083941)) - i, 4294967296);
    i = i + 1;
    if i >= 624, mt(1) = mt(624); i = 1; end
end
mt(1) = 2147483648;
rng = struct('mt', mt, 'mti', 624);
end

function [rng, y] = pyr_genrand(rng)
U = 2147483648; L = 2147483647; A = 2567483615;     % 0x80000000, 0x7fffffff, 0x9908b0df
if rng.mti >= 624
    mt = rng.mt;
    for kk = 1:624
        nx = mod(kk, 624) + 1;                          % kk+1, wrapping to 1 for the last word
        y = bitor(bitand(mt(kk), U), bitand(mt(nx), L));
        src = mod(kk - 1 + 397, 624) + 1;
        mt(kk) = bitxor(bitxor(mt(src), floor(y / 2)), mod(y, 2) * A);
    end
    rng.mt = mt; rng.mti = 0;
end
y = rng.mt(rng.mti + 1); rng.mti = rng.mti + 1;
y = bitxor(y, floor(y / 2048));
y = bitxor(y, bitand(mod(y * 128, 4294967296), 2636928640));     % 0x9d2c5680
y = bitxor(y, bitand(mod(y * 32768, 4294967296), 4022730752));   % 0xefc60000
y = bitxor(y, floor(y / 262144));
end

function [rng, r] = pyr_random(rng)
[rng, a] = pyr_genrand(rng); [rng, b] = pyr_genrand(rng);
r = (floor(a / 32) * 67108864.0 + floor(b / 64)) * (1.0 / 9007199254740992.0);
end

function [rng, u] = pyr_uniform(rng, a, b)
[rng, r] = pyr_random(rng);
u = a + (b - a) * r;
end

function [rng, r] = pyr_randbelow(rng, n)
k = numel(dec2bin(n));                               % n.bit_length()
[rng, g] = pyr_genrand(rng); r = floor(g / 2^(32 - k));
while r >= n
    [rng, g] = pyr_genrand(rng); r = floor(g / 2^(32 - k));
end
end

function [rng, x] = pyr_shuffle(rng, x)
for i = numel(x) - 1:-1:1                            % Python: for i in reversed(range(1, len(x)))
    [rng, j] = pyr_randbelow(rng, i + 1);
    t = x(i + 1); x(i + 1) = x(j + 1); x(j + 1) = t;
end
end
