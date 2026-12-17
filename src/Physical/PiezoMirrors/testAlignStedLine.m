function ok = testAlignStedLine(seed, part)
% testAlignStedLine - offline test of alignStedLine (one xy scan per plane,
% then line scans; y axis by default) with dummy mirrors and a dummy bead.
%
%   ok = testAlignStedLine();
%
% Model (per axis, like testAlignStedBead): the beam crosses the objective's
% back aperture at p (mm) and its focus sits f (um) from the pinhole; sted2
% (600 mm away, + steps 1.42x its - steps) and sted1 (200 mm, 15% stronger)
% tilt it. On the surface reflection the bead is a dark shadow (half depth
% at r = 0.6 um) with a faint bright rim (r = 1.1 um); the rim and the
% shadow's wall are brighter on one side by a = cp*(p - p*) - sign(dz)*kap*(f - f*)
% (x: cos, y: sin of the angle); the shadow sits at bead + f + lean*(p - p*)*dz;
% everything gets fainter as the focus leaves the pinhole.
% Aligned = a = 0 at both planes.

if nargin < 1 || isempty(seed), seed = 400; end
if nargin < 2 || isempty(part), part = 'all'; end
rng(seed);
nPass = 0; nFail = 0;
tmp = tempname; mkdir(tmp);
PiezoMirrors.close();
cleanup = onCleanup(@() PiezoMirrors.close());

cfg.positionFile = '';
cfg.controllers = {struct('nickname', 'sted', 'serial', 'simSted', 'dummy', true, 'stepRate', 2000)};
cfg.mirrors = { ...
    struct('name', 'sted1', 'group', 'sted', 'controller', 'sted', 'channels', [1 2], 'maxSingleMove', 2000), ...
    struct('name', 'sted2', 'group', 'sted', 'controller', 'sted', 'channels', [3 4], 'maxSingleMove', 2000, ...
        'uradPerStep', [1.42 1.0; 1.42 1.0])};   % (the model's + steps are 1.42x the - steps, like the json)
PiezoMirrors.init(cfg);
ctrl = PiezoMirrors.get('sted1').controller;

% (shift: the shadow moves 0.2 x the focus change - about 0.0004 um per
% sted2 step, as in the bead scans of 2 Dec 2026)
M = struct('p0', [0.1 0.25], 'f0', [0.1 0.3], 'g', 1.15, 'cp', 2.0, 'kap', 0.8, 'lean', 0.5, 'shift', 0.2, ...
    'bead', [-1.21 12.47], 'z0', 4959.2, 'd', 0.4, 'noise', 15, 'bg', 1500, 'depth', 0.93, 'rim', 0.15, ...
    'power', 1, 'quadB', false, 'wall', 0.3, 'rimOff', 0, 'bump', 0, ...
    'spot', 0, 'Kb', 0.4, 'rot', 0.35, 'visW', 0.9, 'fV', [0 0]);
% (spot: the bead itself, a bright spot (x the surface level) that sits
% Kb x a um from the shadow's middle, turned by rot (the image is turned
% 20 deg from the mirror axes) - the arrow; visW / fV: the brightness falls
% as the focus f leaves fV)
% (power: the laser power; quadB: at plane B the y one-sidedness is
% a + 0.12 + 3a^2 - it never reaches 0, the most balanced place is inside
% the sweep, like sted1 y on 2 Dec 2026)
th1 = [0 0]; th2 = [0 0]; last = ctrl.getPosition(1:4);
zPlanes = M.z0 + [-M.d M.d];
nScan = 0; stopAt = inf; stopKind = 'now'; vStop = [];
zeroCalls = []; zeroAll = false;     % line scans whose counting went wrong (zeros)
beadShift = @(n) [0 0];              % the bead moving in the sample, by scan number
% (most cases: y only, one cycle of plane A then plane B)
common = struct('zPlanes', zPlanes, 'centre', M.bead + [0.15 -0.1], 'scanFcn', @fakeScan, 'settle_s', 0, ...
    'outDir', '', 'live', false, 'answerFcn', @(P, rec) 'go', 'axes', 'y', 'maxCycles', 1, 'maxPasses', 1, 'symTol', 0, 'method', 'edges', 'measure', 'all', ...
    'knownDir', struct('sted1', [0 0], 'sted2', [0 0]));     % (no known direction: + first, as before 3 Dec)

if ~strcmp(part, 'arrow')     % (part = 'arrow': only the arrow scenarios at the end)

% ---------------- 1. misaligned: plane A with sted2 y, then plane B with sted1 y ----------------
[aA0, aB0] = truthA(2);
c0 = ctrl.getPosition(1:4);
v = LineAlignView('alignStedLine test', 'y');
o1 = common; o1.liveView = v; o1.outDir = tmp; o1.xyAfter = true;
res = alignStedLine(o1);
c1 = ctrl.getPosition(1:4);
pl = res.planes;
check(numel(pl) == 2 && pl(1).plane == 1 && pl(2).plane == 2 && strcmp(pl(1).mirror, 'sted2') && strcmp(pl(2).mirror, 'sted1'), ...
    sprintf('plane A with sted2, then plane B with sted1 (%s)', res.stopReason));
check(c1(1) == c0(1) && c1(3) == c0(3) && c1(2) ~= c0(2) && c1(4) ~= c0(4), ...
    sprintf('only the y axes moved: counters %s -> %s', mat2str(c0), mat2str(c1)));
if numel(pl) < 2, fprintf('(only %d plane: %s)\n', numel(pl), res.stopReason); pl(2) = pl(1); end
% (sted1 is weak at plane B in this model: its second edge may lie beyond
% maxTravel - then the balance crossed 0 and it is steered to 0)
okEdge = arrayfun(@(P) (all(P.edgesOk) || (P.target == 0 && contains(P.targetWhy, 'crossed 0'))) && ...
    abs(P.bEnd - P.target) <= 0.01 && P.done, pl);
