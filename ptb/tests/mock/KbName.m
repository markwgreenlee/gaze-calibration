function out = KbName(arg)
% A small Windows-like unified key map: number row '1!'..'5%', keypad '1'..'5'.
persistent names
if isempty(names)
    names = cell(1, 256);
    names{27} = 'ESCAPE'; names{32} = 'space';
    row = {'0)', '1!', '2@', '3#', '4$', '5%', '6^', '7&', '8*', '9('};
    for d = 0:9, names{48 + d} = row{d + 1}; names{96 + d} = sprintf('%d', d); end
end
if ischar(arg)
    if strcmp(arg, 'KeyNames'), out = names; return; end
    if strcmp(arg, 'UnifyKeyNames'), out = []; return; end
    out = find(strcmpi(names, arg), 1);
else
    out = names{arg};
end
end
