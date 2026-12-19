function res = alignGreenLine(opts)
% alignGreenLine - align the GREEN beam with stage scans: make the YZ scan
% straight (y like x) from the y symmetry at 2 z points. GREEN ONLY: it
% loads and moves only mirrors of the group 'green' (green1, green2) and uses
% no STED code (15 Dec 2026, the user: separate codes for green and STED).
%
%   res = alignGreenLine(struct('zFocus', 4898.89, 'zPlanes', [4897.39 4900.39], ...
%       'centre', [3326.80 728.76]));
%
% Put the stage on the green spot first (the bright spot of the xy scan at
% the focus), the green laser on, the STED off.
%
% The 2 z points: plane A = zPlanes(1) with mirror planeMirrors{1} (green1),
% plane B = zPlanes(2) with planeMirrors{2} (green2); one mirror per plane,
% one mirror axis (mirrorAxis: the axis that moves the spot along y, 2 = the
% json's y channel; not yet checked on the setup). A round = plane A, then
% plane B. Before the first round and after every round: one YZ scan, so you
% see the whole shape (greenYZBalance reads it).
%
% EVERY LINE IS PLACED BY AN XY SCAN FIRST (the user, 16 Dec 2026): before
% a line at any z (the focus or a plane), an xy scan at that z (xyHalf 1.2
% um, xyPoints 25 x 25, fast) around the middle seen there last; its middle
% is found (greenRingCentre: a filled spot near the focus, a ring - a circle,
% often brighter on one side - away from it); then the line goes THROUGH
% that middle: a y line at the middle's x, centred on its y (shifted only as
% far as needed to keep the fold window inside the line); an x line at the
% middle's y. The window shows the xy scans with the middle found (+), the
% focus spot's middle (x) and where the line will go (dashed).
%
% One plane:
%   1. a y line through the focus (zFocus): the spot's centre = the fold
%      centre for the plane line, and the light at the focus (the film's
%      level) for the brightness check. The lines follow the spot if it moved.
%      Scanned again after EVERY mirror move, before the plane line: the
%      spot moves with the mirror, and a fold from before the move makes the
%      wrong direction look right (seen in the test model).
%   2. a y line at the plane: its balance (greenLineBalance) = sum(left -
%      right) / sum(|left| + |right|) within 1.2 um of the fold centre;
%      + = more light on the - y side. On 15 Dec 2026 (16:44 scans) it was
%      +0.97 at 1.5 um below the focus in YZ; the same fold in XZ gave
%      +0.07..+0.32 (a narrow streak is sensitive to the fold centre), so
%      "y like x" = the TARGET of each plane is the x balance at that plane:
%      at the start of the run (targetFromX, true) the same lines are scanned
%      along x (a focus line, then each plane) - or give target [tA tB].
%   3. already within tolB (0.1) of the target: the mirror does not move.
%   4. NO PROBE (the user, 15 Dec 2026). The direction of each mirror is
%      given (knownDir, REQUIRED: +1 = a + step lowers the balance at its
%      plane, i.e. moves the light there toward +y relative to the spot at
%      the focus; -1 = toward -y). The first moves: step (20) steps at a
%      time toward the target, each followed by a focus line and a plane
%      line, until the balance has clearly changed since the plane's start
%      (clearB 0.08, or 3x the noise; a repeat must agree), or the trend
%      over all the first moves is clear (a straight line through every
%      reading: at least 3 positions, t >= 4, at least clearB in all) - that
%      change gives the balance per step. If it went AWAY from the target (and one
%      more step confirms it - a noise blip does not), knownDir looks wrong:
%      it says so and the moves follow the measured direction.
%      No clear change after maxFirst (100) steps: it ASKS - another 100
%      steps / back, and try the other way / back to the plane's start (both
%      backs by the counter: the balance can't guide there). Near +-1 (most
%      of the light on one side) steps toward that side change little: then
%      the question says the direction given may be wrong. Back without a
%      clear change: the plane is skipped in later rounds (wrong channel?
%      see mirrorAxis). Later rounds use the measured rate.
%   5. moves toward the target: gain (80%) of the way the measured rate
%      predicts, minStep..maxStep (1..50) steps, at most maxMoves (10) moves;
%      no progress toward the target over 3 moves: the plane stops there
%      (no real change since the plane's start: back by the counter, "wrong
%      channel?").
%      The first visit of a plane measures 3 times (a focus line and the plane
%      line each - a new fold centre moves the balance too): their spread is
%      the noise (tolB, symTol, clearB are at least 2-3x it).
%   6. at |balance - target| <= symTol (0.08) a repeat line must agree, then
%      it ASKS: Stay here, next plane / Stay, don't ask again / Continue.
%   7. when the plane is over and its mirror moved, it ASKS (every plane,
%      askEachPlane true): Continue (keep it) / Go back (undo this plane,
%      steered by scans to the plane's starting balance - see below).
%      Not asked after STOP or "Stop here".
% Done ("aligned"): a round in which both planes started within tolB.
% At most maxCycles (5) rounds.
%
% SAFETY (the user, 15 Dec 2026):
%   - each mirror axis stays within maxTravel = 400 steps (by its counter)
%     of where it was at the start of the run; at the limit it ASKS: go to
%     the most balanced line seen / back to the plane's start / stay.
%   - brightness: when the film's level at the focus line, or the plane
%     line's level, falls below dimFrac = 50% of its level at the start, the
%     mirror stops and it ASKS: Continue (the next stop is then at half the
%     light of now) / Back to the plane's start / Stop here.
%   - EVERY "back" and "go to the most balanced line seen" is STEERED BY
%     SCANS (steerBack), not by counting steps: + and - steps of these
%     mirrors are not equal (the STED ones: 1.2-1.45x), and near +-1 the
%     balance is saturated (an overshoot would not show). Small moves
%     (minStep..maxStep steps) toward the balance aimed at, a focus line and a plane
%     line after each; it stops at the first line within max(0.05, 2x the
%     noise) of it, coming from the aligned side, once at least half of the
%     counted steps are undone (+ and - steps differ, but never 2x); at most
%     backMoves (15)
%     moves and 50% past the counter's start. (Only "back" after no clear
%     change is by the counter: there the balance can't guide.)
%   - STOP: stops at once, mirrors stay. Finish: ends after this plane (one
%     last YZ scan). Closing the window = STOP.
% All scans are fast scans (fastScan true, the user), 15 ms per point.
% THE SCAN CHECK (the faults seen on 15 Dec 2026). A line is never used to
% move a mirror unless it passes:
%   - counting: no zeros, gaps, absurd points, the right number of points;
%     the stage where it was asked (x and z within posTol 0.1 um, read after
%     the line). Failing: scanned again (scanRetries 2), then the run stops.
%   - odd: a jump inside the line (a slip: one step >= 6x the point-to-point
%     noise and >= 10% of the level, in the outer quarters), or unlike the
%     last line at the same height (the film level changed by more than
%     levelJump 50% - a mirror move changes it too -, or the two ends by more
%     than endJump 0.15 - a dark
%     start, a slip). Odd: scanned again, used only if the repeat is not odd
%     or shows the same; still odd after the retries: it ASKS (use / stop).
%   - a YZ scan with rows unlike their neighbours (empty or flat backward
%     lines): scanned again once (the YZ scans only show; they move nothing).
%
% Options (struct): zFocus, zPlanes [zA zB] (um, required), centre [x y] (um;
%   [] = the stage's position), planeMirrors {'green1','green2'}, mirrorAxis
%   struct('green1', 2, 'green2', 2), knownDir struct('green1', +-1, 'green2', +-1)
%   (REQUIRED, see step 4)
%   (+1: a + step lowers the balance; -1: raises it), target [] (= from the
%   x lines, targetFromX true; [0 0] if targetFromX is false),
%   lineHalf 2.0 um, linePoints 41, xyHalf 1.2 um, xyPoints 25 (the xy scan
%   before every line), pixelTime 0.015 s, fastScan true,
%   autoSave [] (= the GUI's box), foldHalf 1.2 um, step 20, maxFirst 100,
%   minStep 1 (any whole number >= 1), maxStep 50, gain 0.8, maxTravel 400, maxMoves 10, maxCycles 5,
%   tolB 0.1, symTol 0.08, clearB 0.08, dimFrac 0.5, followAt 0.3 um,
%   maxShift 1.5 um (the spot may move this far from centre, else stop),
%   yzBefore true, yzAfter true, yzHalf 2.0 um, yzPointsY 41, yzRange [-4 4]
%   (um from zFocus), yzPointsZ 33, scanRetries 2, lineCheck true, levelJump 0.5,
%   endJump 0.15, posTol 0.1 um, settle_s 0.2, live true,
%   ask true, askEachPlane true (the Continue / Go back question after each
%   plane), outDir 'C:\lab\piezoMirrorCalibration', json (the mirrors' json),
%   stageName '', keepOpen false (the green mirror connection is closed at
%   the end if this run opened it); tests: scanFcn, answerFcn.
%   (scanFcn(c, z, oo): oo.kind 'line' -> S.p, S.pos (a line along oo.dir
%    'y' (at x = c(1), around c(2)) or 'x' (at y = c(2), around c(1)),
%    oo.half, oo.n points); oo.kind 'yz' -> S.img (nz x ny), S.y, S.z (oo.zv
%    the z values). answerFcn(kind, info) returns the key of
%    the answer: 'dim': 'continue'/'back'/'stop', 'sym': 'stay'/'stayall'/
%    'continue', 'limit' and 'lost': 'best'/'back'/'stay', 'plane':
%    'continue'/'back'.)
% Saved in outDir\greenLine_<time>: scans.csv (every scan), summary.txt,
% yz_<k>.png, window.png, run.mat (every line and YZ scan).

if nargin < 1, opts = struct(); end
o = defaults(opts);
zF = o.zFocus; zPl = o.zPlanes(:)';
planeName = {'A', 'B'};

% ---------------- mirrors: green only ----------------
inst = PiezoMirrors.getInstanceIfExists();
openedHere = false;
if isempty(inst)
    PiezoMirrors.init(o.json, unique(o.planeMirrors));
    openedHere = true;
else
    have = cellfun(@(mm) mm.name, inst.mirrors, 'UniformOutput', false);
    missing = o.planeMirrors(~ismember(lower(o.planeMirrors), lower(have)));
    if ~isempty(missing)
        error('alignGreenLine:mirrors', ['The open mirror connection has no %s (it was opened for other mirrors, ' ...
            'e.g. the STED ones). Close it and run again:\n  PiezoMirrors.close'], strjoin(missing, ', '));
    end
end
mir = {PiezoMirrors.get(o.planeMirrors{1}), PiezoMirrors.get(o.planeMirrors{2})};
for k = 1:2
    if ~strcmpi(mir{k}.group, 'green')
        error('alignGreenLine:group', 'Mirror "%s" is in group "%s": this routine moves only green mirrors.', ...
            mir{k}.name, mir{k}.group);
    end
end
axv = [o.mirrorAxis.(mir{1}.name), o.mirrorAxis.(mir{2}.name)];
axL = 'xy';
rs = [counter(1), counter(2)];          % each plane's mirror axis at the start of the run (the travel limit)
startPos = struct();
for k = 1:2, startPos.(mir{k}.name) = mir{k}.getPosition(); end

% ---------------- scanner ----------------
scanner = []; stageName = '';
if isempty(o.scanFcn)
    scanner = getObjByName(StageScanner.NAME);
    if isempty(scanner)
        error('alignGreenLine:scanner', 'No stage scanner: start the lab setup (the GUI) in this MATLAB first.');
    end
    stageName = o.stageName;
    if isempty(stageName), stageName = scanner.mStageName; end
    if isempty(stageName) || (isnumeric(stageName) && isnan(stageName))
        error('alignGreenLine:stage', 'No stage selected: choose the stage in the GUI (or give stageName).');
    end
    stage = getObjByName(stageName);
    if isempty(o.centre), o.centre = [stage.Pos('x') stage.Pos('y')]; end
    if isempty(o.autoSave)
        try, o.autoSave = logical(stage.scanParams.autoSave); catch, o.autoSave = false; end
    end
end
if isempty(o.autoSave), o.autoSave = false; end
if isempty(o.centre) || numel(o.centre) ~= 2, error('alignGreenLine:centre', 'Give centre = [x y] of the green spot (um).'); end
xC = snap(o.centre(1)); yC = snap(o.centre(2)); y0 = yC; x0 = xC;
scanC = [xC yC];        % the [x y] the next scan is centred on (every scan: set just before it)
focusMid = [xC yC];     % the focus spot's middle (the latest xy scan at the focus)
lastMid = struct();     % per z: the latest middle found there (the next xy scan there is centred on it)
recXY = struct('scan', {}, 'round', {}, 'label', {}, 'z', {}, 'x', {}, 'y', {}, 'img', {}, 'R', {}, 'mid', {});
events = {};            % the window's log (newest first)
scanHist = struct('scan', {}, 'plane', {}, 'kind', {}, 'balance', {}, 'c1', {}, 'c2', {});   % every scan, for the graphs
ctx = '';               % the banner's "where in the run" (round, plane, mirror)
lightBy = '';           % the light check reads 'film' (the film level) or 'spot' (the spot's top: a dark film)

% ---------------- output ----------------
runDir = ''; csvFile = '';
if ~isempty(o.outDir)
    runDir = fullfile(o.outDir, ['greenLine_' datestr(now, 'yyyymmdd_HHMMSS')]);
    mkdir(runDir);
    csvFile = fullfile(runDir, 'scans.csv');
    fid = fopen(csvFile, 'w');
    if fid >= 0
        fprintf(fid, ['scan,time,round,plane,kind,mirror,axis,counter,fromRunStart,z_um,x_um,y_um,lineFrom_um,lineTo_um,n,' ...
            'pixelTime_ms,fastScan,duration_s,foldCentre_um,balance,background,backgroundRel,signal,lineCentre_um,' ...
            'yzBelow,yzAbove,note\n']);
        fclose(fid);
    else
        csvFile = '';
    end
end

% ---------------- state ----------------
userKind = '';          % '' | 'finish' | 'now' (STOP) | 'stopped' (you chose Stop here) | 'abort' (a check stopped it)
abortWhy = '';
viewAnswer = 0;
autoSym = false;
foldC = NaN;            % the fold centre (the spot at the focus, from the latest focus line)
Lref = NaN; Lref0 = NaN;  % the film level at the focus: the brightness check's reference / at the start
bgRef = [NaN NaN]; bgRef0 = [NaN NaN];   % per plane: the plane line's level (reference / at the start)
noiseB = [NaN NaN];     % per plane: the balance's noise (from the first visit's repeat lines)
rateK = [NaN NaN];      % per plane: the balance per step of its mirror (measured; for the way back)
noResp = [0 0];         % per plane: the round in which its mirror showed no response (0 = none; skipped after)
nScans = 0; scanLog = {};
recLines = struct('scan', {}, 'round', {}, 'plane', {}, 'kind', {}, 'dir', {}, 'z', {}, 'pos', {}, 'p', {}, ...
    'q', {}, 'counter', {}, 'fromStart', {});
yzs = {};
planes = struct('round', {}, 'plane', {}, 'z', {}, 'mirror', {}, 'axis', {}, 'cntStart', {}, 'cntEnd', {}, ...
    'bStart', {}, 'bEnd', {}, 'settled', {}, 'done', {}, 'why', {}, 'choice', {}, 'nLines', {}, 'resultLine', {});
roundLog = {};
stopReason = '';
curRound = 0; curPlane = 1; lastB = NaN;

settingsLine = sprintf(['focus z %.3f um; plane A z %.3f um with %s %s, plane B z %.3f um with %s %s; y lines %.1f um ' ...
    '(%d points, %g ms, %s), each through the middle of an xy scan at its z (%.1f x %.1f um, %d x %d); fold within %.1f um ' ...
    'of the spot; first moves %d steps (ask after %d), %d..%d per move, gain %.0f%%; ' ...
    'at most %d steps from the start per mirror axis; stop and ask below %.0f%% of the light; tolB %.2f, symTol %.2f; ' ...
    'YZ scans %s'], zF, zPl(1), mir{1}.name, axL(axv(1)), zPl(2), mir{2}.name, axL(axv(2)), 2 * o.lineHalf, o.linePoints, ...
    1000 * o.pixelTime, ifelse(o.fastScan, 'fast', 'slow'), 2 * o.xyHalf, 2 * o.xyHalf, o.xyPoints, o.xyPoints, ...
    o.foldHalf, o.step, o.maxFirst, o.minStep, o.maxStep, ...
    100 * o.gain, o.maxTravel, 100 * o.dimFrac, o.tolB, o.symTol, ...
    ifelse(o.yzAfter, sprintf('before the first round and after every round (%.1f x %.1f um, %d x %d)', 2 * o.yzHalf, ...
    diff(o.yzRange), o.yzPointsY, o.yzPointsZ), 'off'));
fprintf(['\nalignGreenLine (GREEN only): %s\nspot at x %.3f, y %.3f um.\nStart counters: %s %s, %s %s ' ...
    '(open loop; + and - steps differ)\n'], settingsLine, xC, yC, mir{1}.name, mat2str(startPos.(mir{1}.name)), ...
    mir{2}.name, mat2str(startPos.(mir{2}.name)));
if ~isempty(runDir), fprintf('Saving to %s\n', runDir); end

V = [];
if o.live, V = makeView(); end
if ~isempty(V) && ~isempty(scanner), V.onStop = @() scanner.stopScan(); end

% ---------------- rounds ----------------
if o.yzBefore && isempty(userKind), doYZ('before'); end
if isempty(o.target) && isempty(userKind), xTargets(); end
if isempty(o.target), o.target = [0 0]; end
for curRound = 1:o.maxCycles
    if ~isempty(userKind), break; end
    stl = false(1, 2);
    for curPlane = 1:2
        if ~isempty(userKind), break; end
        P = runPlane(curPlane, curRound);
        planes(end + 1) = P; %#ok<AGROW>
        stl(curPlane) = P.settled || noResp(curPlane) > 0;
        writeSummary();
    end
    if any(strcmp(userKind, {'now', 'abort'})), break; end
    yzTxt = '';
    if o.yzAfter
        Y = doYZ(sprintf('after round %d', curRound));
        if ~isempty(Y) && Y.ok, yzTxt = sprintf('; YZ: below %+.2f, above %+.2f', Y.below, Y.above); end
    end
    pr = planes([planes.round] == curRound);
    roundLog{end + 1} = sprintf('round %d: %s%s', curRound, strjoin(arrayfun(@(PP) sprintf('plane %s %s', PP.plane, ...
        pTxt(PP)), pr, 'UniformOutput', false), ', '), yzTxt); %#ok<AGROW>
    fprintf('\n   ---- %s ----\n', roundLog{end});
    if ~isempty(userKind), break; end
    if all(stl) && any(noResp > 0)
        stopReason = sprintf(['stopped: %s - no response to %s (wrong channel? set mirrorAxis); nothing else ' ...
            'left to align'], strjoin(arrayfun(@(kk) sprintf('plane %s', planeName{kk}), find(noResp > 0), ...
            'UniformOutput', false), ', '), strjoin(arrayfun(@(kk) sprintf('%s %s', mir{kk}.name, axL(axv(kk))), ...
            find(noResp > 0), 'UniformOutput', false), ', '));
        break
    end
    if all(stl)
        stopReason = sprintf(['aligned: in round %d both planes started within %.2f of the target - nothing ' ...
            'moved'], curRound, o.tolB);
        break
    end
    if curRound == o.maxCycles
        stopReason = sprintf('maxCycles = %d rounds done (not yet within %.2f at both planes)', o.maxCycles, o.tolB);
    end
end
if ~isempty(abortWhy)
    stopReason = abortWhy;
elseif strcmp(userKind, 'now')
    stopReason = 'stopped by you (STOP): mirrors left where they were';
elseif strcmp(userKind, 'stopped')
    stopReason = 'stopped at your answer ("Stop here"): mirrors left where they were';
elseif strcmp(userKind, 'finish')
    stopReason = 'finished early by you (Finish)';
end
if isempty(stopReason), stopReason = sprintf('done: %d plane(s)', numel(planes)); end

res = struct();
res.planes = planes;
res.stopReason = stopReason;
res.target = o.target;
res.ok =~isempty(planes) && isempty(abortWhy) && isempty(userKind) && startsWith(stopReason, 'aligned');
res.roundLog = roundLog;
res.yz = yzs;
res.lines = recLines;
res.xy = recXY;          % every xy scan: its image, the middle found (R), where the line went (mid)
res.counters = struct('start', startPos, 'final', finalPos());
res.fromStart = struct();
for k = 1:2, res.fromStart.(mir{k}.name) = mir{k}.getPosition() - startPos.(mir{k}.name); end
res.nScans = nScans;
res.scanLog = scanLog;
res.outDir = runDir;
res.summary = summaryText();
fprintf('%s', res.summary);
writeSummary();
if ~isempty(runDir)
    try
        runS = struct('res', rmfield(res, {'lines', 'xy'}), 'lines', recLines, 'xy', recXY, ...
            'opts', rmfield(o, {'answerFcn', 'scanFcn'})); %#ok<NASGU>
        save(fullfile(runDir, 'run.mat'), '-struct', 'runS');
    catch e
        fprintf('   (run.mat not saved: %s)\n', e.message);
    end
end
if ~isempty(V) && isvalid(V.f)
    setText({sprintf('DONE: %s', stopReason), sprintf('Counters from the start: %s %s, %s %s.', mir{1}.name, ...
        mat2str(res.fromStart.(mir{1}.name)), mir{2}.name, mat2str(res.fromStart.(mir{2}.name))), ...
        sprintf('Saved in %s', ifelse(isempty(runDir), '(nothing saved)', runDir))});
    set([V.stop V.fin], 'Enable', 'off');
    if ~isempty(runDir)
        try, print(V.f, fullfile(runDir, 'window.png'), '-dpng', '-r100'); catch, end
    end
end
if openedHere && ~o.keepOpen
    if ischar(o.json) || isstring(o.json), jsonName = char(o.json); else, jsonName = '<the mirrors json>'; end
    PiezoMirrors.close();
    fprintf(['(the green mirror connection opened by this run is closed again; to move a green mirror by hand: ' ...
        'PiezoMirrors.init(''%s'', ''green'') first)\n'], jsonName);
end
if ~isempty(runDir), fprintf('Saved to %s\n', runDir); end

    % =================================================================
    function P = runPlane(k, rnd)
        % one plane, then (the user, 15 Dec 2026) the question after every
        % mirror's alignment: Continue (keep it) or Go back (undo this plane)
        P = planeWork(k, rnd);
        if ~o.askEachPlane || any(strcmp(userKind, {'now', 'abort', 'stopped'})) || P.cntEnd == P.cntStart
            return
        end
        m = mir{k};
        c = ask('plane', sprintf(['Plane %s done: %s %s moved %+d steps (%+d from the run''s start); balance %+.3f -> ' ...
            '%+.3f (target %+.2f). Continue, or go back to how it was before this plane?'], planeName{k}, m.name, ...
            axL(axv(k)), P.cntEnd - P.cntStart, P.cntEnd - rs(k), P.bStart, P.bEnd, o.target(k)), ...
            {'continue', 'Continue (keep it)'; 'back', 'Go back (undo this plane)'});
        if ~strcmp(c, 'back'), return; end
        % back to how it was: steered by scans to the plane's starting balance
        [b, ~, w] = steerBack(k, rnd, P.bStart, P.cntStart, 'back (your choice)');
        P.bEnd = b;
        P.cntEnd = counter(k);
        P.settled = false; P.done = false;
        P.choice = strtrim([P.choice ' / went back']);
        P.why = sprintf('%s; then you chose Go back: %s', P.why, w);
        P.resultLine = sprintf(['round %d plane %s (z %.3f) %s %s: balance %+.3f -> %+.3f, steps %+d (from the ' ...
            'run''s start %+d) - %s'], rnd, planeName{k}, zPl(k), m.name, axL(axv(k)), P.bStart, P.bEnd, ...
            P.cntEnd - P.cntStart, P.cntEnd - rs(k), P.why);
        fprintf('   => %s\n', P.resultLine);
    end

    function P = planeWork(k, rnd)
        m = mir{k}; ax = axv(k); z = zPl(k); tgt = o.target(k);
        P = struct('round', rnd, 'plane', planeName{k}, 'z', z, 'mirror', m.name, 'axis', axL(ax), ...
            'cntStart', counter(k), 'cntEnd', NaN, 'bStart', NaN, 'bEnd', NaN, 'settled', false, 'done', false, ...
            'why', '', 'choice', '', 'nLines', 0, 'resultLine', '');
        nL0 = numel(recLines);
        cnt0 = P.cntStart;
        if noResp(k) > 0
            % its mirror did not move the balance before (no clear change):
            % not moved again
            P.cntEnd = cnt0;
            P.why = sprintf(['skipped: %s %s showed no response in round %d (wrong channel? set mirrorAxis) - ' ...
                'not moved'], m.name, axL(ax), noResp(k));
            P.resultLine = sprintf('round %d plane %s (z %.3f) %s %s: %s', rnd, planeName{k}, z, m.name, axL(ax), P.why);
            fprintf('   => %s\n', P.resultLine);
            return
        end
        best = struct('cnt', cnt0, 'off', inf, 'b', NaN);
        hdr = sprintf('ROUND %d of up to %d  |  PLANE %s: z %.3f (%+.2f um from the focus)  |  mirror %s', rnd, ...
            o.maxCycles, planeName{k}, z, z - zF, mirTxt(k));

        % 1. a y line through the focus (the spot's centre = the fold, and the
        %    light), then the y line at the plane - after every move again
        %    (the spot moves with the mirror: an old fold would lie)
        say(hdr, {sprintf(['1. measure: at the focus an xy scan -> the spot''s middle -> a y line through it (the ' ...
            'fold); at plane %s an xy scan -> the ring''s middle -> a y line through it (the balance)'], planeName{k})});
        [q, st] = measure('start', false);
        if strcmp(st, 'weak'), [q, st] = measure('again (weak)', false); end
        if strcmp(st, 'weak')
            P = finishP(P, sprintf('no clear pattern at this plane (%s): not judged', q.reason));
            return
        end
        if ~strcmp(st, 'ok'), P = onStop(P, st); return; end
        startBs = q.balance;                % (the start's readings: the first moves' trend starts here)
        if ~isfinite(noiseB(k))
            % the first visit: 2 more FULL measurements here (focus line and
            % plane line, like after every move - a new fold centre each time
            % moves the balance too); the spread of the 3 = the noise
            bv = q.balance;
            for r = 1:2
                [q2, st2] = measure(sprintf('repeat %d (noise)', r), false, false);
                if any(strcmp(st2, {'failed', 'abort'})), P = onStop(P, st2); return; end
                if strcmp(st2, 'ok'), bv(end + 1) = q2.balance; end %#ok<AGROW>
            end
            if numel(bv) >= 2, noiseB(k) = max(0.02, std(bv)); else, noiseB(k) = 0.05; end
            q.balance = mean(bv); startBs = bv;
            fprintf('   (plane %s: the balance''s noise %.3f from %d measurements)\n', planeName{k}, noiseB(k), numel(bv));
        end
        tolB = max(o.tolB, 2 * noiseB(k));
        symT = max(o.symTol, 2 * noiseB(k));
        prB = max(o.clearB, min(0.25, 3 * noiseB(k)));    % (a clear change; a repeat must confirm it)
        D = q.balance; P.bStart = D; lastB = D;
        keepBest(D);
        if abs(D - tgt) <= tolB
            P.settled = true;
            P.bEnd = D;
            P = finishP(P, sprintf('within %.2f of the target at the start: no move', tolB));
            return
        end

        % 2. NO PROBE (the user, 15 Dec 2026): the direction is known
        %    (knownDir, from the user); the balance per step is learned from
        %    the first moves themselves: step (20) steps at a time toward the
        %    target, a focus line and a plane line after each, until the
        %    balance has clearly changed since the plane's start (clearB, or
        %    3x the noise; a repeat measurement must agree). It went AWAY from
        %    the target, twice in a row: knownDir looks wrong - said so, and
        %    the moves follow the measured direction. No clear change after
        %    maxFirst (100) steps: it ASKS (more / back and the other way /
        %    back). A rate measured in an earlier round is used again.
        if isfinite(rateK(k))
            kRate = rateK(k);
            fprintf('   %s %s: %+.4f balance per step, measured before\n', m.name, axL(ax), kRate);
        else
        dir = o.knownDir.(m.name) * sign(D - tgt);
        say(hdr, {sprintf(['2. first moves: %+d steps at a time toward the target (knownDir), until the balance ' ...
            'clearly changes (%.2f)'], o.step * dir, prB)});
        kRate = NaN; Dref = D; lim = o.maxFirst; awayAt = 0; triedOther = false;
        fxT = zeros(size(startBs)); fyT = startBs;     % (every reading: the trend over the first moves)
        while true
            n = clampTravel(k, o.step * dir);
            if n == 0, P = limitAsk(P, 'limit'); return; end
            moveN(k, n);
            nC = counter(k) - cnt0;
            [q, st] = measure(sprintf('first move %+d', nC), true);
            if ~strcmp(st, 'ok'), P = onStop(P, st); return; end
            lastB = q.balance; keepBest(q.balance);
            fxT(end + 1) = nC; fyT(end + 1) = q.balance; %#ok<AGROW>
            dC = q.balance - Dref;
            if abs(dC) >= prB
                % a clear change: a full repeat (focus and plane line) must agree
                [q2, st2] = measure(sprintf('first move %+d again', nC), false, false);
                if any(strcmp(st2, {'failed', 'abort'})), P = onStop(P, st2); return; end
                if strcmp(st2, 'ok')
                    fxT(end + 1) = nC; fyT(end + 1) = q2.balance; %#ok<AGROW>
                    q.balance = (q.balance + q2.balance) / 2; lastB = q.balance;
                end
                dC = q.balance - Dref;
            end
            bNow = q.balance; rNow = dC / nC;
            clearC = abs(dC) >= prB;
            if ~clearC
                % no single reading clear: the TREND over all the first moves
                % (a straight line through every reading since the start; at
                % least 3 positions, t >= 4, and at least clearB in all) - one
                % odd start reading can make prB large (seen in the test model)
                [slp, tT] = trendFit(fxT, fyT);
                if numel(unique(fxT(fxT ~= 0))) >= 3 && tT >= 4 && abs(slp * nC) >= o.clearB
                    clearC = true; dC = slp * nC; bNow = Dref + dC; rNow = slp;
                    logNote(sprintf('%s %s: the trend over the first moves is clear: %+.4f per step (t %.1f)', ...
                        m.name, axL(ax), slp, tT));
                end
            end
            away = abs(bNow - tgt) > abs(Dref - tgt);
            if clearC && ~away
                kRate = rNow; rateK(k) = kRate;
                break
            elseif clearC && awayAt == 0
                % AWAY from the target, against the direction given: one more
                % step the same way must confirm it (a noise blip does not)
                awayAt = nC;
                logNote(sprintf(['%s %s: %+d steps: the balance went away from the target (%+.3f -> %+.3f) - ' ...
                    'one more step to confirm'], m.name, axL(ax), nC, Dref, bNow));
                if userStop(), P = onStop(P, 'user'); return; end
                continue
            elseif clearC
                kRate = rNow; rateK(k) = kRate;
                logNote(sprintf(['%s %s: %+d steps moved the balance AWAY from the target (%+.3f -> %+.3f), twice: ' ...
                    'knownDir.%s = %+d looks wrong - the moves follow the measured direction'], m.name, axL(ax), nC, ...
                    Dref, bNow, m.name, o.knownDir.(m.name)));
                P.choice = strtrim([P.choice ' knownDir looked wrong']);
                break
            end
            awayAt = 0;                         % (no clear change: an earlier "away" was noise)
            if abs(nC) >= lim
                sat = '';
                if abs(Dref) >= 0.6 && abs(q.balance - tgt) > abs(Dref - tgt) - o.clearB / 2
                    sat = sprintf([' The balance is near %+d here (most of the light on one side): steps toward that ' ...
                        'side change little, so the direction given (knownDir.%s = %+d) may be wrong.'], sign(Dref), ...
                        m.name, o.knownDir.(m.name));
                end
                if ~triedOther
                    optsF = {'more', sprintf('Another %d steps this way', o.maxFirst); ...
                        'other', 'Back, and try the other way'; 'back', 'Back to the plane''s start'};
                else
                    optsF = {'more', sprintf('Another %d steps this way', o.maxFirst); ...
                        'back', 'Back to the plane''s start'; 'stay', 'Stay here, next plane'};
                end
                c = ask('first', sprintf(['%s %s: %+d steps changed the balance by only %+.3f (%+.3f -> %+.3f).%s ' ...
                    '(Back = by the counter: the balance can''t guide.)'], m.name, axL(ax), nC, dC, Dref, q.balance, ...
                    sat), optsF);
                if strcmp(c, 'more'), lim = abs(nC) + o.maxFirst; continue; end
                if strcmp(c, 'other')
                    moveN(k, cnt0 - counter(k));
                    logNote(sprintf(['%s %s: no clear change over %+d steps: knownDir.%s = %+d looks wrong - back by ' ...
                        'the counter, and the other way'], m.name, axL(ax), nC, m.name, o.knownDir.(m.name)));
                    P.choice = strtrim([P.choice ' knownDir looked wrong']);
                    [q, st] = measure('back, before the other way', true);
                    if ~strcmp(st, 'ok'), P = onStop(P, st); return; end
                    fyT = q.balance;
                    [q2, st2] = measure('back, repeat', false, false);
                    if any(strcmp(st2, {'failed', 'abort'})), P = onStop(P, st2); return; end
                    if strcmp(st2, 'ok'), fyT(end + 1) = q2.balance; end
                    fxT = zeros(size(fyT));
                    Dref = mean(fyT); q.balance = Dref; lastB = Dref;
                    dir = -dir; lim = o.maxFirst; triedOther = true;
                    say(hdr, {sprintf('2. first moves the other way: %+d steps at a time', o.step * dir)});
                    continue
                end
                w = 'stayed here';
                if strcmp(c, 'back')
                    moveN(k, cnt0 - counter(k));
                    [q, st] = measure('back (by the counter)', false, false);
                    if strcmp(st, 'ok'), lastB = q.balance; end
                    w = 'back by the counter (the balance could not guide)';
                end
                noResp(k) = rnd; P.choice = strtrim([P.choice ' ' c]);
                P.bEnd = lastB;
                P = finishP(P, sprintf(['no clear change over %+d steps (%+.3f): %s; skipped in later rounds ' ...
                    '(wrong channel? mirrorAxis)'], nC, dC, w));
                return
            end
            if userStop(), P = onStop(P, 'user'); return; end
        end
        fprintf('   %s %s: %+.4f balance per step (a + step %s the balance; from the first moves)\n', m.name, ...
            axL(ax), kRate, ifelse(kRate > 0, 'raises', 'lowers'));
        end
        D = q.balance; lastB = D;

        % 3. moves toward the target (no progress over 3 moves: stop)
        nMoves = 0; nOpp = 0; Dh = D;
        while nMoves < o.maxMoves
            if userStop(), P = onStop(P, 'user'); return; end
            if abs(D - tgt) <= symT
                [q2, st2] = measure('repeat (very close?)', false, false);
                if any(strcmp(st2, {'failed', 'abort'})), P = onStop(P, st2); return; end
                q2.ok = strcmp(st2, 'ok');
                if q2.ok && abs(q2.balance - tgt) <= symT
                    D = (D + q2.balance) / 2; lastB = D;
                    if autoSym
                        P.done = true; P.choice = 'stay (not asked)';
                        whyDone = sprintf('very close: %+.3f (you said don''t ask again)', D);
                    else
                        c = ask('sym', sprintf(['Plane %s: balance %+.3f, very close to the target %+.2f (a repeat ' ...
                            'line agrees). Stay here?'], planeName{k}, D, tgt), {'stay', 'Stay here, next plane'; ...
                            'stayall', 'Stay, don''t ask again'; 'continue', 'Continue the search'});
                        P.choice = c;
                        if any(strcmp(c, {'stay', 'stayall'}))
                            if strcmp(c, 'stayall'), autoSym = true; end
                            P.done = true;
                            whyDone = sprintf('very close: %+.3f, you said stay', D);
                        end
                    end
                    if P.done
                        P.bEnd = D;
                        P = finishP(P, whyDone);
                        return
                    end
                    symT = symT / 2;
                elseif q2.ok
                    D = q2.balance;
                end
            end
            n = -o.gain * (D - tgt) / kRate;
            n = sign(n) * min(max(round(abs(n)), o.minStep), o.maxStep);
            n = clampTravel(k, n);
            if n == 0, P = limitAsk(P, 'limit'); return; end
            say(hdr, {sprintf('3. toward %+.2f: balance %+.3f, %+d steps (%d of up to %d moves)', tgt, D, n, ...
                nMoves + 1, o.maxMoves)});
            moveN(k, n); nMoves = nMoves + 1;
            Dp = D;
            [q, st] = measure(sprintf('move %d', nMoves), true);
            if ~strcmp(st, 'ok'), P = onStop(P, st); return; end
            D = q.balance; lastB = D; Dh(end + 1) = D; %#ok<AGROW>
            keepBest(D);
            if abs(D - Dp) > 2 * noiseB(k)
                % the rate from this move; the direction flips only when 2 moves in a row say so
                kn = (D - Dp) / n;
                if sign(kn) == sign(kRate)
                    kRate = 0.5 * kRate + 0.5 * kn; nOpp = 0; rateK(k) = kRate;
                else
                    nOpp = nOpp + 1;
                    if nOpp >= 2, kRate = kn; nOpp = 0; rateK(k) = kRate; end
                end
            end
            if numel(Dh) >= 4 && abs(Dh(end - 3) - tgt) - abs(D - tgt) < prB / 2
                if abs(mean(Dh(end - 1:end)) - P.bStart) < prB
                    % no real change over the whole plane: the first moves' "response"
                    % was noise - this axis does not move the balance; the
                    % balance can't guide the way back, so by the counter
                    fprintf(['   %s %s: no real change since the plane''s start (%+.3f -> %+.3f) - wrong channel? ' ...
                        '(mirrorAxis). Back by the counter.\n'], m.name, axL(ax), P.bStart, D);
                    moveN(k, cnt0 - counter(k));
                    noResp(k) = rnd; rateK(k) = NaN;
                    [q, st] = measure('back (no response)', false, false);
                    if strcmp(st, 'ok'), lastB = q.balance; end
                    P.bEnd = lastB;
                    P = finishP(P, sprintf(['no clear response over the plane (balance %+.3f -> %+.3f): back by the ' ...
                        'counter'], P.bStart, D));
                    return
                end
                P.bEnd = D;
                P = finishP(P, sprintf(['the balance is not getting closer to the target (%+.3f -> %+.3f over the ' ...
                    'last 3 moves): left here'], Dh(end - 3), D));
                return
            end
        end
        P.bEnd = D;
        P = finishP(P, sprintf('not within %.2f after %d moves (balance %+.3f)', symT, o.maxMoves, D));

        function [q, st] = measure(note, moved, guard)
            % the focus line (the fold centre, the lines follow the spot, the
            % light), then the plane line. st: 'ok', 'weak' (no clear pattern
            % at the plane), 'failed' (a scan), 'abort' (the spot lost),
            % 'back' / 'stop' (your answer about the light)
            if nargin < 3, guard = true; end
            st = 'ok';
            q = greenLineBalance([], [], []);
            [qf, okF] = lineAt(zF, 'focus', k, rnd);
            if ~okF, st = 'failed'; return; end
            if qf.ok && isfinite(qf.centre)
                foldC = qf.centre;
            elseif ~isfinite(foldC)
                foldC = yC;
                logNote(sprintf('no clear spot at the focus: fold at the line''s middle %.3f', yC));
            else
                logNote(sprintf('no clear spot at the focus: fold kept at %.3f', foldC));
            end
            if abs(foldC - y0) > o.maxShift
                abort(sprintf(['the spot''s centre is %.2f um from the start (more than maxShift %.1f um): lost or ' ...
                    'another feature - stopped'], foldC - y0, o.maxShift));
                st = 'abort';
                return
            end
            if abs(foldC - yC) > o.followAt
                fprintf('   (the spot moved to y %.3f: the lines follow it)\n', foldC);
                yC = snap(foldC);
            end
            if isempty(lightBy)
                % (16 Dec: the background fell from ~700 to ~4 kcps - no film to
                %  judge the light by: then the spot's top, film included)
                lightBy = ifelse(qf.bg >= 0.05 * qf.peakLevel, 'film', 'spot');
                logNote(sprintf('the light is judged by the %s (film %.0f, spot +%.0f above it)', ...
                    ifelse(strcmp(lightBy, 'film'), 'film level', 'spot''s top (the film is dark)'), qf.bg, qf.peakLevel));
            end
            if ~isfinite(Lref), Lref = lightOf(qf); Lref0 = Lref; end
            if guard
                act = dimGuard(lightOf(qf), Lref, sprintf('the %s at the focus', lightBy), k, moved);
                if strcmp(act, 'continue'), Lref = lightOf(qf); elseif ~strcmp(act, 'go'), st = act; return; end
            end
            [q, ok] = planeLine(note);
            if ~ok, st = 'failed'; return; end
            if ~q.ok, st = 'weak'; return; end
            if ~isfinite(bgRef(k)), bgRef(k) = lightOf(q); bgRef0(k) = bgRef(k); end
            if guard
                act = dimGuard(lightOf(q), bgRef(k), sprintf('the %s at plane %s', lightBy, planeName{k}), k, moved);
                if strcmp(act, 'continue'), bgRef(k) = lightOf(q); elseif ~strcmp(act, 'go'), st = act; return; end
            end
        end

        function [q, ok] = planeLine(note)
            [q, ok] = lineAt(z, note, k, rnd);
        end

        function keepBest(b)
            if isfinite(b) && abs(b - tgt) < best.off
                best = struct('cnt', counter(k), 'off', abs(b - tgt), 'b', b);
            end
        end

        function P = onStop(P, st)
            switch st
                case 'failed'
                    P = finishP(P, 'a scan failed');
                case 'abort'
                    P = finishP(P, 'stopped: the spot was lost');
                case 'weak'
                    P = limitAsk(P, 'lost');
                case 'back'
                    P.choice = 'back';
                    w = goBack(P.bStart);
                    P.bEnd = lastB;
                    P = finishP(P, ['light below the limit: ' w]);
                case 'stop'
                    P.choice = 'stop';
                    P = finishP(P, 'light below the limit: stopped here');
                otherwise
                    P = finishP(P, 'stopped');
            end
        end

        function P = limitAsk(P, kind)
            % at the travel limit, or the pattern lost: ask what to do
            if strcmp(kind, 'limit')
                qq = sprintf(['%s %s reached %d steps from the run''s start (your limit). Balance %+.3f. Go to the ' ...
                    'most balanced line seen (%+.3f), back to the plane''s start, or stay?'], m.name, axL(ax), ...
                    o.maxTravel, lastB, best.b);
            else
                qq = sprintf(['Plane %s: the pattern is not clear on the line any more. Go to the most balanced line ' ...
                    'seen (%+.3f), back to the plane''s start, or stay?'], planeName{k}, best.b);
            end
            c = ask(kind, qq, {'best', 'Most balanced line seen'; 'back', 'Back to the plane''s start'; ...
                'stay', 'Stay here'});
            P.choice = c;
            switch c
                case 'best'
                    [~, ~, w] = steerBack(k, rnd, best.b, best.cnt, 'to the most balanced', 3);
                    P.bEnd = lastB;
                    P = finishP(P, sprintf('%s: to the most balanced line seen - %s', kind, w));
                case 'back'
                    w = goBack(P.bStart);
                    P.bEnd = lastB;
                    P = finishP(P, sprintf('%s: %s', kind, w));
                otherwise
                    P = finishP(P, sprintf('%s: stayed', kind));
            end
        end

        function w = goBack(bGoal)
            % back to the plane's start, steered by scans (steerBack)
            [~, ~, w] = steerBack(k, rnd, bGoal, cnt0, 'back');
        end

        function P = finishP(P, why)
            P.why = why;
            P.cntEnd = counter(k);
            if ~isfinite(P.bEnd), P.bEnd = lastB; end
            P.nLines = numel(recLines) - nL0;
            P.resultLine = sprintf(['round %d plane %s (z %.3f) %s %s: balance %+.3f -> %+.3f, steps %+d (from the ' ...
                'run''s start %+d) - %s'], rnd, planeName{k}, z, m.name, axL(ax), P.bStart, P.bEnd, ...
                P.cntEnd - P.cntStart, P.cntEnd - rs(k), why);
            fprintf('   => %s\n', P.resultLine);
        end
    end

    function act = dimGuard(level, ref, what, k, canBack)
        % 'go', or the answer when the light fell below dimFrac of its reference
        act = 'go';
        if ~isfinite(ref) || ~isfinite(level) || ref <= 0 || level >= o.dimFrac * ref, return; end
        optsQ = {'continue', 'Continue (stop again at half of now)'; 'back', 'Back to the plane''s start'; ...
            'stop', 'Stop here'};
        if ~canBack, optsQ = optsQ([1 3], :); end      % (nothing moved yet at this plane: no "back")
        c = ask('dim', sprintf(['The light fell below %.0f%%: %s is %.0f (%.0f%% of %.0f; %.0f%% of the run''s start). ' ...
            '%s'], 100 * o.dimFrac, what, level, 100 * level / ref, ref, 100 * level / startLevel(what, k), ...
            ifelse(canBack, sprintf('%s %s stopped here.', mir{k}.name, axL(axv(k))), ...
            'Seen at the start of a plane (the other mirror moved last).')), optsQ);
        act = c;
        if strcmp(c, 'stop'), userKind = 'stopped'; end
    end

    function L = lightOf(q)
        % the light, for the brightness check: the film level, or with a dark
        % film the spot's top (film included)
        if strcmp(lightBy, 'spot'), L = q.bg + q.peakLevel; else, L = q.bg; end
    end

    function L = startLevel(what, k)
        if endsWith(what, 'at the focus'), L = Lref0; else, L = bgRef0(k); end
        if ~isfinite(L) || L <= 0, L = NaN; end
    end

    function [b, reached, why] = steerBack(k, rnd, bGoal, cntGoal, label, tolN)
        % Back to where plane k's balance was bGoal (its counter said cntGoal),
        % GUIDED BY SCANS: small moves (minStep..maxStep) toward it, a focus
        % line and a plane line after each, stop when the plane line shows
        % bGoal (within max(0.05, 2x the noise)). The step count alone is not
        % trusted: + and - steps differ (open loop), and near +-1 the balance
        % is saturated, so going past the start would not show - the way back
        % comes from the aligned side and stops at the first line that
        % reaches bGoal. At most 50% past the counter's start, backMoves moves.
        b = lastB; reached = false;
        cnt1 = counter(k);
        span = abs(cntGoal - cnt1);
        dirB = sign(cntGoal - cnt1);
        % (the aim: within 2x the noise; the most balanced line seen is the luckiest
        %  of many noisy lines - it reads low: 3x)
        if nargin < 6, tolN = 2; end
        tolBk = max(0.05, tolN * noiseB(k));
        nMv = 0;
        if ~isfinite(bGoal) || ~isfinite(b)
            % nothing to aim at: the counter, then a look
            moveN(k, cntGoal - cnt1);
            [q, st] = measureLine(k, rnd, [label ' (by the counter)']);
            if strcmp(st, 'ok'), b = q.balance; lastB = b; end
            why = sprintf('back by the counter only (no balance to aim at): %+d steps', cntGoal - cnt1);
            fprintf('   %s\n', why);
            return
        end
        rB = rateK(k);
        if ~isfinite(rB) && span > 0, rB = (b - bGoal) / (cnt1 - cntGoal); end
        e0 = b - bGoal;
        if dirB == 0
            if isfinite(rB) && rB ~= 0, dirB = -sign(e0 / rB); else, dirB = 0; end
        end
        if ~isfinite(rB) || rB == 0 || dirB == 0 || sign(-e0 / rB) ~= dirB
            if abs(e0) <= tolBk && span == 0
                reached = true;
                why = sprintf('already at the balance aimed at (%+.3f, aim %+.3f): no move', b, bGoal);
            else
                % the balance can't tell the way (already within the noise of
                % the aim, or the rate points the other way): the counter, then
                % a SCAN says whether the aim was reached
                if abs(e0) <= tolBk
                    rsn = 'the balance was already within the noise of the aim: it could not tell the way';
                else
                    rsn = 'the measured rate did not point back';
                end
                moveN(k, cntGoal - cnt1);
                [q, st] = measureLine(k, rnd, [label ' (by the counter)']);
                if strcmp(st, 'ok'), b = q.balance; lastB = b; end
                reached = strcmp(st, 'ok') && abs(b - bGoal) <= tolBk;
                why = sprintf('back by the counter (%+d steps; %s) - the scan after it: balance %+.3f, aim %+.3f: %s', ...
                    cntGoal - cnt1, rsn, b, bGoal, ifelse(reached, sprintf('reached (within %.2f)', tolBk), ...
                    'NOT reached'));
            end
            fprintf('   %s\n', why);
            return
        end
        far = cntGoal + dirB * round(0.5 * span);       % (not further than 50% past the counter's start)
        why = ''; gB = o.gain; nCross = 0; ePrev = e0;
        while nMv < o.backMoves
            eB = b - bGoal;
            halfDone = span == 0 || dirB * (counter(k) - cnt1) >= 0.5 * span;
            if abs(eB) <= tolBk
                if halfDone, reached = true; break; end
                % the balance looks back already (within the noise), but the
                % counter says not even half way - + and - steps differ by
                % 1.2-1.45x, never 2x: on to half way, then the balance decides
                n = dirB * min(o.maxStep, max(o.minStep, ceil(0.5 * span) - dirB * (counter(k) - cnt1)));
            else
                if sign(eB) ~= sign(ePrev)
                    % passed the aim: half the gain each time (noise), at most 3 passes
                    nCross = nCross + 1; gB = gB / 2;
                    if nCross > 3, why = 'passed the aim 3 times (the noise)'; break; end
                end
                ePrev = eB;
                n = -gB * eB / rB;
                n = sign(n) * min(max(round(abs(n)), o.minStep), o.maxStep);
                if nCross == 0 && sign(n) ~= dirB, n = dirB * o.minStep; end
            end
            c1 = counter(k);
            if dirB * (c1 + n - far) > 0, n = far - c1; end
            n = clampTravel(k, n);
            if n == 0
                why = sprintf('stopped at the limit (50%% past the counter''s start, or %d steps)', o.maxTravel);
                break
            end
            say(sprintf('GOING BACK (%s), by scans', label), {sprintf(['balance %+.3f, aim %+.3f (within %.2f): ' ...
                '%+d steps'], b, bGoal, tolBk, n)});
            moveN(k, n); nMv = nMv + 1;
            [q, st] = measureLine(k, rnd, sprintf('%s %d', label, nMv));
            if ~strcmp(st, 'ok')
                why = sprintf('a scan on the way back was not usable (%s)', st);
                break
            end
            bN = q.balance;
            if abs(bN - b) > 2 * noiseB(k) && sign((bN - b) / n) == sign(rB)
                rB = 0.5 * rB + 0.5 * (bN - b) / n;         % (the rate in this direction)
            end
            b = bN; lastB = b;
        end
        if isempty(why)
            if reached
                why = sprintf('back BY SCANS: balance %+.3f (aim %+.3f, within %.2f)', b, bGoal, tolBk);
            else
                why = sprintf('back by scans, not quite: balance %+.3f (aim %+.3f) after %d moves', b, bGoal, nMv);
            end
        else
            why = sprintf('%s: balance %+.3f (aim %+.3f)', why, b, bGoal);
        end
        why = sprintf('%s; counter %+d from the counter''s start (+ and - steps differ)', why, counter(k) - cntGoal);
        fprintf('   %s\n', why);
    end

    function [q, st] = measureLine(k, rnd, note)
        % a focus line (the spot's centre = the fold; the lines follow it),
        % then plane k's line. st: 'ok', 'weak', 'failed', 'abort'
        st = 'ok';
        q = greenLineBalance([], [], []);
        [qf, okF] = lineAt(zF, 'focus', k, rnd);
        if ~okF, st = 'failed'; return; end
        if qf.ok && isfinite(qf.centre), foldC = qf.centre; end
        if abs(foldC - y0) > o.maxShift
            abort(sprintf('the spot''s centre is %.2f um from the start (more than maxShift %.1f um) - stopped', ...
                foldC - y0, o.maxShift));
            st = 'abort';
            return
        end
        if abs(foldC - yC) > o.followAt, yC = snap(foldC); end
        [q, ok] = lineAt(zPl(k), note, k, rnd);
        if ~ok, st = 'failed'; return; end
        if ~q.ok, st = 'weak'; end
    end

    function [q, ok] = lineAt(z, note, k, rnd)
        % an xy scan at height z, its middle (the spot / the ring), then one
        % y line THROUGH that middle, folded at foldC (the focus line: at its
        % own centre)
        isFocus = strcmp(note, 'focus');
        q = greenLineBalance([], [], []);
        if isFocus, lbl = 'the focus'; else, lbl = sprintf('plane %s', planeName{k}); end
        [c, ok] = xyMiddle(z, lbl, k, rnd);
        if ~ok, return; end
        if isFocus
            focusMid = c; xC = c(1); yC = c(2);
            scanC = c;
        else
            % at the ring's x; centred on its y, but the fold window (foldC +-
            % foldHalf) must stay inside the line
            m = o.lineHalf - o.foldHalf - 0.1;
            scanC = snap([c(1), min(max(c(2), foldC - m), foldC + m)]);
        end
        showLinePlan(isFocus, 'y');
        nowDoing(sprintf('%s (z %.3f): a y line through the middle, at x %.3f, y %.2f..%.2f', lbl, z, scanC(1), ...
            scanC(2) - o.lineHalf, scanC(2) + o.lineHalf));
        [S, ok] = scanLine(z, 'y');
        if ~ok, return; end
        if isFocus
            q = greenLineBalance(S.p, S.pos, [], struct('W', o.foldHalf));
        else
            q = greenLineBalance(S.p, S.pos, foldC, struct('W', o.foldHalf));
        end
        cnt = counter(k);
        recLines(end + 1) = struct('scan', nScans, 'round', rnd, 'plane', planeName{k}, 'kind', note, 'dir', 'y', ...
            'z', z, 'pos', S.pos, 'p', S.p, 'q', q, 'counter', cnt, 'fromStart', cnt - rs(k));
        if isFocus
            txt = sprintf('focus: spot at y %.3f (peak +%.0f), film %.0f (%s)', q.centre, q.peakLevel, q.bg, ...
                pct(q.bg, Lref0));
        else
            txt = sprintf('balance %+.3f (target %+.2f, signal %.1f), film %.0f (%s)', q.balance, o.target(k), ...
                q.signal, q.bg, pct(q.bg, bgRef0(k)));
        end
        logScan(rnd, planeName{k}, note, mir{k}.name, axL(axv(k)), cnt, cnt - rs(k), z, S, q, ...
            ifelse(isFocus, NaN, foldC), txt, NaN, NaN);
        showLine(S, q, isFocus, z, lbl, 'y', k);
        if isFocus
            event(sprintf('y line at the focus: spot centre y %.3f -> the fold for the plane lines', q.centre));
        else
            event(sprintf('y line at %s: balance %+.3f (target %+.2f)', lbl, q.balance, o.target(k)));
        end
        if ~isFocus, showPath(); end
    end

    function [c, ok] = xyMiddle(z, lbl, k, rnd)
        % an xy scan at height z around the middle seen there last (else the
        % focus spot's); its middle (greenRingCentre) = where the line goes.
        % No middle found: the last one is kept (said so). A scan that fails
        % (counting, empty rows) is scanned again; then the run stops.
        key = sprintf('z%d', round(1000 * z));
        if isfield(lastMid, key), c = lastMid.(key); else, c = focusMid; end
        ok = false;
        if halted(), return; end
        isFocus = strcmp(lbl, 'the focus');
        nowDoing(sprintf('%s (z %.3f): an xy scan, %.1f x %.1f um around x %.3f y %.3f, to find the middle of the %s', ...
            lbl, z, 2 * o.xyHalf, 2 * o.xyHalf, c(1), c(2), ifelse(isFocus, 'spot', 'ring')));
        for t = 1:1 + o.scanRetries
            scanC = c;
            [S, msg] = rawScan(struct('kind', 'xy', 'half', o.xyHalf, 'n', o.xyPoints), z);
            [good, why] = lineGood(S.img(:)');
            if good, [good, why] = xyRows(S.img); end
            if good, break; end
            fprintf('   (xy scan %d: %s%s - scanned again)\n', nScans, why, ifelse(isempty(msg), '', [': ' msg]));
            if t == 1 + o.scanRetries
                abort(sprintf('the xy scan at z %.3f failed %d times (%s): stopped', z, t, why));
                return
            end
        end
        R = greenRingCentre(S.img, S.x, S.y, struct('hint', c));
        if R.ok
            cNew = snap([R.x R.y]);
            if hypot(cNew(1) - x0, cNew(2) - y0) > o.maxShift + abs(z - zF) * 0.5
                abort(sprintf(['the middle at z %.3f (x %.3f y %.3f) is %.2f um from the start (more than maxShift): ' ...
                    'lost or another feature - stopped'], z, cNew, hypot(cNew(1) - x0, cNew(2) - y0)));
                return
            end
            c = cNew;
            lastMid.(key) = c;
            txt = sprintf('xy at %s: %s middle x %.3f y %.3f%s%s', lbl, R.kind, c, ifelse(strcmp(R.kind, 'spot'), '', ...
                sprintf(', ring radius %.2f um', R.radius)), ifelse(isFocus, '', sprintf(' (from the focus spot: x %+.3f, y %+.3f)', ...
                c - focusMid)));
            if ~isempty(R.reason), txt = [txt ' - ' R.reason]; end
        else
            txt = sprintf('xy at %s: no middle found (%s) - the line goes through x %.3f y %.3f as before', lbl, ...
                R.reason, c);
        end
        recXY(end + 1) = struct('scan', nScans, 'round', rnd, 'label', lbl, 'z', z, 'x', S.x, 'y', S.y, 'img', S.img, ...
            'R', R, 'mid', c);
        cnt = counter(k);
        Sx = struct('y', S.y, 'duration', S.duration);
        logScan(rnd, ifelse(isFocus, '-', planeName{k}), ['xy ' ifelse(isFocus, 'focus', 'plane')], mir{k}.name, ...
            axL(axv(k)), cnt, cnt - rs(k), z, Sx, [], NaN, txt, NaN, NaN);
        event(txt);
        showXY(S, R, z, lbl, c, isFocus);
        ok = true;
    end

    function [good, why] = xyRows(img)
        % an xy scan's rows: none flat (all one value: not scanned) and none
        % lost (a row below 60% of BOTH its neighbours, where they carry
        % light: >= 20% of the brightest row - the light can't dip like that
        % in one row). Not "below the others": on a dark film (16 Dec, ~4
        % kcps) the rows away from the spot are just dark, and a defocused
        % ring can fill the scan, so no film level can be read off it.
        good = true; why = '';
        if ~o.lineCheck || size(img, 1) < 3, return; end
        rMean = mean(img, 2); rStd = std(img, 0, 2);
        bad = rStd == 0;
        nb = min(rMean(1:end - 2), rMean(3:end));                       % (rows 2..end-1: the dimmer neighbour)
        bad(2:end - 1) = bad(2:end - 1) | (rMean(2:end - 1) < 0.6 * nb & nb >= 0.2 * max(rMean));
        if any(bad)
            good = false;
            why = sprintf('%d row(s) empty or flat (rows %s)', sum(bad), mat2str(find(bad)'));
        end
    end

    function [S, ok] = scanLine(z, dir)
        % one line along dir ('y' or 'x') at height z through (xC, yC), CHECKED
        % (see THE SCAN CHECK): counting / the stage's place -> scanned again,
        % then stop; odd (a jump, unlike the last line here) -> scanned again,
        % used only if the repeat is fine or shows the same; then it asks
        ok = false; S = []; fOdd = []; nOdd = 0;
        for t = 1:1 + o.scanRetries
            if halted(), return; end
            [S, msg] = rawScan(struct('kind', 'line', 'dir', dir, 'half', o.lineHalf, 'n', o.linePoints), z);
            [good, why] = lineGood(S.p);
            if good, [good, why] = linePlace(S, z, dir); end
            if good
                [odd, whyO, fNow] = lineOdd(S, z, dir);
                if ~odd, ok = true; return; end
                if ~isempty(fOdd) && lineSame(fOdd, fNow)
                    fprintf('   (scan %d: %s - the same in the repeat: taken as real)\n', nScans, whyO);
                    ok = true; return
                end
                fOdd = fNow; nOdd = nOdd + 1; why = whyO;
                fprintf('   (scan %d: %s - scanned again; used only if a repeat agrees)\n', nScans, whyO);
            else
                fOdd = [];
                fprintf('   (scan %d: %s%s - scanned again)\n', nScans, why, ifelse(isempty(msg), '', [': ' msg]));
            end
            if t == 1 + o.scanRetries
                if nOdd > 0 && ~isempty(fOdd)
                    c = ask('scan', sprintf(['%d scans of this line (z %.3f) looked odd and did not repeat (%s). ' ...
                        'Use the last one, or stop here?'], t, z, why), {'use', 'Use the last one'; ...
                        'stop', 'Stop here'});
                    if strcmp(c, 'use'), ok = true; return; end
                    abort(sprintf('a line looked odd %d times (%s): stopped at your answer', t, why));
                    return
                end
                abort(sprintf('a line failed %d times (%s): stopped', t, why));
                return
            end
        end
    end

    function [good, why] = linePlace(S, z, dir)
        % the stage where it was asked (read after the line), the line's span
        good = true; why = '';
        if ~o.lineCheck, return; end
        want = [scanC z];
        fx = [~strcmp(dir, 'x'), ~strcmp(dir, 'y'), true];      % (the fixed axes)
        if isfield(S, 'stage') && numel(S.stage) == 3 && all(isfinite(S.stage))
            off = abs(S.stage(:)' - want);
            if any(off(fx) > o.posTol)
                good = false;
                why = sprintf('the stage was at x %.3f y %.3f z %.3f, not where asked (x %.3f y %.3f z %.3f)', ...
                    S.stage, want);
                return
            end
        end
        c0 = want(1 + strcmp(dir, 'y'));
        pv = c0 + linspace(-o.lineHalf, o.lineHalf, o.linePoints);
        if numel(S.pos) ~= numel(pv) || max(abs(S.pos - pv)) > 0.5 * (pv(2) - pv(1))
            good = false; why = 'the line''s points are not the ones asked';
        end
    end

    function [odd, why, f] = lineOdd(S, z, dir)
        % a jump inside the line (a slip), or unlike the last line at this
        % height (the film level, the two ends: a dark start, a slip)
        odd = false; why = '';
        p = S.p; n = numel(p); ne = min(5, floor(n / 4));
        lv1 = median(p(1:ne)); lv2 = median(p(end - ne + 1:end));
        f = struct('level', (lv1 + lv2) / 2, 'ends', (lv1 - lv2) / max(lv1 + lv2, eps), 'jump', 0, 'jumpAt', 0);
        if ~o.lineCheck, return; end
        nq = max(5, floor(n / 4));
        for sd = 1:2
            if sd == 1, seg = p(1:nq); i0 = 0; else, seg = p(end - nq + 1:end); i0 = n - nq; end
            d = diff(seg); dd = d - median(d);
            s = 1.4826 * median(abs(dd));
            lev = max(median(seg), eps);
            [dm, im] = max(abs(dd));
            if dm >= 6 * max(s, 0.005 * lev) && dm >= 0.10 * lev
                f.jump = d(im) / lev; f.jumpAt = i0 + im;
                odd = true;
                why = sprintf('a jump inside the line (%+.0f%% between points %d and %d)', 100 * f.jump, i0 + im, ...
                    i0 + im + 1);
                return
            end
        end
        iP = find(strcmp({recLines.dir}, dir) & abs([recLines.z] - z) < 1e-3, 1, 'last');
        if isempty(iP), return; end
        % (a dark film - its level below 5% of the line's top, or below 30
        %  kcps: its level and the two ends are counting noise, not a slip)
        if f.level < 0.05 * max(p) || f.level < 30, return; end
        pp = recLines(iP).p; ne2 = min(5, floor(numel(pp) / 4));
        l1 = median(pp(1:ne2)); l2 = median(pp(end - ne2 + 1:end));
        lvP = (l1 + l2) / 2; endsP = (l1 - l2) / max(l1 + l2, eps);
        if lvP > 0 && abs(f.level / lvP - 1) > o.levelJump
            odd = true;
            why = sprintf('the film level %+.0f%% since the last line at this height (scan %d)', ...
                100 * (f.level / lvP - 1), recLines(iP).scan);
        elseif abs(f.ends - endsP) > o.endJump
            odd = true;
            why = sprintf('the two ends unlike the last line at this height (%+.2f -> %+.2f; a dark start or a slip?)', ...
                endsP, f.ends);
        end
    end

    function tf = lineSame(f1, f2)
        % two odd scans of one line show the same (then it is real)
        tf = abs(f1.level / max(f2.level, eps) - 1) < o.levelJump / 2 && abs(f1.ends - f2.ends) < o.endJump / 2;
        if f1.jumpAt > 0 || f2.jumpAt > 0
            tf = tf && abs(f1.jumpAt - f2.jumpAt) <= 1 && sign(f1.jump) == sign(f2.jump);
        end
    end

    function [good, why] = yzRows(img)
        % rows (z) unlike their neighbours: empty or flat (backward) lines
        good = true; why = '';
        if ~o.lineCheck || size(img, 1) < 3, return; end
        rMean = mean(img, 2); rStd = std(img, 0, 2); nr = numel(rMean);
        bad = false(nr, 1);
        for i = 1:nr
            nb = [i - 1, i + 1]; nb = nb(nb >= 1 & nb <= nr);
            mN = mean(rMean(nb)); sN = mean(rStd(nb));
            bad(i) = rMean(i) < 0.6 * mN || rMean(i) > 1.6 * mN || rStd(i) < 0.3 * sN;
        end
        if any(bad)
            good = false;
            why = sprintf('%d row(s) unlike their neighbours (rows %s: empty or flat lines?)', sum(bad), ...
                mat2str(find(bad)'));
        end
    end

    function xTargets()
        % "y like x": the same lines along x - a focus line (the spot's x
        % centre), then each plane folded there; their balances = the targets
        o.target = [0 0];
        say('THE TARGETS: the same lines along x (y should look like x)', ...
            {'an xy scan at the focus, an x line through the spot''s middle; then at each plane an xy scan and an x line through the ring''s middle'});
        [c, ok] = xyMiddle(zF, 'the focus', 1, 0);
        if ~ok, return; end
        focusMid = c; xC = c(1); yC = c(2); scanC = c;
        showLinePlan(true, 'x');
        nowDoing(sprintf('the focus (z %.3f): an x line through the spot''s middle, at y %.3f', zF, scanC(2)));
        [S, ok] = scanLine(zF, 'x');
        if ~ok, return; end
        qx = greenLineBalance(S.p, S.pos, [], struct('W', o.foldHalf));
        logScan(0, '-', 'x focus', '-', '-', NaN, NaN, zF, S, qx, NaN, sprintf(['x focus: spot at x %.3f ' ...
            '(peak +%.0f), film %.0f'], qx.centre, qx.peakLevel, qx.bg), NaN, NaN);
        recLines(end + 1) = struct('scan', nScans, 'round', 0, 'plane', '-', 'kind', 'x focus', 'dir', 'x', 'z', zF, ...
            'pos', S.pos, 'p', S.p, 'q', qx, 'counter', NaN, 'fromStart', NaN);
        showLine(S, qx, true, zF, 'the focus', 'x', 0);
        if ~(qx.ok && isfinite(qx.centre)) || abs(qx.centre - xC) > o.maxShift
            logNote('no clear spot on the x focus line: the targets are 0');
            return
        end
        event(sprintf('x line at the focus: spot centre x %.3f -> the fold for the x plane lines', qx.centre));
        for kp = 1:2
            [c, ok] = xyMiddle(zPl(kp), sprintf('plane %s', planeName{kp}), kp, 0);
            if ~ok, return; end
            m = o.lineHalf - o.foldHalf - 0.1;
            scanC = snap([min(max(c(1), qx.centre - m), qx.centre + m), c(2)]);
            showLinePlan(false, 'x');
            nowDoing(sprintf('plane %s (z %.3f): an x line through the ring''s middle, at y %.3f', planeName{kp}, ...
                zPl(kp), scanC(2)));
            [S, ok] = scanLine(zPl(kp), 'x');
            if ~ok, return; end
            q = greenLineBalance(S.p, S.pos, qx.centre, struct('W', o.foldHalf));
            recLines(end + 1) = struct('scan', nScans, 'round', 0, 'plane', planeName{kp}, 'kind', 'x target', ...
                'dir', 'x', 'z', zPl(kp), 'pos', S.pos, 'p', S.p, 'q', q, 'counter', NaN, 'fromStart', NaN);
            if q.ok
                t = max(-0.5, min(0.5, q.balance));
                o.target(kp) = t;
                txt = sprintf('x balance %+.3f (signal %.1f) -> target of plane %s %+.3f', q.balance, q.signal, ...
                    planeName{kp}, t);
                if abs(q.balance) > 0.3, txt = [txt ' - NOTE: x is not symmetric here either']; end
            else
                txt = sprintf('x line weak (%s): target of plane %s = 0', q.reason, planeName{kp});
            end
            logScan(0, planeName{kp}, 'x target', '-', '-', NaN, NaN, zPl(kp), S, q, qx.centre, txt, NaN, NaN);
            showLine(S, q, false, zPl(kp), sprintf('plane %s', planeName{kp}), 'x', kp);
            event(sprintf('x line at plane %s: balance %+.3f -> the TARGET for y there %+.3f', planeName{kp}, ...
                q.balance, o.target(kp)));
        end
        fprintf('   THE TARGETS (y like x): plane A %+.3f, plane B %+.3f\n', o.target);
    end

    function Y = doYZ(label)
        % one YZ scan (fast) through the spot: the whole shape
        Y = [];
        if halted(), return; end
        say(sprintf('YZ scan (%s)', label), {sprintf('y %.2f..%.2f um, z %.2f..%.2f um', yC - o.yzHalf, ...
            yC + o.yzHalf, zF + o.yzRange(1), zF + o.yzRange(2))});
        zv = zF + linspace(o.yzRange(1), o.yzRange(2), o.yzPointsZ);
        for t = 1:2
            scanC = [xC yC];        % (through the focus spot's middle)
            [S, msg] = rawScan(struct('kind', 'yz', 'half', o.yzHalf, 'n', o.yzPointsY, 'zv', zv), zv);
            [good, why] = lineGood(S.img(:)');
            if good, [good, why] = yzRows(S.img); end
            if good, break; end
            fprintf('   (YZ scan %d: %s%s)\n', nScans, why, ifelse(isempty(msg), '', [': ' msg]));
            if t == 2, fprintf('   (YZ scan not usable - the run goes on)\n'); return; end
        end
        Y = greenYZBalance(S.img, S.y, S.z, struct('W', o.foldHalf));
        Y.img = S.img; Y.y = S.y; Y.z = S.z; Y.label = label; Y.scan = nScans; Y.time = datestr(now, 'HH:MM:SS');
        Y.counters = finalPos();
        yzs{end + 1} = Y;
        if Y.ok
            txt = sprintf('YZ %s: focus z %.3f, spot y %.3f, balance below %+.2f (%d rows), above %+.2f (%d rows)', ...
                label, Y.zFocus, Y.centre, Y.below, Y.nBelow, Y.above, Y.nAbove);
        else
            txt = sprintf('YZ %s: %s', label, Y.reason);
        end
        if Y.ok && abs(Y.zFocus - zF) > 0.5
            txt = sprintf('%s - NOTE: the focus looks %.2f um from zFocus', txt, Y.zFocus - zF);
        end
        Sx = struct('y', S.y, 'duration', S.duration);
        logScan(curRound, '-', ['YZ ' label], '-', '-', NaN, NaN, NaN, Sx, [], NaN, txt, Y.below, Y.above);
        showYZ(Y);
        saveYZ(Y);
    end

    function [S, msg] = rawScan(oo, z)
        msg = ''; lastwarn('');
        oo.pixelTime = o.pixelTime; oo.fastScan = o.fastScan; oo.autoSave = o.autoSave;
        c = scanC;              % (set by the caller just before: the line / xy scan's middle)
        t0 = tic;
        try
            if ~isempty(o.scanFcn), S = o.scanFcn(c, z, oo); else, S = labScan(c, z, oo); end
        catch e
            msg = e.message;
            S = struct();
        end
        nScans = nScans + 1;
        S.duration = toc(t0);
        yv = c(2) + linspace(-oo.half, oo.half, oo.n);
        if strcmp(oo.kind, 'line')
            pv = c(1 + strcmp(oo.dir, 'y')) + linspace(-oo.half, oo.half, oo.n);
            if ~isfield(S, 'p') || ~isfield(S, 'pos') || numel(S.p) ~= oo.n || numel(S.pos) ~= oo.n
                S.p = zeros(1, oo.n); S.pos = pv;
            end
            S.p = double(S.p(:)'); S.pos = double(S.pos(:)');
            S.y = S.pos;            % (for the log: the line's span)
        elseif strcmp(oo.kind, 'xy')
            xv = c(1) + linspace(-oo.half, oo.half, oo.n);
            if ~isfield(S, 'img') || ~isequal(size(S.img), [oo.n oo.n]), S.img = zeros(oo.n); S.x = xv; S.y = yv; end
            if ~isfield(S, 'x') || numel(S.x) ~= oo.n, S.x = xv; end
            if ~isfield(S, 'y') || numel(S.y) ~= oo.n, S.y = yv; end
            S.img = double(S.img); S.x = double(S.x(:)'); S.y = double(S.y(:)');
        else
            nz = numel(oo.zv);
            if ~isfield(S, 'img') || ~isequal(size(S.img), [nz oo.n]), S.img = zeros(nz, oo.n); S.y = yv; S.z = oo.zv; end
            S.img = double(S.img);
        end
        if isempty(msg), msg = lastwarn; end
    end

    function S = labScan(c, z, oo)
        % the lab's stage scanner: a y line at (x, z) or an x line at (y, z), an
        % xy scan at z (rows = y, as the GUI's xy scans), or a YZ scan at x
        sp = StageScanParams();
        hw = oo.half;
        if strcmp(oo.kind, 'line') && strcmp(oo.dir, 'y')
            sp.from = [c(1), c(2) - hw, z];
            sp.to = [c(1), c(2) + hw, z];
            sp.numPoints = [1 oo.n 1];
            sp.fixedPos = [c(1) c(2) z];
            sp.isFixed = [true false true];
        elseif strcmp(oo.kind, 'line')
            sp.from = [c(1) - hw, c(2), z];
            sp.to = [c(1) + hw, c(2), z];
            sp.numPoints = [oo.n 1 1];
            sp.fixedPos = [c(1) c(2) z];
            sp.isFixed = [false true true];
        elseif strcmp(oo.kind, 'xy')
            sp.from = [c(1) - hw, c(2) - hw, z];
            sp.to = [c(1) + hw, c(2) + hw, z];
            sp.numPoints = [oo.n oo.n 1];
            sp.fixedPos = [c(1) c(2) z];
            sp.isFixed = [false false true];
        else
            sp.from = [c(1), c(2) - hw, min(oo.zv)];
            sp.to = [c(1), c(2) + hw, max(oo.zv)];
            sp.numPoints = [1 oo.n numel(oo.zv)];
            sp.fixedPos = [c(1) c(2) mean(oo.zv)];
            sp.isFixed = [true false false];
        end
        sp.pixelTime = oo.pixelTime;
        sp.continuous = false;
        sp.fastScan = oo.fastScan;
        sp.autoSave = oo.autoSave;
        sp.isMWContrastScan = false;
        if ~isequal(scanner.mStageName, stageName), scanner.switchTo(stageName); end
        scanner.startScan(sp);
        img = scanner.mScan;
        if strcmp(oo.kind, 'line')
            v = sp.getFirstScanAxisVector();
            if isempty(img) || ~isnumeric(img) || numel(img(:, 1)) ~= numel(v), img = zeros(numel(v), 1); end
            S = struct('p', double(img(:, 1))', 'pos', double(v(:))');
            try, S.stage = [stage.Pos('x') stage.Pos('y') stage.Pos('z')]; catch, end   % (the check: where it was)
        elseif strcmp(oo.kind, 'xy')
            xv = sp.getFirstScanAxisVector(); yv = sp.getSecondScanAxisVector();
            nx = numel(xv); ny = numel(yv);
            if isempty(img) || ~isnumeric(img), img = zeros(ny, nx); end
            img = double(img(:, :, 1));
            if isequal(size(img), [nx ny]) && nx ~= ny, img = img'; end     % (rows must be y)
            if ~isequal(size(img), [ny nx]), img = zeros(ny, nx); end
            S = struct('img', img, 'x', double(xv(:))', 'y', double(yv(:))');
        else
            yv = sp.getFirstScanAxisVector(); zv = sp.getSecondScanAxisVector();
            ny = numel(yv); nz = numel(zv);
            if isempty(img) || ~isnumeric(img), img = zeros(nz, ny); end
            img = double(img(:, :, 1));
            if isequal(size(img), [ny nz]) && ny ~= nz, img = img'; end     % (rows must be z)
            if ~isequal(size(img), [nz ny]), img = zeros(nz, ny); end
            S = struct('img', img, 'y', double(yv(:))', 'z', double(zv(:))');
        end
    end

    function moveN(k, n)
        n = round(n);
        if n == 0, return; end
        d = [0 0]; d(axv(k)) = n;
        nowDoing(sprintf('MOVING %s: %+d steps', mirTxt(k), n));
        mir{k}.moveBy(d);
        event(sprintf('MOVED %s %+d steps (now %+d from the run''s start)', mirTxt(k), n, counter(k) - rs(k)));
        if o.settle_s > 0, pause(o.settle_s); end
    end

    function s = mirTxt(k)
        % e.g. 'green1 y (Ch2)'
        s = sprintf('%s %s (Ch%d)', mir{k}.name, axL(axv(k)), mir{k}.channels(axv(k)));
    end

    function c = counter(k)
        pp = mir{k}.getPosition();
        c = pp(axv(k));
    end

    function n = clampTravel(k, n)
        % keep the mirror axis within maxTravel of its place at the start of the run
        c = counter(k);
        lo = rs(k) - o.maxTravel - c; hi = rs(k) + o.maxTravel - c;
        n = min(max(round(n), lo), hi);      % (a last small move up to the limit is fine)
    end

    function s = finalPos()
        s = struct();
        for kk = 1:2, s.(mir{kk}.name) = mir{kk}.getPosition(); end
    end

    function [good, why] = lineGood(p)
        good = true; why = '';
        p = double(p(:)');
        if isempty(p) || all(p == 0), good = false; why = 'empty (all zeros)'; return; end
        if any(~isfinite(p)), good = false; why = 'not a number in the scan'; return; end
        nz = sum(p == 0);
        if nz > max(1, 0.05 * numel(p)), good = false; why = sprintf('%d points exactly 0 (counting out of step)', nz); return; end
        md = median(p(p > 0));
        % an absurd point: > 20x the median AND alone (its neighbours below a
        % quarter of it). A real bright spot on a dark line spans several
        % points (16 Dec 16:28: the bead at plane A stopped the run here)
        if md > 0
            for i = find(p > 20 * md)
                nb = p(max(1, i - 1):min(numel(p), i + 1)); nb(nb == p(i)) = [];
                if isempty(nb) || all(nb < 0.25 * p(i))
                    good = false; why = sprintf('an absurd point (%.0f, > 20x the median %.0f, alone)', p(i), md);
                    return
                end
            end
        end
    end

    % ---------------- questions, stop ----------------
    function c = ask(kind, question, optsQ)
        fprintf('\n   QUESTION (%s): %s\n', kind, question);
        safe = struct('dim', 'stop', 'sym', 'stay', 'limit', 'stay', 'lost', 'stay', 'plane', 'continue', 'scan', 'stop', ...
            'first', 'back');
        if ~isempty(o.answerFcn)
            info = struct('kind', kind, 'question', question, 'plane', planeName{curPlane}, 'round', curRound, ...
                'balance', lastB, 'options', {optsQ(:, 1)'});
            c = o.answerFcn(kind, info);
        elseif ~o.ask
            c = safe.(kind);
        elseif ~isempty(V) && isvalid(V.f)
            set(V.q, 'String', question, 'Visible', 'on');
            for i = 1:3
                if i <= size(optsQ, 1)
                    set(V.b(i), 'String', optsQ{i, 2}, 'Visible', 'on');
                else
                    set(V.b(i), 'Visible', 'off');
                end
            end
            viewAnswer = 0;
            while isvalid(V.f) && viewAnswer == 0 && ~strcmp(userKind, 'now')
                drawnow; pause(0.1);
            end
            if isvalid(V.f), set([V.q V.b], 'Visible', 'off'); end
            if viewAnswer > 0, c = optsQ{viewAnswer, 1}; else, c = safe.(kind); end
        else
            for i = 1:size(optsQ, 1), fprintf('     %d = %s\n', i, optsQ{i, 2}); end
            i = input('   your choice (number): ');
            if isempty(i) || ~isnumeric(i) || i < 1 || i > size(optsQ, 1), c = safe.(kind); else, c = optsQ{i, 1}; end
        end
        if ~any(strcmp(c, optsQ(:, 1))), c = safe.(kind); end
        fprintf('   -> %s\n', optsQ{strcmp(optsQ(:, 1), c), 2});
        logNote(sprintf('asked (%s): %s', kind, c));
    end

    function abort(why)
        if isempty(abortWhy), abortWhy = why; end
        userKind = 'abort';
        fprintf('   STOPPING: %s\n', why);
        if ~isempty(V) && isvalid(V.f), setText({['STOPPED: ' why]}); end
    end

    function tf = halted()
        tf = any(strcmp(userKind, {'now', 'abort'}));
    end

    function tf = userStop()
        if ~isempty(V) && isvalid(V.f), drawnow; end
        tf = ~isempty(userKind) && ~strcmp(userKind, 'finish');     % (Finish lets the plane end)
    end

    % ---------------- log ----------------
    function logScan(rnd, pl, note, mname, axn, cnt, fromStart, z, S, q, fc, txt, yb, ya)
        line = sprintf('   scan %3d  %s  round %d plane %s %-22s | %s %s %s | %s | %.1f s | %s', nScans, ...
            datestr(now, 'HH:MM:SS'), rnd, pl, note, mname, axn, ifelse(isfinite(cnt), sprintf('%d (%+d)', cnt, ...
            fromStart), '-'), ifelse(isfinite(z), sprintf('z %.3f', z), 'YZ'), S.duration, txt);
        fprintf('%s\n', line);
        scanLog{end + 1} = line;
        bh = NaN;
        if ~isempty(q) && ~strcmp(note, 'focus') && ~startsWith(note, 'x') && ~startsWith(note, 'xy') && ...
                ~startsWith(note, 'YZ'), bh = q.balance; end
        scanHist(end + 1) = struct('scan', nScans, 'plane', pl, 'kind', note, 'balance', bh, ...
            'c1', counter(1) - rs(1), 'c2', counter(2) - rs(2));
        if isempty(csvFile), return; end
        fid = fopen(csvFile, 'a');
        if fid < 0, return; end
        bal = NaN; bgv = NaN; sgn = NaN; lc = NaN; rel = NaN;
        if ~isempty(q)
            bal = q.balance; bgv = q.bg; sgn = q.signal; lc = q.centre;
            ip = find(strcmp(planeName, pl));
            if strcmp(note, 'focus'), rel = bgv / Lref0; elseif ~isempty(ip), rel = bgv / bgRef0(ip); end
        end
        fprintf(fid, ['%d,%s,%d,%s,%s,%s,%s,%g,%g,%.4f,%.4f,%.4f,%.4f,%.4f,%d,%g,%d,%.2f,%.4f,%.4f,%.1f,%.3f,%.2f,' ...
            '%.4f,%.3f,%.3f,"%s"\n'], nScans, datestr(now, 'HH:MM:SS'), rnd, pl, strrep(note, ',', ';'), mname, axn, ...
            cnt, fromStart, z, scanC(1), scanC(2), min(S.y), max(S.y), numel(S.y), 1000 * o.pixelTime, o.fastScan, S.duration, fc, ...
            bal, bgv, rel, sgn, lc, yb, ya, strrep(strrep(txt, '"', ''''), ',', ';'));
        fclose(fid);
    end

    function logNote(t)
        fprintf('   (%s)\n', t);
        scanLog{end + 1} = ['   note: ' t];
        event(t);
    end

    function s = pct(v, ref)
        if isfinite(ref) && ref > 0, s = sprintf('%.0f%% of the start', 100 * v / ref); else, s = 'the reference'; end
    end

    function s = pTxt(P)
        s = sprintf('%+.2f -> %+.2f (%+d steps)', P.bStart, P.bEnd, P.cntEnd - P.cntStart);
    end

    function txt = summaryText()
        pl = arrayfun(@(PP) ['  ' PP.resultLine], planes, 'UniformOutput', false);
        yl = cellfun(@(Y) sprintf('  YZ %-14s %s: %s', Y.label, Y.time, ifelse(Y.ok, sprintf(['focus z %.3f, spot y ' ...
            '%.3f, balance below %+.2f, above %+.2f'], Y.zFocus, Y.centre, Y.below, Y.above), Y.reason)), yzs, ...
            'UniformOutput', false);
        ul = cell(1, 2);
        for kk = 1:2
            d = mir{kk}.getPosition() - startPos.(mir{kk}.name);
            ul{kk} = sprintf('  %s moved %s from the start; to go back (open loop, + and - steps differ): %s', ...
                mir{kk}.name, mat2str(d), sprintf('PiezoMirrors.get(''%s'').moveBy(%s)', mir{kk}.name, mat2str(-d)));
        end
        if strcmp(mir{1}.name, mir{2}.name), ul = ul(1); end
        if numel(o.target) == 2
            tt = sprintf('targets (the x balance at each plane: y like x): A %+.3f, B %+.3f', o.target);
        else
            tt = 'targets: not measured yet';
        end
        txt = sprintf(['\n==== GREEN alignment, 2 z points (line scans)  %s ====\n%s\nspot at x %.3f, y %.3f um; %s\n' ...
            '%s\n%s\n%s\n%s\n%d scans (every scan: scans.csv)\nstopped: %s\n'], datestr(now, 'yyyy-mm-dd HH:MM:SS'), ...
            settingsLine, xC, y0, tt, strjoin(pl, newline), strjoin(roundLog, newline), strjoin(yl, newline), ...
            strjoin(ul, newline), nScans, stopReasonNow());
    end

    function s = stopReasonNow()
        if isempty(stopReason), s = '(running)'; else, s = stopReason; end
    end

    function writeSummary()
        if isempty(runDir), return; end
        fid = fopen(fullfile(runDir, 'summary.txt'), 'w');
        if fid < 0, return; end
        fprintf(fid, '%s', summaryText());
        fclose(fid);
    end

    function saveYZ(Y)
        if isempty(runDir), return; end
        try
            f = figure('Visible', 'off', 'Color', 'w', 'Position', [100 100 420 640]);
            ax = axes('Parent', f);
            drawYZ(ax, Y);
            print(f, fullfile(runDir, sprintf('yz_%d.png', numel(yzs))), '-dpng', '-r100');
            close(f);
        catch e
            fprintf('   (YZ picture not saved: %s)\n', e.message);
        end
    end

    function drawYZ(ax, Y)
        imagesc(ax, Y.y, Y.z, Y.img); axis(ax, 'xy'); colormap(ax, parula); colorbar(ax);
        hold(ax, 'on');
        if isfinite(Y.centre), plot(ax, Y.centre * [1 1], Y.z([1 end]), 'w--', 'LineWidth', 1); end
        for kk = 1:2, plot(ax, Y.y([1 end]), zPl(kk) * [1 1], 'r:', 'LineWidth', 1.2); end
        hold(ax, 'off');
        xlabel(ax, 'y [\mum]'); ylabel(ax, 'z [\mum]');
        if Y.ok
            title(ax, {sprintf('YZ %s', Y.label), sprintf('below %+.2f, above %+.2f', Y.below, Y.above)}, 'FontSize', 10);
        else
            title(ax, {sprintf('YZ %s', Y.label), Y.reason}, 'FontSize', 10);
        end
    end

    % ---------------- the window ----------------
    function W = makeView()
        % the window: a banner (what it is doing NOW), the xy scans at the
        % focus and at the plane (the middle found, where the line goes), the
        % latest line, the YZ scans; below: the y balance at each plane and
        % the mirrors' steps scan by scan, and the log (newest at the top)
        W = struct();
        W.f = figure('Name', 'GREEN alignment - 2 z points: xy scan -> the middle -> a line through it', ...
            'NumberTitle', 'off', 'Color', 'w', 'Position', [40 40 1400 820], 'CloseRequestFcn', @(h, ~) viewClose(h));
        W.now = uicontrol(W.f, 'Style', 'text', 'Units', 'normalized', 'Position', [0.01 0.945 0.98 0.045], ...
            'HorizontalAlignment', 'left', 'BackgroundColor', [0.92 0.95 1], 'FontSize', 12, 'FontWeight', 'bold', ...
            'String', 'Starting');
        W.axXYf = axes('Parent', W.f, 'Position', [0.035 0.56 0.165 0.32]);
        W.axXYp = axes('Parent', W.f, 'Position', [0.235 0.56 0.165 0.32]);
        W.axLine = axes('Parent', W.f, 'Position', [0.44 0.56 0.30 0.32]);
        W.axYZ0 = axes('Parent', W.f, 'Position', [0.775 0.56 0.08 0.32]);
        W.axYZ = axes('Parent', W.f, 'Position', [0.895 0.56 0.08 0.32]);
        W.axBal = axes('Parent', W.f, 'Position', [0.045 0.31 0.40 0.17]);
        W.axCnt = axes('Parent', W.f, 'Position', [0.045 0.13 0.40 0.12]);
        uicontrol(W.f, 'Style', 'text', 'Units', 'normalized', 'Position', [0.48 0.48 0.4 0.025], ...
            'HorizontalAlignment', 'left', 'BackgroundColor', 'w', 'FontSize', 9, 'FontWeight', 'bold', ...
            'String', 'What happened (newest at the top; also in scans.csv and summary.txt)');
        W.txt = uicontrol(W.f, 'Style', 'listbox', 'Units', 'normalized', 'Position', [0.48 0.13 0.51 0.35], ...
            'FontSize', 9, 'FontName', 'Consolas', 'String', {}, 'Max', 2, 'Min', 0, 'Value', []);
        W.q = uicontrol(W.f, 'Style', 'text', 'Units', 'normalized', 'Position', [0.01 0.005 0.46 0.095], ...
            'HorizontalAlignment', 'left', 'BackgroundColor', 'w', 'FontSize', 10, 'FontWeight', 'bold', ...
            'ForegroundColor', [0.65 0.25 0], 'Visible', 'off');
        W.b = gobjects(1, 3);
        for i = 1:3
            W.b(i) = uicontrol(W.f, 'Style', 'pushbutton', 'Units', 'normalized', ...
                'Position', [0.48 + 0.115 * (i - 1) 0.02 0.11 0.06], 'FontSize', 9, 'Visible', 'off', ...
                'Callback', @(~, ~) setAnswer(i));
        end
        W.stop = uicontrol(W.f, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.83 0.02 0.07 0.06], ...
            'String', 'STOP', 'FontSize', 11, 'FontWeight', 'bold', 'BackgroundColor', [1 0.8 0.8], ...
            'Callback', @(~, ~) reqStop('now'));
        W.fin = uicontrol(W.f, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.905 0.02 0.085 0.06], ...
            'String', 'Finish (this plane)', 'FontSize', 9, 'Callback', @(~, ~) reqStop('finish'));
        W.onStop = [];
        title(W.axXYf, {'xy at THE FOCUS', '(not yet)'}, 'FontSize', 9);
        title(W.axXYp, {'xy at a PLANE', '(not yet)'}, 'FontSize', 9);
        title(W.axLine, 'the latest line (not yet)', 'FontSize', 10);
        title(W.axYZ0, 'YZ before', 'FontSize', 9); title(W.axYZ, 'YZ latest', 'FontSize', 9);
        title(W.axBal, 'the y balance at each plane, scan by scan', 'FontSize', 9);
        title(W.axCnt, 'each mirror: steps from the run''s start', 'FontSize', 9);
        drawnow;
    end

    function setAnswer(i)
        viewAnswer = i;
    end

    function reqStop(kind)
        if strcmp(userKind, 'now') || strcmp(userKind, 'abort'), return; end
        userKind = kind;
        if strcmp(kind, 'now')
            fprintf('   STOP pressed: stopping now\n');
            event('STOP pressed: stopping now, the mirrors stay where they are');
            if ~isempty(V) && isfield(V, 'onStop') && ~isempty(V.onStop), try, V.onStop(); catch, end, end
        else
            fprintf('   Finish pressed: ending after this plane\n');
            event('Finish pressed: ending after this plane');
        end
    end

    function viewClose(h)
        reqStop('now');
        delete(h);
    end

    function say(hdr, body)
        % a new step: the banner shows where in the run (hdr) and the step;
        % the step goes to the log
        ctx = hdr;
        for i = 1:numel(body), event(body{i}); end
        if isempty(V) || ~isvalid(V.f), return; end
        if isempty(body), b1 = ''; else, b1 = body{1}; end
        set(V.now, 'String', sprintf('%s   |   %s', hdr, b1));
        drawnow;
    end

    function nowDoing(t)
        % the banner: where in the run, and what it is doing at this moment
        if isempty(V) || ~isvalid(V.f), return; end
        if isempty(ctx), s = ['NOW: ' t]; else, s = sprintf('%s   |   NOW: %s', ctx, t); end
        set(V.now, 'String', s);
        drawnow;
    end

    function event(t)
        % one line in the window's log (newest first)
        events = [{sprintf('%s  %s', datestr(now, 'HH:MM:SS'), t)}, events];
        if numel(events) > 300, events = events(1:300); end
        if isempty(V) || ~isvalid(V.f), return; end
        set(V.txt, 'String', events, 'Value', []);
        drawnow;
    end

    function setText(lines)
        % the end (DONE / STOPPED): in the banner and the log
        if isempty(V) || ~isvalid(V.f), return; end
        for i = numel(lines):-1:1, event(lines{i}); end
        set(V.now, 'String', lines{1}, 'BackgroundColor', ifelse(startsWith(lines{1}, 'DONE'), [0.88 1 0.88], ...
            [1 0.9 0.85]));
        showPath();
        drawnow;
    end

    function showXY(S, R, z, lbl, c, isFocus)
        % the xy scan at z: + = the middle found (where the line goes); at a
        % plane also x = the focus spot's middle (their difference = the lean)
        if isempty(V) || ~isvalid(V.f), return; end
        if isFocus, ax = V.axXYf; else, ax = V.axXYp; end
        cla(ax);
        imagesc(ax, S.x, S.y, S.img); axis(ax, 'xy', 'image'); colormap(ax, parula);
        hold(ax, 'on');
        if R.ok && ~isempty(R.ridge)
            plot(ax, R.ridge(:, 1), R.ridge(:, 2), 'w.', 'MarkerSize', 7);
            t = linspace(0, 2 * pi, 90);
            plot(ax, c(1) + R.radius * cos(t), c(2) + R.radius * sin(t), 'w-', 'LineWidth', 0.8);
        end
        plot(ax, c(1), c(2), 'r+', 'MarkerSize', 16, 'LineWidth', 2);
        if ~isFocus, plot(ax, focusMid(1), focusMid(2), 'wx', 'MarkerSize', 11, 'LineWidth', 1.8); end
        hold(ax, 'off');
        xlim(ax, S.x([1 end])); ylim(ax, S.y([1 end]));
        xlabel(ax, 'x [\mum]'); ylabel(ax, 'y [\mum]');
        if R.ok, kd = R.kind; else, kd = 'no middle found'; end
        if isFocus
            title(ax, {sprintf('xy at THE FOCUS, z %.3f', z), sprintf('+ = spot middle (%.3f, %.3f)', c)}, 'FontSize', 9);
        else
            title(ax, {sprintf('xy at %s, z %.3f (%+.2f um)', upper(lbl), z, z - zF), sprintf(['+ %s middle; x focus; ' ...
                'off (%+.2f, %+.2f)'], kd, c - focusMid)}, 'FontSize', 9);
        end
        drawnow;
    end

    function showLinePlan(isFocus, dir)
        % on the xy scan: where the line goes (red dashed)
        if isempty(V) || ~isvalid(V.f), return; end
        if isFocus, ax = V.axXYf; else, ax = V.axXYp; end
        xl = xlim(ax); yl = ylim(ax);
        hold(ax, 'on');
        if strcmp(dir, 'y')
            plot(ax, scanC(1) * [1 1], scanC(2) + o.lineHalf * [-1 1], '--', 'Color', [1 0.3 0.3], 'LineWidth', 1.5);
        else
            plot(ax, scanC(1) + o.lineHalf * [-1 1], scanC(2) * [1 1], '--', 'Color', [1 0.3 0.3], 'LineWidth', 1.5);
        end
        hold(ax, 'off');
        xlim(ax, xl); ylim(ax, yl);
        drawnow;
    end

    function showLine(S, q, isFocus, z, lbl, dir, k)
        % the latest line: at a plane the fold window's two sides (blue = the
        % - side, orange = the + side), the fold (green: the focus spot's
        % centre), the line mirrored at the fold (red dashed) and the ring's
        % middle along the line (red dotted)
        if isempty(V) || ~isvalid(V.f), return; end
        ax = V.axLine;
        cla(ax); hold(ax, 'on');
        c = q.c; yTop = max(1, max(S.p) * 1.1);
        if isfinite(c) && ~isFocus
            patch(ax, c + [-o.foldHalf 0 0 -o.foldHalf], [0 0 yTop yTop], [0.85 0.92 1], 'EdgeColor', 'none', ...
                'DisplayName', sprintf('-%s side', dir));
            patch(ax, c + [0 o.foldHalf o.foldHalf 0], [0 0 yTop yTop], [1 0.9 0.8], 'EdgeColor', 'none', ...
                'DisplayName', sprintf('+%s side', dir));
        end
        plot(ax, S.pos, S.p, 'k.-', 'DisplayName', 'the line');
        if isfinite(c)
            plot(ax, 2 * c - S.pos, S.p, '--', 'Color', [0.8 0.2 0.2], 'DisplayName', 'mirrored at the fold');
            plot(ax, c * [1 1], [0 yTop], '-', 'Color', [0 0.6 0], 'LineWidth', 1.5, 'DisplayName', ...
                ifelse(isFocus, 'spot centre', 'fold = focus spot'));
        end
        key = sprintf('z%d', round(1000 * z));
        if ~isFocus && isfield(lastMid, key)
            mm = lastMid.(key)(1 + strcmp(dir, 'y'));
            plot(ax, mm * [1 1], [0 yTop], ':', 'Color', [0.85 0 0], 'LineWidth', 1.5, 'DisplayName', 'ring middle');
        end
        if isfinite(q.bg), plot(ax, S.pos([1 end]), q.bg * [1 1], ':', 'Color', [0.5 0.5 0.5], 'DisplayName', 'background'); end
        hold(ax, 'off');
        xlim(ax, S.pos([1 end])); ylim(ax, [0 yTop]);
        xlabel(ax, sprintf('%s [\\mum]', dir)); ylabel(ax, 'kcps');
        if isFocus
            title(ax, {sprintf('%s line at THE FOCUS (z %.3f), through the spot''s middle', dir, z), ...
                sprintf('spot centre %s = %.3f: the fold (green) for the plane lines', dir, q.centre)}, 'FontSize', 10);
        elseif strcmp(dir, 'x')
            title(ax, {sprintf('x line at %s (z %.3f), through the ring''s middle', upper(lbl), z), ...
                sprintf('x balance %+.3f: the TARGET for the y lines there', q.balance)}, 'FontSize', 10);
        else
            tg = NaN; if k >= 1 && numel(o.target) == 2, tg = o.target(k); end
            title(ax, {sprintf('y line at %s (z %.3f), through the ring''s middle', upper(lbl), z), ...
                sprintf('balance %+.3f -> target %+.2f   (+ = more light in the blue, -y, side)', q.balance, tg)}, ...
                'FontSize', 10);
        end
        legend(ax, 'Location', 'northeastoutside', 'FontSize', 7);
        drawnow;
    end

    function showPath()
        % scan by scan: the y balance at each plane (dashed: its target), and
        % each mirror's steps from the run's start
        if isempty(V) || ~isvalid(V.f) || isempty(scanHist), return; end
        col = {[0 0.45 0.74], [0.85 0.33 0.1]};
        sc = [scanHist.scan];
        xr = [min(sc) - 0.5, max(sc) + 0.5];
        ax = V.axBal; cla(ax); hold(ax, 'on');
        for kk = 1:2
            j = strcmp({scanHist.plane}, planeName{kk}) & isfinite([scanHist.balance]);
            if any(j)
                plot(ax, sc(j), [scanHist(j).balance], '.-', 'Color', col{kk}, 'MarkerSize', 12, ...
                    'DisplayName', sprintf('plane %s (z %.2f), %s', planeName{kk}, zPl(kk), mirTxt(kk)));
            end
            if numel(o.target) == 2
                plot(ax, xr, o.target(kk) * [1 1], '--', 'Color', col{kk}, 'DisplayName', ...
                    sprintf('target %s %+.2f', planeName{kk}, o.target(kk)));
            end
        end
        hold(ax, 'off');
        xlim(ax, xr); ylim(ax, [-1.05 1.05]);
        ylabel(ax, 'y balance');
        title(ax, 'the y balance at each plane, scan by scan (dashed = its target)', 'FontSize', 9);
        legend(ax, 'Location', 'best', 'FontSize', 7);
        ax = V.axCnt; cla(ax); hold(ax, 'on');
        stairs(ax, sc, [scanHist.c1], '-', 'Color', col{1}, 'LineWidth', 1.5, 'DisplayName', mirTxt(1));
        stairs(ax, sc, [scanHist.c2], '-', 'Color', col{2}, 'LineWidth', 1.5, 'DisplayName', mirTxt(2));
        hold(ax, 'off');
        xlim(ax, xr);
        xlabel(ax, 'scan number (time \rightarrow)'); ylabel(ax, 'steps');
        title(ax, sprintf('each mirror: steps from the run''s start (limit \\pm%d)', o.maxTravel), 'FontSize', 9);
        legend(ax, 'Location', 'best', 'FontSize', 7);
        drawnow;
    end

    function showYZ(Y)
        if isempty(V) || ~isvalid(V.f), return; end
        if numel(yzs) == 1, drawYZ(V.axYZ0, Y); end
        drawYZ(V.axYZ, Y);
        drawnow;
    end
end

% =====================================================================
function o = defaults(opts)
o = struct('zFocus', [], 'zPlanes', [], 'centre', [], 'planeMirrors', {{'green1', 'green2'}}, ...
    'mirrorAxis', struct('green1', 2, 'green2', 2), 'knownDir', struct('green1', 0, 'green2', 0), ...
    'target', [], 'targetFromX', true, 'lineHalf', 2.0, 'linePoints', 41, 'xyHalf', 1.2, 'xyPoints', 25, ...
    'pixelTime', 0.015, 'fastScan', true, ...
    'autoSave', [], ...
    'foldHalf', 1.2, 'step', 20, 'maxFirst', 100, 'minStep', 1, 'maxStep', 50, 'gain', 0.8, 'maxTravel', 400, ...
    'maxMoves', 10, 'backMoves', 15, 'maxCycles', 5, 'tolB', 0.1, 'symTol', 0.08, 'clearB', 0.08, 'dimFrac', 0.5, 'followAt', 0.3, ...
    'maxShift', 1.5, 'yzBefore', true, 'yzAfter', true, 'yzHalf', 2.0, 'yzPointsY', 41, 'yzRange', [-4 4], ...
    'yzPointsZ', 33, 'scanRetries', 2, 'lineCheck', true, 'levelJump', 0.5, 'endJump', 0.15, 'posTol', 0.1, 'settle_s', 0.2, 'live', true, 'ask', true, 'askEachPlane', true, ...
    'outDir', 'C:\lab\piezoMirrorCalibration', 'json', [], 'stageName', '', 'keepOpen', false, ...
    'scanFcn', [], 'answerFcn', []);
fn = fieldnames(opts);
for k = 1:numel(fn)
    if ~isfield(o, fn{k}), error('alignGreenLine:opts', 'Unknown option "%s".', fn{k}); end
    if any(strcmp(fn{k}, {'mirrorAxis', 'knownDir'})) && isstruct(opts.(fn{k}))
        g = fieldnames(opts.(fn{k}));
        for j = 1:numel(g), o.(fn{k}).(g{j}) = opts.(fn{k}).(g{j}); end
    else
        o.(fn{k}) = opts.(fn{k});
    end
end
if isempty(o.json)
    try, o.json = PiezoMirrorGui.DEFAULT_JSON; catch, o.json = []; end
end
if numel(o.zPlanes) ~= 2, error('alignGreenLine:opts', 'zPlanes = [zA zB] (um): the 2 z points.'); end
if isempty(o.zFocus) || numel(o.zFocus) ~= 1
    error('alignGreenLine:opts', 'zFocus (um): the focus height (the brightest row of the YZ scan).');
end
if ~iscell(o.planeMirrors) || numel(o.planeMirrors) ~= 2
    error('alignGreenLine:opts', 'planeMirrors = {mirror for plane A, mirror for plane B}, e.g. {''green1'', ''green2''}.');
end
o.planeMirrors = cellfun(@char, o.planeMirrors, 'UniformOutput', false);
for k = 1:2
    nm = o.planeMirrors{k};
    if ~isfield(o.mirrorAxis, nm) || ~ismember(o.mirrorAxis.(nm), [1 2])
        error('alignGreenLine:opts', 'mirrorAxis.%s = 1 or 2 (the mirror axis that moves the spot along y).', nm);
    end
    if ~isfield(o.knownDir, nm) || ~ismember(o.knownDir.(nm), [-1 1])
        error('alignGreenLine:knownDir', ['Give knownDir.%s = +1 or -1 (there is no probe any more): +1 if a + step ' ...
            'on its y channel moves the light at its plane toward +y (relative to the spot at the focus), -1 toward ' ...
            '-y. Find it with PiezoMirrorGui([], ''green'', [], false) and a y line at the plane.'], nm);
    end
end
if numel(o.target) == 1, o.target = o.target * [1 1]; end
if ~isempty(o.target) && numel(o.target) ~= 2, error('alignGreenLine:opts', 'target = [tA tB] (or [] = from the x lines).'); end
if isempty(o.target) && ~o.targetFromX, o.target = [0 0]; end
% Small values are allowed (the user, 16 Dec 2026: "allow me to enter small
% values as I want"): only what can't work is refused; small is a warning.
if any(abs(o.zPlanes - o.zFocus) < 0.02)
    error('alignGreenLine:opts', 'A z point is AT the focus (%.3f um): put each plane above or below it.', o.zFocus);
end
if any(abs(o.zPlanes - o.zFocus) < 0.3)
    warning('alignGreenLine:small', ['A z point is only %.2f um from the focus: the balance there changes little ' ...
        'with the mirror (about 1-2 um is usual).'], min(abs(o.zPlanes - o.zFocus)));
end
if o.maxTravel > 400
    warning('alignGreenLine:travel', 'maxTravel %d is more than the 400 steps you asked for.', o.maxTravel);
end
% steps: the mirrors move in whole steps, so the smallest is 1
for f = {'step', 'minStep', 'maxStep', 'maxFirst'}
    v = o.(f{1});
    if ~isscalar(v) || ~isfinite(v) || round(v) < 1
        error('alignGreenLine:opts', '%s = %g: the mirrors move in whole steps, the smallest is 1.', f{1}, v);
    end
    o.(f{1}) = round(v);
end
if o.minStep > o.maxStep
    error('alignGreenLine:opts', 'minStep (%d) is more than maxStep (%d).', o.minStep, o.maxStep);
end
% lengths (um): any size > 0; a line shorter than the fold window + 0.3 um
% has no background at its ends, so then the fold window shrinks to fit
for f = {'lineHalf', 'foldHalf', 'xyHalf', 'yzHalf'}
    if ~isscalar(o.(f{1})) || ~(o.(f{1}) > 0)
        error('alignGreenLine:opts', '%s must be more than 0 um.', f{1});
    end
end
if o.lineHalf < o.foldHalf + 0.3
    fNew = o.lineHalf - 0.3;
    if fNew < 0.1
        error('alignGreenLine:opts', ['lineHalf %.2f um is too short: it needs at least 0.4 um (a fold window of ' ...
            '0.1 um and 0.3 um of background at its ends).'], o.lineHalf);
    end
    warning('alignGreenLine:small', 'lineHalf %.2f um: the fold window is set to %.2f um (was %.2f) so it fits.', ...
        o.lineHalf, fNew, o.foldHalf);
    o.foldHalf = fNew;
end
if o.xyHalf < 0.5
    warning('alignGreenLine:small', ['xyHalf %.2f um is small: away from the focus the ring (radius about 0.5 um) ' ...
        'may not fit in the xy scan.'], o.xyHalf);
end
end

function c = snap(c)
c = round(c * 1000) / 1000;
end

function [slope, t] = trendFit(x, y)
% the slope of a straight line through (x, y) and its t value (slope / its
% standard error, from the scatter about the line; at least 0.01 of scatter)
x = x(:); y = y(:); slope = NaN; t = 0;
if numel(x) < 4 || numel(unique(x)) < 3, return; end
xm = mean(x); Sxx = sum((x - xm) .^ 2);
slope = sum((x - xm) .* (y - mean(y))) / Sxx;
r = y - mean(y) - slope * (x - xm);
s = max(0.01, sqrt(sum(r .^ 2) / (numel(x) - 2)));
t = abs(slope) / (s / sqrt(Sxx));
end

function v = ifelse(c, a, b)
if c, v = a; else, v = b; end
end
