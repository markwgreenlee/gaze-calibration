% TRY_MOCK_RUN  Run the whole calibration against the simulated Psychtoolbox in tests/mock.
% No screen and no Psychtoolbox needed; the full 404-s protocol runs in a few seconds of
% simulated time. A simulated participant presses 0.45 s after every red flash.
% Outputs go to ./logs. This checks the script's logic and output files, not screen timing.
%
% From PowerShell, in this folder:
%   & "C:\Program Files\GNU Octave\Octave-7.3.0\mingw64\bin\octave-cli.exe" try_mock_run.m
% or in Octave, in this folder:
%   try_mock_run

here = fileparts(mfilename('fullpath'));
mock = fullfile(here, 'tests', 'mock');
addpath(here); addpath(mock);
global MOCK
MOCK = struct('t', 1000, 'ifi', 1/60, 'rect', [0 0 1920 1080], 'responses', [], ...
              'trigger_after', 0.5, 'flips', 0, 'whens', []);
CS = calib_schedule(); p = CS.default_protocol();
[~, fl] = CS.add_flashes(CS.build_schedule(p, CS.default_screen()), p);
MOCK.responses = fl + 0.45;
try
    neck_vib_calibration_ptb('Participant', 'DRY', 'Session', 'mock', 'Scanner', true, ...
        'DistanceMM', 600, 'OutDir', fullfile(here, 'logs'));
catch err
    rmpath(mock);
    rethrow(err);
end
rmpath(mock);        % so the simulated Psychtoolbox never hides the real one
fprintf('Simulated run finished; the simulated Psychtoolbox was removed from the path again.\n');
