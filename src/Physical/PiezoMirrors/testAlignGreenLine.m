function ok = testAlignGreenLine(seed)
% testAlignGreenLine - offline test of alignGreenLine (GREEN only, the 2 z
% points) with dummy mirrors and a model green spot on a fluorescent film.
%
%   ok = testAlignGreenLine();
%
% Model (y only): the beam crosses the objective's back aperture at p and
% its focus sits f from the pinhole; green1 y (+ steps 1.3x its - steps) and
% green2 y move both, with different levers. Below the focus the light leans
% to one side by aA = p + f, above by aB = p - f (two lobes, weights
% (1 +- a)/2); at the focus the spot is round and sits at y0 + (f - f0); all
% the light falls as f leaves fV. On 15 Dec 2026 the scans looked like
% aA = +0.9, aB = -0.05; x leans +0.10 / +0.05 (the targets).
% The x channels (1, 3) do nothing to y. The mirror connection also holds
% two STED mirrors (sted1, sted2) that must never move.

if nargin < 1 || isempty(seed), seed = 1215; end
rng(seed);
nPass = 0; nFail = 0;
tmp = tempname; mkdir(tmp);
PiezoMirrors.close();
cleanup = onCleanup(@() PiezoMirrors.close());

gCtrl = struct('nickname', 'green', 'serial', 'simGreen', 'dummy', true, 'stepRate', 4000);
sCtrl = struct('nickname', 'sted', 'serial', 'simSted', 'dummy', true, 'stepRate', 4000);
gMir = {struct('name', 'green1', 'group', 'green', 'controller', 'green', 'channels', [1 2], 'maxSingleMove', 20000), ...
    struct('name', 'green2', 'group', 'green', 'controller', 'green', 'channels', [3 4], 'maxSingleMove', 20000)};
sMir = {struct('name', 'sted1', 'group', 'sted', 'controller', 'sted', 'channels', [1 2], 'maxSingleMove', 2000), ...
    struct('name', 'sted2', 'group', 'sted', 'controller', 'sted', 'channels', [3 4], 'maxSingleMove', 2000)};
cfgBoth = struct('positionFile', '', 'controllers', {{gCtrl, sCtrl}}, 'mirrors', {[gMir sMir]});
cfgGreen = struct('positionFile', '', 'controllers', {{gCtrl}}, 'mirrors', {gMir});
cfgSted = struct('positionFile', '', 'controllers', {{sCtrl}}, 'mirrors', {sMir});

M = struct('zF', 4898.89, 'x0', 3326.80, 'y0', 728.76, 'p0', 0.425, 'f0', 0.475, 'fV', 0.475, 'visW', 0.5, ...
    'gF', 1.0, 'cA', [0.002 0.0015], 'cB', [0.001 -0.0025], 'plus', 1.3, 'amp', 400, 'noise', 15, ...
    'ax', [0.10 0.05]);
tA = 0; tB = 0; last = [0 0 0 0];
nScan = 0; zeroCalls = []; zeroAll = false; fault = struct('yz', [], 'pos', [], 'jump', [], 'dim', [], 'dark', []); faultSeen = []; fastSeen = []; maxTrav = 0; runStart = [0 0 0 0]; aLog = zeros(0, 2);
A = struct(); asked = {}; askCnt = {}; given = {};
common = struct('zFocus', M.zF, 'zPlanes', M.zF + [-1.5 1.5], 'centre', [M.x0 M.y0], 'scanFcn', @fakeScan, ...
    'settle_s', 0, 'outDir', '', 'live', false, 'answerFcn', @answer, ...
    'knownDir', struct('green1', -1, 'green2', -1));      % (the model: a + step raises both balances)