check(all(okEdge) && all(pl(1).edgesOk), sprintf(['each plane: edges, then to the middle: A %+.3f -> %+.3f (target %+.3f, ' ...
    'edges %s), B %+.3f -> %+.3f (target %+.3f, edges %s: %s)'], pl(1).bStart, pl(1).bEnd, pl(1).target, ...
    mat2str(round(pl(1).edges)), pl(2).bStart, pl(2).bEnd, pl(2).target, mat2str(round(pl(2).edges)), pl(2).targetWhy));
[aA1, aB1] = truthA(2);
check(abs(aB1) < 0.08, sprintf('true one-sidedness at plane B after its mirror: %+.2f -> %+.2f (plane A %+.2f -> %+.2f; one cycle)', ...
    aB0, aB1, aA0, aA1));
lg = v.explainLog;
need = {'step 1/7', 'step 2/7', 'step 3/7', 'step 4/7', 'step 5/7', 'step 6/7', 'step 7/7', 'PLANE A', 'PLANE B', ...
    'sted2 y', 'sted1 y', 'DONE'};
have = cellfun(@(t) any(contains(lg, t)), need);
check(all(have), sprintf('the window explains every step (%d messages; missing: %s)', numel(lg), strjoin(need(~have), ', ')));
d = dir(fullfile(tmp, 'stedLine_*'));
want = {'plane1.png', 'plane1_xy.png', 'plane1_xyAfter.png', 'plane1_lines.png', 'plane1.mat', 'plane2.png', ...
    'plane2_lines.png', 'plane2.mat', 'summary.txt', 'scans.csv'};
okFiles = ~isempty(d) && all(cellfun(@(f) isfile(fullfile(d(1).folder, d(1).name, f)), want));
check(okFiles, ['saved: ' strjoin(want, ', ')]);
if okFiles
    rd = fullfile(d(1).folder, d(1).name);
    T = readtable(fullfile(rd, 'scans.csv'), 'Delimiter', ',');
    isL = strcmp(T.kind, 'line'); isX = ~isL;
    span = T.yTo_um(isL) - T.yFrom_um(isL);
    okCsv = height(T) == res.nScans && all(T.nx(isL) == 1 & T.ny(isL) > 70 & abs((T.ny(isL) - 1) * 0.05 - span) < 0.03 ...
        & span >= 3.6 & span <= 5) && all(T.nx(isX) == 23 & T.ny(isX) == 23) && all(T.pixelTime_ms == 5 & T.fastScan == 0) ...
        && nnz(isX) == 4;
    check(okCsv, sprintf('scans.csv: %d scans (%d xy, %d lines along y: %d points over %.2f um)', height(T), nnz(isX), ...
        nnz(isL), T.ny(find(isL, 1)), span(1)));
    L = load(fullfile(rd, 'plane1.mat'));
    check(numel(L.rec.p) == L.P.nLines && ~isempty(L.xyStart) && abs(L.xyStart.r - 0.6) < 0.15 && ...
        norm(L.xyStart.c - M.bead) < 0.5, sprintf('plane 1: middle (%.2f, %.2f), circle r %.2f um (true 0.6), %d lines kept', ...
        L.xyStart.c(1), L.xyStart.c(2), L.xyStart.r, L.P.nLines));
    nw = @(I) mean(any(I < 250, 3), 'all');
    w1 = imread(fullfile(rd, 'plane1.png')); w2 = imread(fullfile(rd, 'plane1_lines.png'));
    check(nw(w1) > 0.2 && nw(w2) > 0.03, sprintf('the pictures are not blank (window %.0f%%, lines %.0f%% non-white)', ...
        100 * nw(w1), 100 * nw(w2)));
end
try, print(v.fig, fullfile(tmp, 'window.png'), '-dpng', '-r72'); fprintf('        (window: %s)\n', fullfile(tmp, 'window.png')); catch, end
close(v.fig);

% ---------------- 2. the full order: y cycles until settled, then x, then again ----------------
resetOptics([0.25 0.25], [0.3 0.3]);
[aAy0, aBy0] = truthA(2); [aAx0, aBx0] = truthA(1);
o2 = common; o2.axes = 'yx'; o2.maxCycles = 5; o2.maxPasses = 3;
res2 = alignStedLine(o2);
[aAy, aBy] = truthA(2); [aAx, aBx] = truthA(1);
axSeq = [res2.planes.axis];
blocks = regexp(axSeq, '(y+|x+)', 'match');
firstY = numel(blocks{1}) / 2;
% (the old edges method on the whole line: with photon noise its 5% rule
% can need more than 3 passes - the order and the end result are checked)
check((startsWith(res2.stopReason, 'aligned') || contains(res2.stopReason, 'maxPasses')) && numel(blocks) >= 3 && ...
    blocks{1}(1) == 'y' && blocks{2}(1) == 'x' && firstY >= 2, sprintf(['order (edges method): %s (y %d cycles first, ' ...
    'then x, then again) - "%s"'], strjoin(blocks, ' '), firstY, res2.stopReason));
lastPass = res2.planes([res2.planes.pass] == res2.planes(end).pass);
check(~startsWith(res2.stopReason, 'aligned') || (numel(lastPass) == 4 && all([lastPass.settled])), sprintf(['when ' ...
    '"aligned": the last pass had one cycle per axis, every plane within 5%% (%s %%)'], ...
    mat2str(round(100 * [lastPass.offFrac]))));
