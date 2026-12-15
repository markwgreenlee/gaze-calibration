function n = KbEventAvail(~)
global MOCK
if ~isfield(MOCK, 'queue'), mock_fill_queue(); end
n = numel(MOCK.queue);
end
