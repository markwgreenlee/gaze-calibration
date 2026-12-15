function [ev, n] = KbEventGet(~, ~)
global MOCK
if ~isfield(MOCK, 'queue'), mock_fill_queue(); end
ev = MOCK.queue(1); MOCK.queue(1) = []; n = numel(MOCK.queue);
end
