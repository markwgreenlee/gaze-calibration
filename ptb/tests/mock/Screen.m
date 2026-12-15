function varargout = Screen(cmd, varargin)
% Simulated Psychtoolbox Screen for test_ptb.py: a virtual clock with refreshes every MOCK.ifi s.
global MOCK
varargout = cell(1, max(nargout, 1));
switch cmd
    case 'Screens', varargout{1} = 0;
    case 'Rect', varargout{1} = MOCK.rect;
    case 'OpenWindow'
        varargout{1} = 10;
        if numel(varargin) >= 3, varargout{2} = varargin{3}; else, varargout{2} = MOCK.rect; end
    case 'GetFlipInterval', varargout{1} = MOCK.ifi;
    case 'Flip'
        when = 0; if numel(varargin) >= 2, when = varargin{2}; end
        t = max(MOCK.t, when);
        vbl = ceil(t / MOCK.ifi - 1e-9) * MOCK.ifi;        % next refresh at or after t
        if vbl <= MOCK.t, vbl = vbl + MOCK.ifi; end
        missed = -0.001; if when > 0 && vbl - when > MOCK.ifi, missed = 0.001; end
        MOCK.t = vbl; MOCK.flips = MOCK.flips + 1; MOCK.whens(end + 1) = when;
        varargout(1:4) = {vbl, vbl, vbl + 0.001, missed};
    case 'Version', varargout{1} = struct('version', 'mock');
    otherwise   % Preference, DrawDots, FillRect, TextSize, Close, CloseAll: nothing to do
end
end
