function mock_fill_queue()
% scripted presses: the trigger at every TR from the first trigger on, and responses ('1!') at
% MOCK.responses seconds after the first trigger
global MOCK
q = struct('Keycode', {}, 'Pressed', {}, 'Time', {});
for k = 0:60, q(end + 1) = struct('Keycode', 53, 'Pressed', 1, 'Time', MOCK.trig_time + 2 * k); end %#ok<AGROW>
for r = MOCK.responses, q(end + 1) = struct('Keycode', 49, 'Pressed', 1, 'Time', MOCK.trig_time + r); end %#ok<AGROW>
[~, o] = sort([q.Time]); MOCK.queue = q(o);
end