% (resolution: the balance is ~0.17 x the one-sidedness here, so 5% = 0.01
% of balance leaves up to ~0.06 per plane, and plane B's moves shift plane A)
check(all(abs([aAy aBy aAx aBx]) < 0.1), sprintf(['true one-sidedness: y A %+.2f -> %+.2f, B %+.2f -> %+.2f; ' ...
    'x A %+.2f -> %+.2f, B %+.2f -> %+.2f (%d planes, %d scans)'], aAy0, aAy, aBy0, aBy, aAx0, aAx, aBx0, aBx, ...
    numel(res2.planes), res2.nScans));
% (the first y block may end at maxCycles here: plane B's mirror shifts plane A)
check(numel(res2.axisLog) >= 3 && all(contains(res2.axisLog, 'cycle(s)')), ...
    sprintf('axis log: %s', strjoin(res2.axisLog, ' | ')));

% ---------------- 3. STOP during pass 1: stops at once, mirrors stay ----------------
resetOptics([0.1 0.2], [0.1 0.2]);
v3 = LineAlignView('stop test', 'y');
o3 = common; o3.liveView = v3;
nScan = 0; stopAt = 4; stopKind = 'now'; vStop = v3;
res3 = alignStedLine(o3);
stopAt = inf;
cA = ctrl.getPosition(1:4);
check(contains(res3.stopReason, 'STOP') && numel(res3.planes) == 1 && nScan <= 5, ...
    sprintf('STOP after %d scans: "%s", %d plane(s)', nScan, res3.stopReason, numel(res3.planes)));
check(isequal(ctrl.getPosition(1:4), cA), 'mirrors stay where they were');
close(v3.fig);

% ---------------- 4. Finish during pass 2: this plane goes to its target, then stops ----------------
resetOptics([0.1 0.2], [0.1 0.2]);
v4 = LineAlignView('finish test', 'y');
o4 = common; o4.liveView = v4;
nScan = 0; stopAt = 9; stopKind = 'finish'; vStop = v4;
res4 = alignStedLine(o4);
stopAt = inf;
P4 = res4.planes;
check(contains(res4.stopReason, 'Finish') && numel(P4) == 1 && isfinite(P4(1).target), ...
    sprintf('Finish: "%s", %d plane, target %+.3f, end %+.3f', res4.stopReason, numel(P4), P4(1).target, P4(1).bEnd));
close(v4.fig);

% ---------------- 5. no bead in the xy scan: stops, nothing moves ----------------
resetOptics([0.1 0.2], [0.1 0.2]);
c0 = ctrl.getPosition(1:4);
nScan = 0; beadShift = @(n) [4 4];
res5 = alignStedLine(common);
beadShift = @(n) [0 0];
check(contains(res5.stopReason, 'no bead shadow') && isequal(ctrl.getPosition(1:4), c0) && ~res5.ok, ...
    sprintf('no bead: "%s", counters unchanged', res5.stopReason));

% ---------------- 6. some lines lose count (zeros): scanned again, not used ----------------
resetOptics([0.1 0.2], [0.1 0.2]);
nScan = 0; zeroCalls = [3 7 8];
o6 = common; o6.outDir = fullfile(tmp, 's6'); mkdir(o6.outDir);
res6 = alignStedLine(o6);
zeroCalls = [];
d6 = dir(fullfile(o6.outDir, 'stedLine_*'));
T6 = readtable(fullfile(d6(1).folder, d6(1).name, 'scans.csv'), 'Delimiter', ',');
nNot = nnz(strcmp(T6.status, 'not used'));
check(nNot == 3 && isempty(strfind(res6.stopReason, 'incomplete')) && numel(res6.planes) == 2, ...
    sprintf('3 lines with zeros scanned again (%d "not used" in scans.csv), run finished: %s', nNot, res6.stopReason));

% ---------------- 7. lines always lose count: stops, nothing moved ----------------
resetOptics([0.1 0.2], [0.1 0.2]);
nScan = 0; zeroAll = true;
c0 = ctrl.getPosition(1:4);
res7 = alignStedLine(common);
zeroAll = false;
check(contains(res7.stopReason, 'line scan incomplete') && isequal(ctrl.getPosition(1:4), c0) && ~res7.ok, ...
    sprintf('always zeros: "%s", counters unchanged', res7.stopReason));

% ---------------- 8. the shadow jumps along the line (another bead): stops ----------------
resetOptics([0.1 0.2], [0.1 0.2]);
nScan = 0; beadShift = @(n) [0 0.9] * (n >= 6);
res8 = alignStedLine(common);
beadShift = @(n) [0 0];
check(contains(res8.stopReason, 'jumped') && ~res8.ok, sprintf('shadow jumped 0.9 um: "%s"', res8.stopReason));

% ---------------- 8b. the shadow drifts slowly along the line: the line follows, then stops at maxShift ----------------
resetOptics([0.1 0.2], [0.1 0.2]);
nScan = 0; beadShift = @(n) [0 0.12] * max(0, n - 2);
o8 = common; o8.outDir = fullfile(tmp, 's8'); mkdir(o8.outDir);
res8b = alignStedLine(o8);
beadShift = @(n) [0 0];
nFollow = nnz(contains(res8b.scanLog, 'the line follows the shadow'));
check(contains(res8b.stopReason, 'from the xy scan''s middle') && nFollow >= 2 && ~res8b.ok, ...
    sprintf('slow drift: the line followed %d times, then "%s"', nFollow, res8b.stopReason));

% ---------------- 9. axis x: lines along x, only the x axes move ----------------
resetOptics([0.25 0.1], [0.3 0.1]);
c0 = ctrl.getPosition(1:4);
o9 = common; o9.axis = 'x';
res9 = alignStedLine(o9);
c9 = ctrl.getPosition(1:4);
[aAx, aBx] = truthA(1);
check(numel(res9.planes) == 2 && c9(2) == c0(2) && c9(4) == c0(4) && all([res9.planes.done]) && abs(aBx) < 0.08, ...
    sprintf('axis x: only x moved (%s -> %s), planes done, plane B one-sidedness %+.2f (A %+.2f)', mat2str(c0), ...
    mat2str(c9), aBx, aAx));

% ---------------- 10. the question before the move: back / stay ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
o10 = common; o10.answerFcn = @(P, rec) 'back';
res10 = alignStedLine(o10);
P10 = res10.planes;
check(numel(P10) == 2 && all(strcmp({P10.choice}, 'back')) && all(abs([P10.bEnd] - [P10.bStart]) <= 0.012), ...
    sprintf('answer "back": balance back to the start: A %+.3f -> %+.3f, B %+.3f -> %+.3f', P10(1).bStart, P10(1).bEnd, ...
    P10(min(2, end)).bStart, P10(min(2, end)).bEnd));
resetOptics([0.1 0.25], [0.1 0.3]);
o11 = common; o11.answerFcn = @(P, rec) 'stay';
res11 = alignStedLine(o11);
nMid = nnz(contains(res11.scanLog, 'to-mid'));
check(numel(res11.planes) == 2 && all(strcmp({res11.planes.choice}, 'stay')) && nMid == 0, ...
    sprintf('answer "stay": no move to the middle (%d lines "to-mid")', nMid));

% ---------------- 11. the question in the window: the "Go" button (clicked by a timer) ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
v12 = LineAlignView('ask test', 'y');
o12 = common; o12.liveView = v12; o12.answerFcn = [];
tm = timer('StartDelay', 0.5, 'Period', 0.3, 'ExecutionMode', 'fixedSpacing', 'TimerFcn', @(~, ~) v12.setAnswer(1));
start(tm);
res12 = alignStedLine(o12);
stop(tm); delete(tm);
asked = nnz(contains(v12.explainLog, 'to the middle?'));
check(numel(res12.planes) == 2 && all(strcmp({res12.planes.choice}, 'go')) && all([res12.planes.done]) && asked >= 2, ...
    sprintf('window question answered with the Go button: %d questions, both planes went to the middle', asked));
close(v12.fig);

% ---------------- 12. "Go, and don't ask again": asked once, then it goes on its own ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
nAsked = 0;
o13 = common; o13.maxCycles = 2; o13.answerFcn = @answerGoAll;
res13 = alignStedLine(o13);
check(nAsked == 1 && numel(res13.planes) >= 3 && all(strcmp({res13.planes.choice}, 'go')), ...
    sprintf('"Go, don''t ask again": asked %d time(s) in %d planes, all went to the middle', nAsked, numel(res13.planes)));

% ---------------- 13. no edge, no 0 crossing: it goes to the most balanced line (by the counter) ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
M.quadB = true;
res14 = alignStedLine(common);
M.quadB = false;
P14 = res14.planes(min(2, end));
toMid = nnz(contains(res14.scanLog, 'plane B to-mid'));
L14 = res14.scanLog(contains(res14.scanLog, 'plane B pass-'));
check(numel(res14.planes) == 2 && contains(P14.targetWhy, 'most balanced line') && toMid >= 1 && ...
    abs(P14.bEnd - P14.target) <= 0.015, sprintf(['no 0 crossing at plane B: "%s"; moved there (%d line(s) "to-mid"), ' ...
    'balance %+.3f (target %+.3f, start %+.3f), %d lines on pass 2'], P14.targetWhy, toMid, P14.bEnd, P14.target, ...
    P14.bStart, numel(L14)));

% ---------------- 14. Pause: the laser power is doubled by hand, the run goes on ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
v15 = LineAlignView('pause test', 'y');
o15 = common; o15.liveView = v15; o15.settle_s = 0.05;
pauseStep = 0;
tm = timer('StartDelay', 0.3, 'Period', 0.2, 'ExecutionMode', 'fixedSpacing', 'TimerFcn', @(~, ~) pauseClicker(v15));
start(tm);
res15 = alignStedLine(o15);
stop(tm); delete(tm);
M.power = 1;
ratio15 = NaN;
if ~isempty(res15.powerLog), tok = regexp(res15.powerLog{1}, '([\d.]+)x as deep', 'tokens', 'once'); ratio15 = str2double(tok{1}); end
check(numel(res15.powerLog) == 1 && abs(ratio15 - 2) < 0.25 && numel(res15.planes) == 2 && all([res15.planes.done]), ...
    sprintf('Pause, power x2 by hand, Continue: "%s"; both planes went to the middle', strjoin(res15.powerLog, ' | ')));
close(v15.fig);

% ---------------- 15. very symmetric at the start: stays, next plane (symTol on) ----------------
resetOptics([0.1 0], [0.1 0]);
c0 = ctrl.getPosition(1:4);
o16 = common; o16.symTol = 0.005; o16.axes = 'yx'; o16.maxCycles = 2; o16.maxPasses = 2;
o16.symAnswerFcn = @(P, rec) 'stay';
nScan = 0;
res16 = alignStedLine(o16);
c16 = ctrl.getPosition(1:4);
P16 = res16.planes([res16.planes.axis] == 'y');
check(~isempty(P16) && all(strcmp({P16.choice}, 'symmetric')) && all([P16.settled]) && c16(2) == c0(2) && c16(4) == c0(4) ...
    && all([P16.nLines] == 1), sprintf(['very symmetric y at the start, answer "stay": %d y plane(s) stayed ("%s"), ' ...
    'y counters unchanged, 1 line kept each (2 scanned); run: "%s"'], numel(P16), P16(1).targetWhy, res16.stopReason));

% ---------------- 16. very symmetric at the start, answer "continue": the search goes on ----------------
resetOptics([0.1 0], [0.1 0]);
o17 = common; o17.symTol = 0.005; o17.symAnswerFcn = @(P, rec) 'continue';
res17 = alignStedLine(o17);
P17 = res17.planes;
check(numel(P17) == 2 && ~any(strcmp({P17.choice}, 'symmetric')) && all([P17.nLines] > 3), ...
    sprintf('very symmetric, answer "continue": the search went on (%s lines; choices %s)', mat2str([P17.nLines]), ...
    strjoin({P17.choice}, ', ')));

% ================= the default: the bead's own balance, approach (no sweeps) =================
% (the model's shadow floor carries the bead's one-sidedness - 0.05 of it, as
% on 2 Dec 2026 where the bead balance spanned about +-0.5)
M.wall = 0.05;
newOpts = common; newOpts.method = 'approach'; newOpts.measure = 'core'; newOpts.symTol = [];
newOpts.symAnswerFcn = @(P, rec) 'stay';

% ---------------- 17. approach: straight to the bead's zero, small steps near it ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
v18 = LineAlignView('approach test', 'y');
o18 = newOpts; o18.liveView = v18; o18.outDir = fullfile(tmp, 's18'); mkdir(o18.outDir);
res18 = alignStedLine(o18);
[aA18, aB18] = truthA(2);
P18 = res18.planes;
L18 = load(fullfile(res18.outDir, 'plane1.mat'));
st18 = abs(diff(L18.rec.cnt));
check(numel(P18) == 2 && all(strcmp({P18.choice}, 'symmetric')) && all(abs([P18.bEnd]) <= 0.02) && abs(aB18) < 0.1 && ...
    all([P18.nLines] <= 16), sprintf(['approach: bead balance A %+.3f -> %+.3f (%d lines), B %+.3f -> %+.3f (%d lines); ' ...
    'true one-sidedness B %+.2f; plane A steps %s'], P18(1).bStart, P18(1).bEnd, P18(1).nLines, P18(2).bStart, ...
    P18(2).bEnd, P18(2).nLines, aB18, mat2str(st18')));
check(st18(end) <= st18(max(1, end - 2)) && min(st18) <= 20, sprintf('smaller steps near the zero (last steps %s)', ...
    mat2str(st18(max(1, end - 3):end)')));
fc18 = mean(L18.rec.core, 2); fc18 = fc18(isfinite(fc18));
check(numel(fc18) >= 3 && max(fc18) - min(fc18) < 1e-9 && abs(fc18(1) - L18.xyStart.c(2)) < 1e-9, sprintf(['fixed middle: every line of plane A folded at the xy circle''s middle y %.3f (%d lines; the shadow''s own centre moved %.3f..%.3f)'], ...
    L18.xyStart.c(2), numel(fc18), min(L18.rec.xc), max(L18.rec.xc)));
check(isfile(fullfile(res18.outDir, 'results.png')) && contains(res18.summary, 'real tilt of sted2') && ...
    contains(res18.summary, 'moveBy'), 'results.png saved; summary gives each mirror''s real tilt and the steps that undo it');
close(v18.fig);

% ---------------- 18. two zeros: the background (rim) has its own; the bead's wins ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
M.rimOff = 0.5;                       % the rim is one-sided by itself: the whole line's zero moves away
res19 = alignStedLine(newOpts);
[~, aB19] = truthA(2);
resetOptics([0.1 0.25], [0.1 0.3]);
oAll = common; oAll.method = 'approach'; oAll.measure = 'all';
res19b = alignStedLine(oAll);
[~, aB19b] = truthA(2);
M.rimOff = 0;
check(abs(aB19) < 0.1 && abs(aB19b) > 2 * abs(aB19), sprintf(['two zeros: aligned on the bead, true one-sidedness ' ...
    'B %+.2f; on the whole line it would end at %+.2f'], aB19, aB19b));

% ---------------- 19. the full protocol (y until settled, then x, again) on the bead + the results figure ----------------
resetOptics([0.25 0.25], [0.3 0.3]);
o20 = newOpts; o20.axes = 'yx'; o20.maxCycles = 5; o20.maxPasses = 3; o20.outDir = fullfile(tmp, 's20'); mkdir(o20.outDir);
o20.symAnswerFcn = @(P, rec) 'stayall';
res20 = alignStedLine(o20);
[aAy, aBy] = truthA(2); [aAx, aBx] = truthA(1);
img20 = imread(fullfile(res20.outDir, 'results.png'));
check(startsWith(res20.stopReason, 'aligned') && all(abs([aAy aBy aAx aBx]) < 0.1) && size(img20, 2) > 1200, ...
    sprintf(['full protocol on the bead: "%s"; true one-sidedness y %+.2f / %+.2f, x %+.2f / %+.2f; %d planes, %d scans; ' ...
    'results.png %dx%d'], res20.stopReason, aAy, aBy, aAx, aBx, numel(res20.planes), res20.nScans, size(img20, 2), size(img20, 1)));

% ================= auto (the default): the outside first, the bead once its bump is seen =================
% ---------------- 20. the rim has its own zero; the bead's bump appears near the bead's zero ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
M.bump = 0.1; M.rimOff = 0.15;
oAuto = common; oAuto.method = 'approach'; oAuto.measure = 'auto'; oAuto.symTol = [];
oAuto.symAnswerFcn = @(P, rec) 'stay';
oAuto.outDir = fullfile(tmp, 'sAuto'); mkdir(oAuto.outDir);
oA20 = oAuto; oA20.beadBoth = false;        % (the bead's own zero: the inside only, before 3 Dec 2026)
res21 = alignStedLine(oA20);
[~, aB21] = truthA(2);
P21 = res21.planes;
recB = loadRec(res21, 2);
check(numel(P21) == 2 && all(strcmp({P21.choice}, 'symmetric')) && abs(aB21) < 0.1 && ~isempty(recB) && ...
    any(recB.mode == 1) && recB.mode(end) == 2, sprintf(['auto: plane B used the outside first, then the bead (modes %s); ' ...
    'ended very symmetric on the bead, true one-sidedness %+.2f (the rim''s own zero is elsewhere)'], ...
    mat2str(recB.mode'), aB21));

% ---------------- 20b. beadBoth (default, 3 Dec 2026): once the bead is seen, the inside AND the outside ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
M.bump = 0.1; M.rimOff = 0.15;
res21b = alignStedLine(oAuto);
recB = loadRec(res21b, 2);
okB = false; dMean = NaN;
if ~isempty(recB) && isfield(recB, 'bCore') && isfield(recB, 'bOuter')
    i2 = find(recB.mode == 2 & isfinite(recB.b) & isfinite(recB.bCore) & isfinite(recB.bOuter));
    if ~isempty(i2)
        dMean = max(abs(recB.b(i2) - (recB.bCore(i2) + recB.bOuter(i2)) / 2));
        okB = dMean < 1e-9 && strcmp(res21b.planes(end).choice, 'symmetric');
    end
end
check(okB, sprintf(['beadBoth: the bead''s lines judged by the mean of the inside and the outside (largest ' ...
    'difference %.1g), ended %s'], dMean, ifelseT(isempty(res21b.planes), '-', res21b.planes(end).choice)));

% ---------------- 21. no bead bump at all: the outside all the way ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
M.bump = 0; M.rimOff = 0;
res22 = alignStedLine(oAuto);
[~, aB22] = truthA(2);
recB = loadRec(res22, 2);
check(numel(res22.planes) == 2 && ~isempty(recB) && all(recB.mode == 1) && abs(aB22) < 0.12, ...
    sprintf('auto without a bead bump: the outside all the way (%d lines), true one-sidedness %+.2f', numel(recB.mode), aB22));

% ---------------- 22. the full protocol in auto with the bump ----------------
resetOptics([0.25 0.25], [0.3 0.3]);
M.bump = 0.08;
o23 = oAuto; o23.axes = 'yx'; o23.maxCycles = 5; o23.maxPasses = 3; o23.symAnswerFcn = @(P, rec) 'stayall';
res23 = alignStedLine(o23);
[aAy, aBy] = truthA(2); [aAx, aBx] = truthA(1);
% ("aligned" needs one whole pass where nothing moves: plane B's last small
% move can leave plane A just outside 5% - then it ends at maxPasses)
check((startsWith(res23.stopReason, 'aligned') || contains(res23.stopReason, 'maxPasses')) && ...
    all(abs([aAy aBy aAx aBx]) < 0.1), sprintf(['auto, full protocol: ' ...
    '"%s"; true one-sidedness y %+.2f / %+.2f, x %+.2f / %+.2f; %d planes, %d scans'], res23.stopReason, aAy, aBy, ...
    aAx, aBx, numel(res23.planes), res23.nScans));

% ---------------- 23. yes ("Stay here, next plane") twice in a row on an axis: on to the next axis / pass ----------------
resetOptics([0.25 0.25], [0.3 0.3]);
o24 = oAuto; o24.axes = 'yx'; o24.maxCycles = 5; o24.maxPasses = 3; o24.symAnswerFcn = @(P, rec) 'stay';
res24 = alignStedLine(o24);
P24 = res24.planes;
p1 = P24([P24.pass] == 1);
blocks1 = regexp([p1.axis], '(y+|x+)', 'match');
yesLog = contains(res24.axisLog, 'you said yes 2 times in a row');
check(numel(blocks1) == 2 && all(cellfun(@numel, blocks1) == 2) && any(yesLog) && ...
    (startsWith(res24.stopReason, 'aligned') || contains(res24.stopReason, 'maxPasses')) && max([P24.pass]) >= 2, ...
    sprintf(['yes twice in a row: pass 1 = %s (one cycle per axis), then pass %d; axis log: %s; "%s"'], ...
    strjoin(blocks1, ' '), max([P24.pass]), strjoin(res24.axisLog, ' | '), res24.stopReason));
M.bump = 0; M.wall = 0.3;

end     % (part)

% ================= the arrow in fine xy scans ('arrowxy'): the shadow's middle -> the bead =================
% (in the model a + step moves the bead toward + - the opposite of the real
% mirrors: knownDir -1)
M.wall = 0.05; M.spot = 0.6;
oArr = common; oArr.assess = 'arrowxy'; oArr.method = 'approach'; oArr.measure = 'core'; oArr.symTol = [];
oArr.knownDir = struct('sted1', [-1 -1], 'sted2', [-1 -1]);
oArr.symAnswerFcn = @(P, rec) 'stay'; oArr.axes = 'yx'; oArr.maxCycles = 5; oArr.maxPasses = 3;

% ---------------- 24. the arrow, both planes, both axes at once ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
c0 = ctrl.getPosition(1:4);
[aAy0, aBy0] = truthA(2); [aAx0, aBx0] = truthA(1);
v25 = LineAlignView('arrow test', 'y');
oA1 = oArr; oA1.liveView = v25; oA1.outDir = fullfile(tmp, 'sArrow'); mkdir(oA1.outDir);
res25 = alignStedLine(oA1);
c25 = ctrl.getPosition(1:4);
[aAy, aBy] = truthA(2); [aAx, aBx] = truthA(1);
P25 = res25.planes;
csv25 = fileread(fullfile(res25.outDir, 'scans.csv'));
check(~isempty(P25) && all(strcmp({P25.assess}, 'arrow')) && all(c25 ~= c0) && all(abs([aAy aBy aAx aBx]) < 0.15) && ...
    (startsWith(res25.stopReason, 'aligned') || contains(res25.stopReason, 'maxPasses')), sprintf(['the arrow: "%s"; ' ...
    'true one-sidedness x A %+.2f -> %+.2f, B %+.2f -> %+.2f; y A %+.2f -> %+.2f, B %+.2f -> %+.2f; all 4 axes moved ' ...
    '(%s -> %s); %d planes, %d scans'], res25.stopReason, aAx0, aAx, aBx0, aBx, aAy0, aAy, aBy0, aBy, mat2str(c0), ...
    mat2str(c25), numel(P25), res25.nScans));
check(isfile(fullfile(res25.outDir, 'results_arrow.png')) && isfile(fullfile(res25.outDir, 'plane1_arrow.png')) && ...
    contains(csv25, 'arrowX_um') && contains(res25.summary, 'THE ARROW') && all([P25.axis] == 'y'), sprintf(['arrow ' ...
    'files: results_arrow.png, plane1_arrow.png, scans.csv with the arrow; summary: %s'], P25(1).resultLine));
nPr = zeros(1, numel(P25));
for kk = 1:numel(P25)
    Lk = load(fullfile(res25.outDir, sprintf('plane%d.mat', kk)));
    nPr(kk) = nnz(Lk.arec.kind == 1);
end
check(numel(nPr) >= 3 && nPr(1) >= 2 && all(nPr(3:end) == 0), sprintf(['the first visit of each plane probes, ' ...
    'later visits use what was learned: probe scans per plane %s'], mat2str(nPr)));
close(v25.fig);

% ================= the arrow on the lines ('arrow'): the bead - the middle, one axis at a time =================
% ---------------- 25. no bead spot: the inside balance all the way ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
M.spot = 0;
oA2 = oArr; oA2.assess = 'arrow'; oA2.axes = 'y'; oA2.maxCycles = 1; oA2.maxPasses = 1;
res26 = alignStedLine(oA2);
recB26 = loadRec(res26, 2);
check(numel(res26.planes) == 2 && all(strcmp({res26.planes.assess}, 'line')) && all([res26.planes.nLines] > 1) && ...
    (isempty(recB26) || all(recB26.mode == 2)), sprintf(['the arrow, no bead on the lines: the inside balance all the ' ...
    'way (%s)'], strjoin({res26.planes.resultLine}, ' | ')));

% ---------------- 26. the arrow on the lines: y blocks, then x, until settled ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
M.spot = 0.25;       % (on the real lines the bead stood ~0.25 x the surface above the shadow's floor, 3 Dec 2026)
[aAy0, aBy0] = truthA(2); [aAx0, aBx0] = truthA(1);
v27 = LineAlignView('line arrow test', 'y');
oA3 = oArr; oA3.assess = 'arrow'; oA3.liveView = v27; oA3.outDir = fullfile(tmp, 'sLineArrow'); mkdir(oA3.outDir);
res27 = alignStedLine(oA3);
[aAy, aBy] = truthA(2); [aAx, aBx] = truthA(1);
P27 = res27.planes;
csv27 = fileread(fullfile(res27.outDir, 'scans.csv'));
rec1 = loadRec(res27, 1);
check(~isempty(P27) && any(strcmp({P27.assess}, 'arrow')) && all(abs([aAy aBy aAx aBx]) < 0.15) && ...
    ~contains(csv27, ',fine,') && any([P27.axis] == 'x') && any([P27.axis] == 'y') && ...
    (startsWith(res27.stopReason, 'aligned') || contains(res27.stopReason, 'maxPasses')), sprintf(['the arrow on the ' ...
    'lines: "%s"; true one-sidedness x A %+.2f -> %+.2f, B %+.2f -> %+.2f; y A %+.2f -> %+.2f, B %+.2f -> %+.2f; ' ...
    'axes %s; judged by %s; no fine xy scans'], res27.stopReason, aAx0, aAx, aBx0, aBx, aAy0, aAy, aBy0, aBy, [P27.axis], ...
    strjoin(unique({P27.assess}), ' / ')));
% the first move went the known way (knownDir -1 in the model: the bead on
% the + side -> - steps; the inside balance below 0 -> - steps)
ok1 = false; txt1 = 'no record';
if ~isempty(rec1) && numel(rec1.b) >= 2
    want = ifelseT(rec1.mode(1) == 3, sign(rec1.b(1)) * -1, -sign(rec1.b(1)) * -1);
    mv = rec1.cnt(2) - rec1.cnt(1);
    ok1 = sign(mv) == want;
    txt1 = sprintf('%s %+.3f, first move %+d steps, then %+.3f', ifelseT(rec1.mode(1) == 3, 'arrow', 'inside balance'), ...
        rec1.b(1), mv, rec1.b(2));
end
check(ok1, sprintf('the first move goes the known way (knownDir): plane A %s', txt1));
close(v27.fig);

% ---------------- 27. the arrow: too dim this way - undone, then back to the start ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
M.spot = 0.6;
M.fV = [0.1 0.3]; M.visW = 0.08;       % (the brightest place is the start; aligning dims it)
oA4 = oA2; oA4.assess = 'arrowxy'; oA4.answerFcn = @(P, r) 'back';
res28 = alignStedLine(oA4);
M.fV = [0 0]; M.visW = 0.9;
P28 = res28.planes;
dimP = P28(contains({P28.why}, 'too dim'));
check(~isempty(dimP) && strcmp(dimP(1).choice, 'back') && all(abs(dimP(1).tiltXY) < 3), sprintf(['too dim: "%s"; ' ...
    'your answer back: the tilt from the plane''s start x %+.1f, y %+.1f urad'], ifelseT(isempty(dimP), '-', ...
    ifelseT(isempty(dimP), '', dimP(1).why)), ifelseT(isempty(dimP), NaN, dimP(1).tiltXY(1)), ...
    ifelseT(isempty(dimP), NaN, dimP(1).tiltXY(2))));

% ---------------- 28. the arrow with Pause: the power doubled by hand ----------------
resetOptics([0.1 0.25], [0.1 0.3]);
v29 = LineAlignView('arrow pause test', 'y');
oA5 = oA2; oA5.assess = 'arrowxy'; oA5.liveView = v29; oA5.settle_s = 0.05;
pauseStep = 0;
tm = timer('StartDelay', 0.3, 'Period', 0.2, 'ExecutionMode', 'fixedSpacing', 'TimerFcn', @(~, ~) pauseClicker(v29));
start(tm);
res29 = alignStedLine(oA5);
stop(tm); delete(tm);
M.power = 1;
ratio29 = NaN;
if ~isempty(res29.powerLog)
    tok = regexp(res29.powerLog{1}, '([\d.]+)x as bright', 'tokens', 'once');
    if ~isempty(tok), ratio29 = str2double(tok{1}); end
end
check(numel(res29.powerLog) == 1 && abs(ratio29 - 2) < 0.3 && ~any(contains({res29.planes.why}, 'too dim')), ...
    sprintf('arrow + Pause, power x2: "%s"; no false "too dim"', strjoin(res29.powerLog, ' | ')));
close(v29.fig);
M.spot = 0; M.wall = 0.3;

fprintf('\n%d passed, %d failed\n', nPass, nFail);
ok = nFail == 0;
if ok, fprintf('ALL CHECKS PASSED\n'); end

    % ----------------------------------------------------------------
    function pauseClicker(v)
        % press Pause once; when the run waits: double the power, press Continue
        if pauseStep == 0
            v.togglePause(); pauseStep = 1;
        elseif pauseStep == 1 && v.paused
            M.power = 2; v.togglePause(); pauseStep = 2;
        end
    end

    function c = answerGoAll(~, ~)
        nAsked = nAsked + 1;
        c = 'goall';
    end

    function S = fakeScan(c, z, oo)
        nScan = nScan + 1;
        if nScan >= stopAt && ~isempty(vStop), vStop.requestStop(stopKind); end
        track();
        dz = z - M.z0;
        a = zeros(1, 2); cxy = zeros(1, 2); vis = 1;
        for ax = 1:2
            p = pNow(ax); f = fNow(ax);
            a(ax) = max(-0.95, min(0.95, M.cp * p - sign(dz) * M.kap * f));
            cxy(ax) = M.bead(ax) + M.shift * f + M.lean * p * dz;
            vis = vis * exp(-(f - M.fV(ax))^2 / (2 * M.visW^2));
        end
        cxy = cxy + beadShift(nScan);
        if M.quadB && dz > 0, a(2) = a(2) + 0.12 + 3 * a(2)^2; end
        hw = oo.window / 2;
        xv = c(1) + linspace(-hw(1), hw(1), oo.points(1));
        yv = c(2) + linspace(-hw(2), hw(2), oo.points(2));
        [X, Y] = meshgrid(xv, yv);
        R = hypot(X - cxy(1), Y - cxy(2));
        cphi = (X - cxy(1)) ./ max(R, 1e-9); sphi = (Y - cxy(2)) ./ max(R, 1e-9);
        side = 1 + a(1) * cphi + a(2) * sphi;
        shadow = M.depth * exp(-log(2) * (R / 0.6).^4) .* (1 - M.wall * (side - 1));
        rim = M.rim * exp(-(R - 1.1).^2 / (2 * 0.25^2)) .* (side + M.rimOff * sphi);
        % the bead's own reflection: a small bump in the middle of the shadow,
        % clear only when the bead is near symmetric (it slides to one side
        % and fades as it gets one-sided, as on 2 Dec 2026)
        aa = hypot(a(1), a(2));
        bmp = M.bump * exp(-aa^2 / (2 * 0.3^2)) * exp(-((X - cxy(1) - 0.15 * a(1)).^2 + (Y - cxy(2) - 0.15 * a(2)).^2) ...
            / (2 * 0.1^2));
        spot = 0;
        if M.spot > 0
            Rr = [cos(M.rot) -sin(M.rot); sin(M.rot) cos(M.rot)];
            sp = cxy + (M.Kb * Rr * a(:))';
            spot = M.spot * (1 - 0.3 * min(1, aa)) * exp(-((X - sp(1)).^2 + (Y - sp(2)).^2) / (2 * 0.09^2));
        end
        sig = M.power * vis * M.bg * (1 - shadow + rim + bmp + spot);
        img = sig + M.noise * sqrt(max(sig, 0) / M.bg) .* randn(size(X));   % photon noise: less where it is dark
        img = max(img, 1);
        isLine = any(oo.points == 1);
        if isLine && (zeroAll || ismember(nScan, zeroCalls))
            img(2:2:end) = 0;               % counting out of step: every other point 0
        end
        S = struct('img', img, 'xv', xv, 'yv', yv, 'z', z);
    end

    function p = pNow(ax)
        p = M.p0(ax) + (600 * th2(ax) - 200 * M.g * th1(ax)) * 1e-6;
    end

    function f = fNow(ax)
        f = M.f0(ax) + 1.8e-3 * (th2(ax) - M.g * th1(ax));
    end

    function track()
        % the beam follows the counters (sted2 + steps 1.42x its - steps)
        cnt = ctrl.getPosition(1:4);
        dl = cnt - last; last = cnt;
        for ax = 1:2
            d2 = dl(2 + ax); d1 = dl(ax);
            th2(ax) = th2(ax) + ifelseT(d2 > 0, 1.42, 1.0) * d2;
            th1(ax) = th1(ax) + d1;
        end
    end

    function [aA, aB] = truthA(ax)
        track();
        aA = M.cp * pNow(ax) + M.kap * fNow(ax);
        aB = M.cp * pNow(ax) - M.kap * fNow(ax);
    end

    function resetOptics(p0, f0)
        th1 = [0 0]; th2 = [0 0]; last = ctrl.getPosition(1:4);
        M.p0 = p0; M.f0 = f0;
    end

    function check(cond, msg)
        if cond
            nPass = nPass + 1; fprintf('  ok    %s\n', msg);
        else
            nFail = nFail + 1; fprintf('  FAIL  %s\n', msg);
        end
    end
end

function rec = loadRec(res, k)
% the lines of plane k of a run (from its plane<k>.mat)
rec = [];
f = fullfile(res.outDir, sprintf('plane%d.mat', k));
if ~isempty(res.outDir) && isfile(f), L = load(f); rec = L.rec; end
end

function v = ifelseT(c, a, b)
if c, v = a; else, v = b; end
end