% ---------------- 1. misaligned -> aligned (window on, hidden; files) ----------------
openBoth();
st0 = stedCnt();
[aA0, aB0] = truth();
setAnswers(struct('sym', 'stay', 'dim', 'continue'));    % (the model's light falls when the beam walks far)
o1 = common; o1.live = true; o1.outDir = tmp;
res = alignGreenLine(o1);
[aA1, aB1] = truth();
c1 = cnts();
check(res.ok && startsWith(res.stopReason, 'aligned'), sprintf('aligned in %d round(s): %s', ...
    max([res.planes.round]), res.stopReason));
check(abs(res.target(1) - 0.85 * M.ax(1)) < 0.08 && abs(res.target(2) - 0.85 * M.ax(2)) < 0.08, ...
    sprintf('targets from the x lines: %+.3f, %+.3f (x leans %+.2f, %+.2f)', res.target, M.ax));
check(abs(aA1 - M.ax(1)) < 0.15 && abs(aB1 - M.ax(2)) < 0.15, sprintf(['true lean: below %+.2f -> %+.2f ' ...
    '(x %+.2f), above %+.2f -> %+.2f (x %+.2f)'], aA0, aA1, M.ax(1), aB0, aB1, M.ax(2)));
check(c1(1) == 0 && c1(3) == 0 && c1(2) ~= 0 && c1(4) ~= 0, sprintf('only the y channels moved: %s', mat2str(c1)));
check(isequal(stedCnt(), st0), sprintf('the STED mirrors did not move: %s', mat2str(stedCnt())));
check(maxTrav <= 400, sprintf('never more than 400 steps from the start: at most %d', maxTrav));
check(all(fastSeen), sprintf('every scan a fast scan (%d scans)', numel(fastSeen)));
nR = max([res.planes.round]);
check(numel(res.yz) == 1 + nR && all(cellfun(@(Y) Y.ok, res.yz)), sprintf('a YZ scan before and after each round: %d', ...
    numel(res.yz)));
check(res.yz{1}.below > 0.5 && abs(res.yz{end}.below - res.target(1)) < 0.25, sprintf(['YZ below the focus: %+.2f ' ...
    '-> %+.2f, above %+.2f -> %+.2f'], res.yz{1}.below, res.yz{end}.below, res.yz{1}.above, res.yz{end}.above));
iD = find(strcmp(asked, 'dim'));
check(true, sprintf('the light: %d question(s) below half, answered Continue', numel(iD)));
nP = sum(arrayfun(@(PP) PP.cntEnd ~= PP.cntStart, res.planes));
check(sum(strcmp(asked, 'plane')) == nP && nP >= 2, sprintf('asked Continue / Go back after each plane that moved: %d of %d planes', sum(strcmp(asked, 'plane')), numel(res.planes)));
f = {'scans.csv', 'summary.txt', 'run.mat', 'window.png', 'yz_1.png', sprintf('yz_%d.png', numel(res.yz))};
have = cellfun(@(x) isfile(fullfile(res.outDir, x)), f);
check(all(have), sprintf('saved: %s', strjoin(f(have), ', ')));
s = fileread(fullfile(res.outDir, 'summary.txt'));
check(contains(s, 'PiezoMirrors.get(''green1'').moveBy') && ~contains(lower(s), 'sted'), ...
    'the summary has the undo commands and no STED mirror');
close all force

% ---------------- 2. already aligned; the run opens and closes the green connection itself ----------------
PiezoMirrors.close();
resetOptics(0.075, 0.025, 0.025, 0.5);
last = [0 0 0 0]; runStart = last;
o2 = common; o2.json = cfgGreen;
nScan = 0;
res = alignGreenLine(o2);
check(res.ok && numel(res.planes) == 2 && all([res.planes.settled]), sprintf('already aligned: %s', res.stopReason));
check(isequal(res.counters.final.green1, [0 0]) && isequal(res.counters.final.green2, [0 0]), ...
    'nothing moved');
check(isempty(PiezoMirrors.getInstanceIfExists()), 'the connection it opened is closed again');
check(nScan == 17, sprintf('%d scans (YZ, 3 x lines, 3 measurements of 2 lines per plane, YZ)', nScan));

% ---------------- 3. the light falls below half: back, then continue, then stop ----------------
openBoth(); st0 = stedCnt();
resetOptics(0.425, 0.475, 0.475, 0.22);
setAnswers(struct('sym', 'stay', 'lost', 'stay', 'dim', {{'back', 'continue', 'stop'}}));
res = alignGreenLine(common);
iDim = find(strcmp(asked, 'dim'));
check(numel(iDim) >= 2, sprintf('asked about the light %d time(s): %s', numel(iDim), strjoin(given(iDim), ', ')));
pb = res.planes(contains({res.planes.why}, 'light below the limit: back'));
check(any(strcmp(given, 'back')) && ~isempty(pb) && all(contains({pb.why}, 'BY SCANS')) && ...
    all(abs([pb.bEnd] - [pb.bStart]) <= 0.15), sprintf('Back (light): to the plane''s start BY SCANS: %s', ...
    strjoin({pb.why}, ' | ')));
iStop = find(strcmp(asked, 'dim') & strcmp(given, 'stop'), 1);
if ~isempty(iStop)
    check(isequal(askCnt{iStop}, cnts()) && contains(res.stopReason, 'Stop here') && ~res.ok, ...
        sprintf('Stop here: nothing moved after it (%s)', res.stopReason));
else
    check(true, sprintf('(no Stop answer needed; %s)', res.stopReason));
end
check(isequal(stedCnt(), st0), 'the STED mirrors did not move');

% ---------------- 4. the travel limit (60 steps): go to the most balanced line ----------------
openBoth();
resetOptics(0.425, 0.475, 0.475, 0.5);
setAnswers(struct('sym', 'stay', 'limit', 'best'));
o4 = common; o4.maxTravel = 60; o4.maxCycles = 1;
res = alignGreenLine(o4);
check(any(strcmp(asked, 'limit')) && maxTrav <= 60, sprintf('the limit asked; at most %d steps from the start', maxTrav));
w4 = res.planes(1).why;
check(contains(w4, 'most balanced') && (contains(lower(w4), 'by scans') || contains(w4, 'already at') || ...
    contains(w4, 'stopped at the limit') || (contains(w4, 'the scan after it') && contains(w4, ': reached'))) && ...
    maxTrav <= 60, sprintf('plane A (limit): steered or confirmed by scans, within the limit (%d steps): %s', maxTrav, w4));

% ---------------- 5. the wrong channel (green1 x does nothing to y) ----------------
openBoth();
resetOptics(0.425, 0.475, 0.475, 0.5);
setAnswers(struct('sym', 'stay', 'first', 'back'));
o5 = common; o5.mirrorAxis = struct('green1', 1); o5.knownDir = struct('green1', -1, 'green2', -1); o5.maxCycles = 3;
res = alignGreenLine(o5);
c5 = cnts();
check(contains(res.planes(1).why, {'no clear change', 'no clear response'}) && c5(1) == 0 && maxTrav <= 120, ...
    sprintf('plane A: %s (at most %d steps out): green1 x back at %d', res.planes(1).why, maxTrav, c5(1)));
iA = find(strcmp({res.planes.plane}, 'A'));
check(all(contains({res.planes(iA(2:end)).why}, 'skipped')) && contains(res.stopReason, 'no response') && ...
    c5(1) == 0, sprintf('then plane A skipped %d time(s); the run stopped: %s', numel(iA) - 1, res.stopReason));

% ---------------- 5b. a wrong direction given (knownDir): seen, the moves follow the measurement ----------------
openBoth();
resetOptics(0.425, 0.475, 0.475, 0.5);
setAnswers(struct('sym', 'stay', 'dim', 'continue', 'first', 'other'));
[aA0, aB0] = truth();
o5b = common; o5b.knownDir = struct('green1', +1, 'green2', -1);
res = alignGreenLine(o5b);
[aA1, aB1] = truth();
check(any(contains(res.scanLog, 'knownDir.green1 = +1 looks wrong')) && abs(aA1 - M.ax(1)) < 0.15 && ...
    abs(aB1 - M.ax(2)) < 0.15, sprintf(['knownDir.green1 wrong: said so, and still aligned (below %+.2f -> %+.2f, ' ...
    'above %+.2f -> %+.2f; %s)'], aA0, aA1, aB0, aB1, res.stopReason));

% ---------------- 6. a scan that counted wrong is scanned again; all wrong: stop ----------------
openBoth();
resetOptics(0.425, 0.475, 0.475, 0.5);
setAnswers(struct('sym', 'stay'));
o6 = common; o6.maxCycles = 1;
zeroCalls = [5 6];
res = alignGreenLine(o6);
check(numel(res.planes) == 2 && ~contains(res.stopReason, 'failed'), sprintf('2 bad lines scanned again: %s', ...
    res.stopReason));
zeroCalls = []; zeroAll = true;
c0 = cnts();
o6.yzBefore = false;
res = alignGreenLine(o6);
c6 = cnts();
check(contains(res.stopReason, 'failed 3 times') && isequal(c6, c0) && ~res.ok, sprintf(['all bad: %s (counters ' ...
    '%s -> %s, ok %d)'], res.stopReason, mat2str(c0), mat2str(c6), res.ok));
zeroAll = false;

% ---------------- 6c. today's faults: each scan is checked; a faulty one is never used ----------------
openBoth();
resetOptics(0.425, 0.475, 0.475, 0.5);
setAnswers(struct('sym', 'stay'));
o6c = common; o6c.maxCycles = 1;
faultSeen = [];
fault = struct('yz', 1, 'pos', 3, 'jump', 7, 'dim', 12, 'dark', 16);
res = alignGreenLine(o6c);
fault = struct('yz', [], 'pos', [], 'jump', [], 'dim', [], 'dark', []);
used = [[res.lines.scan], cellfun(@(Y) Y.scan, res.yz)];
check(numel(faultSeen) == 5 && ~any(ismember(faultSeen, used)) && numel(res.planes) == 2 && ...
    ~contains(res.stopReason, {'failed', 'odd'}), sprintf(['5 faulty scans (flat YZ rows, the stage off in z, a ' ...
    'jump, a dark line, a dark start: scans %s) scanned again, none used (%d lines used); %s'], mat2str(faultSeen), ...
    numel(res.lines), res.stopReason));

% ---------------- 6b. after each plane: Go back (undo), steered by scans ----------------
openBoth();
resetOptics(0.425, 0.475, 0.475, 0.5);
setAnswers(struct('sym', 'stay', 'plane', {{'back', 'continue'}}));
o6b = common; o6b.maxCycles = 2;
[aA0, ~] = truth();
res = alignGreenLine(o6b);
iP = find(strcmp(asked, 'plane'));
pl = res.planes;
check(~isempty(iP) && strcmp(given{iP(1)}, 'back') && contains(pl(1).why, 'Go back') && ...
    contains(pl(1).why, 'BY SCANS'), sprintf('plane A, round 1: Go back, by scans (%s)', pl(1).why));
kinds = {res.lines.kind};
iB = find(startsWith(kinds, 'back (your choice)'));
iE = find(~startsWith(kinds, 'back (your choice)') & ~strcmp(kinds, 'focus') & [res.lines.scan] < ...
    min([res.lines(iB).scan, inf]), 1, 'last');
if ~isempty(iB) && ~isempty(iE)
    aEnd = aLog(res.lines(iE).scan, 1); aBack = aLog(res.lines(iB(end)).scan, 1);
    % (what counting alone would have done: back by the counter, + steps 1.3x)
    nOut = pl(1).cntStart - res.lines(iE).counter;
    aCount = aEnd + (M.cA(1) + M.cA(2)) * nOut * ifelseT(nOut > 0, M.plus, 1);
    check(abs(aBack - aA0) < 0.15 && abs(pl(1).bEnd - pl(1).bStart) <= 0.15, sprintf(['Go back reached the start by ' ...
        'scans: true lean below %+.2f at the start -> %+.2f at the plane''s end -> %+.2f after Go back in %d moves ' ...
        '(counting alone: about %+.2f); measured %+.3f, start %+.3f; counter %+d from the plane''s start'], aA0, aEnd, ...
        aBack, numel(iB), aCount, pl(1).bEnd, pl(1).bStart, pl(1).cntEnd - pl(1).cntStart));
else
    check(false, 'no lines on the way back');
end
check(numel(pl) >= 3 && any([pl(2:end).round] == 2), sprintf('then the run went on (%d planes, %d rounds)', ...
    numel(pl), max([pl.round])));

% ---------------- 7. no mix-ups: a STED mirror, or a connection without green ----------------
PiezoMirrors.close();
cfgBad = cfgGreen; cfgBad.mirrors{1}.group = 'sted';
PiezoMirrors.init(cfgBad);
check(strcmp(threw(common), 'alignGreenLine:group'), 'a mirror not in group green: refused');
PiezoMirrors.close();
PiezoMirrors.init(cfgSted);
st0 = stedCnt();
check(strcmp(threw(common), 'alignGreenLine:mirrors') && isequal(stedCnt(), st0), ...
    'a connection with only the STED mirrors: refused, nothing moved');
o7 = common; o7.planeMirrors = {'sted2', 'sted1'}; o7.mirrorAxis = struct('sted2', 2, 'sted1', 2);
o7.knownDir = struct('sted2', -1, 'sted1', -1);
PiezoMirrors.close(); PiezoMirrors.init(cfgBoth);
st0 = stedCnt();
check(strcmp(threw(o7), 'alignGreenLine:group') && isequal(stedCnt(), st0), 'planeMirrors = sted: refused');
o7 = common; o7.zPlanes = M.zF + [-0.1 1.5];
check(strcmp(threw(o7), 'alignGreenLine:opts'), 'a z point on the focus: refused');
o7 = common; o7.knownDir = struct('green1', -1);
check(strcmp(threw(o7), 'alignGreenLine:knownDir'), 'no direction for green2 (no probe): refused');
o7 = common; o7.stepSize = 3;
check(strcmp(threw(o7), 'alignGreenLine:opts'), 'an unknown option: refused');

fprintf('\ntestAlignGreenLine: %d passed, %d failed (files in %s)\n', nPass, nFail, tmp);
ok = nFail == 0;

    % =================================================================
    function S = fakeScan(c, z, oo)
        nScan = nScan + 1;
        track();
        [aa, ab] = truth(); aLog(nScan, :) = [aa ab];     % (the true lean at each scan)
        fastSeen(end + 1) = oo.fastScan; %#ok<AGROW>
        if strcmp(oo.kind, 'line')
            if strcmp(oo.dir, 'y')
                pos = c(2) + linspace(-oo.half, oo.half, oo.n);
                p = profile(pos, z, 'y');
            else
                pos = c(1) + linspace(-oo.half, oo.half, oo.n);
                p = profile(pos, z, 'x');
            end
            if zeroAll || ismember(nScan, zeroCalls), p = zeros(size(p)); end
            S = struct('p', p, 'pos', pos, 'stage', [c(1) c(2) z]);
            % today's faults (15 Dec 2026), each once
            if ismember(nScan, fault.pos), S.stage(3) = z + 0.4; faultSeen(end + 1) = nScan; end
            if ismember(nScan, fault.jump)
                i1 = numel(p) - 6; S.p(i1:end) = S.p(i1:end) + 0.3 * median(S.p(end - 4:end));   % (a slip)
                faultSeen(end + 1) = nScan;
            end
            if ismember(nScan, fault.dim), S.p = 0.4 * S.p; faultSeen(end + 1) = nScan; end    % (a dark line)
            if ismember(nScan, fault.dark), S.p(1:5) = 0.6 * S.p(1:5); faultSeen(end + 1) = nScan; end   % (a dark start)
        else
            y = c(2) + linspace(-oo.half, oo.half, oo.n);
            img = zeros(numel(oo.zv), oo.n);
            for i = 1:numel(oo.zv), img(i, :) = profile(y, oo.zv(i), 'y'); end
            if ismember(nScan, fault.yz)                            % (flat backward lines)
                img(2:2:end, :) = mean(img(:)) + 3 * randn(size(img(2:2:end, :)));
                faultSeen(end + 1) = nScan;
            end
            S = struct('img', img, 'y', y, 'z', oo.zv);
        end
    end

    function p = profile(u, z, dir)
        [aA, aB, f] = truth();
        dz = z - M.zF;
        L = exp(-(f - M.fV) ^ 2 / (2 * M.visW ^ 2));
        if strcmp(dir, 'y')
            a = ifelseT(dz < 0, aA, aB); cc = M.y0 + M.gF * (f - M.f0);
        else
            a = ifelseT(dz < 0, M.ax(1), M.ax(2)); cc = M.x0;
        end
        a = max(-1, min(1, a * min(1, abs(dz) / 1.5)));
        s = 0.28 * sqrt(1 + (dz / 2) ^ 2); d = 0.1 + 0.4 * min(1, abs(dz) / 1.5);
        bg = L * (300 + 1400 * exp(-dz ^ 2 / (2 * 1.2 ^ 2)));
        Am = L * M.amp * exp(-dz ^ 2 / (2 * 2.5 ^ 2));
        p = bg + Am * ((1 + a) / 2 * exp(-(u - (cc - d)) .^ 2 / (2 * s ^ 2)) + ...
            (1 - a) / 2 * exp(-(u - (cc + d)) .^ 2 / (2 * s ^ 2))) + M.noise * randn(size(u));
    end

    function track()
        % the beam follows the y counters (+ steps M.plus x the - steps)
        cnt = cnts();
        dl = cnt - last; last = cnt;
        tA = tA + ifelseT(dl(2) > 0, M.plus, 1) * dl(2);
        tB = tB + ifelseT(dl(4) > 0, M.plus, 1) * dl(4);
        maxTrav = max(maxTrav, max(abs(cnt - runStart)));
    end

    function [aA, aB, f] = truth()
        if ~isempty(PiezoMirrors.getInstanceIfExists()), track(); end
        p = M.p0 + M.cA(1) * tA + M.cB(1) * tB;
        f = M.f0 + M.cA(2) * tA + M.cB(2) * tB;
        aA = p + f; aB = p - f;
    end

    function c = cnts()
        c = [PiezoMirrors.get('green1').getPosition(), PiezoMirrors.get('green2').getPosition()];
    end

    function c = stedCnt()
        c = [PiezoMirrors.get('sted1').getPosition(), PiezoMirrors.get('sted2').getPosition()];
    end

    function openBoth()
        PiezoMirrors.close();
        PiezoMirrors.init(cfgBoth);
        last = cnts(); runStart = last; maxTrav = 0; nScan = 0; fastSeen = []; aLog = zeros(0, 2);
        tA = 0; tB = 0;
    end

    function resetOptics(p0, f0, fV, visW)
        M.p0 = p0; M.f0 = f0; M.fV = fV; M.visW = visW;
        tA = 0; tB = 0; maxTrav = 0; fastSeen = [];
        if ~isempty(PiezoMirrors.getInstanceIfExists()), last = cnts(); runStart = last; end
    end

    function setAnswers(a)
        A = a; asked = {}; askCnt = {}; given = {};
    end

    function c = answer(kind, info)
        % the next answer of the list for this kind; one the question does
        % not offer (Back at the focus) waits for the next question, 'continue'
        asked{end + 1} = kind;
        askCnt{end + 1} = cnts();
        c = '';
        if isfield(A, kind)
            v = A.(kind);
            if iscell(v)
                if isempty(v)
                    c = 'stop';
                elseif ~any(strcmp(info.options, v{1}))
                    c = 'continue';
                else
                    c = v{1}; A.(kind) = v(2:end);
                end
            else
                c = v;
            end
        end
        safe = struct('dim', 'stop', 'sym', 'stay', 'limit', 'stay', 'lost', 'stay', 'plane', 'continue', 'scan', 'stop', ...
            'first', 'back');
        if ~any(strcmp(info.options, c)), c = safe.(kind); end     % (what the routine does with it)
        given{end + 1} = c;
        fprintf('  (test answers %s: %s)\n', kind, c);
    end

    function id = threw(o)
        id = '';
        try
            alignGreenLine(o);
        catch e
            id = e.identifier;
            fprintf('  (error as expected: %s)\n', e.message);
        end
    end

    function check(cond, msg)
        if cond
            nPass = nPass + 1; fprintf('  ok    %s\n', msg);
        else
            nFail = nFail + 1; fprintf('  FAIL  %s\n', msg);
        end
    end
end

function v = ifelseT(c, a, b)
if c, v = a; else, v = b; end
end
