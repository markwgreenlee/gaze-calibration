function [pressed, first] = KbQueueCheck(~)
% the simulated trigger arrives MOCK.trigger_after s after the first check; nothing else is
% reported here (all presses are delivered through KbEventGet)
global MOCK
first = zeros(1, 256);
if ~isfield(MOCK, 'trig_time'), MOCK.trig_time = MOCK.t + MOCK.trigger_after; MOCK.trig_sent = false; end
if ~MOCK.trig_sent && MOCK.t >= MOCK.trig_time
    first(53) = MOCK.trig_time; MOCK.trig_sent = true;
end
if isfield(MOCK, 'escape_at') && MOCK.trig_sent && MOCK.t >= MOCK.trig_time + MOCK.escape_at
    first(27) = MOCK.t;                         % simulated Esc
end
pressed = any(first);
end
