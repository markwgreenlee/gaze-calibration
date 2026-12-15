function WaitSecs(s)
global MOCK
MOCK.t = MOCK.t + max(s, 1e-4);
end
