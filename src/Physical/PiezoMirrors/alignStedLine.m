function res = alignStedLine(opts)
% alignStedLine - align the STED (red) beam on a gold bead with line scans:
% one z plane and one mirror at a time (the simple method, 2 Dec 2026).
%
%   res = alignStedLine(struct('zPlanes', [4958.83 4959.58], 'centre', [-1.21 12.47]));
%   res = alignStedLine(struct('zPlanes', [4958.83 4959.58], 'axes', 'y'));   % y only
%
% Put the stage on the bead first (its xy position is the first xy scan's
% centre; or give centre), the red laser on, lifetime off.
%
% The order (axes 'yx', the default):
%   y: cycles of plane A then plane B, until in one cycle BOTH planes
%      started within doneFrac (5%) of their middle - or maxCycles (5);
%   then x the same way;
%   then again y, then x (a "pass"), until in one pass both axes were
%      within 5% already in their first cycle - or maxPasses (3).
% You pressed "Stay here, next plane" (or "Stay, don't ask again" - not the
% automatic stays after it) yesSkip (2) times in a row on one axis: that
% axis is done for this pass -
% on to the next axis, or the next pass (0 = off). A pass ends "aligned"
% only when nothing had to move in it.
% "Within 5%": the plane's start balance was within 5% of the edge-to-edge
% range (2 x edge) from the middle's balance - going to the middle changed
% less than 5%. (A plane whose balance hardly changes with its mirror
% counts as settled too.)
%
% For one axis (the line's direction = the mirrors' axis that moves): plane
% A = zPlanes(1) with planeMirrors{1} (sted2), then plane B = zPlanes(2)
% with planeMirrors{2} (sted1). Per plane:
%   1. ONE xy scan at the plane: the middle of the bead's shadow and its
%      circle (where the shadow is half as deep).
%   2. a line scan along the axis through the middle (for 'y': along y, at
%      the middle's x), from the middle -lineHalf to +lineHalf.
%      Two balances, both folded at the middle between the shadow's walls:
%      THE OUTSIDE (the background's walls and bright rim, beyond 70% of the
%      shadow's half-width) and THE BEAD ITSELF (the light inside the shadow,
%      within 70%: its central bump and the deep on each side).
%      measure 'auto' (default): the outside is the starting point; once the
%      bead's own feature (a bump between two deeps, lineSymmetry q.bead) is
%      seen on 2 lines in a row, the bead's balance is used - it is
%      preferred; back to the outside only when the bump is gone on 2 lines
%      in a row (at most maxSwitch times per plane).
%      beadBoth (true by default - the user, 3 Dec 2026): once the bead is
%      seen, BOTH the inside and the outside: the moves aim at their mean
%      ((inside + outside) / 2) to 0, and "very symmetric" needs the inside
%      AND the outside each within symTol (on the line and on the repeat
%      line). The mean at 0 with the two apart is asked too, with both shown.
%      false = the inside only (before 3 Dec).
%      'core' = always the bead, 'outer' = always the outside, 'all' = the
%      whole line folded (before 2 Dec 2026).
%      0 = both halves the same, + = the lower (left) half brighter.
% method 'approach' (default) - no wide sweeps:
%   3. a probe: + steps (20, doubled until the balance clearly changes):
%      the direction to 0 and how fast the balance changes per urad.
%   4. steps toward 0: each 80% of the way 0 looks to be, by angle (the
%      json calibration turns it into + or - steps), minStep..maxStep - big
%      when far, small when close; the rate is updated after every move.
%   5. at a very symmetric line (|balance| <= symTol, a repeat line agrees)
%      it ASKS: Stay here, next plane / Stay, don't ask again / Continue the
%      search (then on the same way until the balance turns toward 0 again:
%      another zero).
%   6. stopped before that (maxTravel, too dim, lost): it asks - to the most
%      balanced bright line seen / back to the start / stay.
% method 'edges' (the sweep of before):
%   3. pass 1: the plane's mirror steps + on that axis, one line per step,
%      until the balance reaches the edge (|balance| = edge and getting
%      worse); smaller steps near it.
%   4. pass 2: steps - back across the start to the edge on the other side
%      (the balance with the other sign).
%   5. the middle between the two edges, from pass 2's lines (all moved the
%      same way, so their counters agree), and the balance at the middle.
%   6. it ASKS you first (buttons in the window): Go to the middle / Back to
%      the start / Stay here (/ Go, and don't ask again this run). Then the
%      mirror steps to that balance (the middle's, or the plane's start
%      balance), steered by line scans (the counters are only the first
%      guess: + and - steps differ and do not repeat).
%   7. (xyAfter, off) one more xy scan, to see the result.
% Very symmetric (symTol: 0.02 for the bead, 0.005 for the whole line; 0 =
% off): when a line - the plane's first one or any during the search - has
% |balance| <= symTol and one more line at the same place agrees, it ASKS
% you: Stay here, next plane (the mirror stays, the plane ends, no more
% search) / Stay, don't ask again / Continue the search.
% Each mirror's tilt is followed in urad (json calibration) and written in
% summary.txt with the steps that undo it (better than the counter: + and -
% steps differ). At the end: a big results figure (shown; results.png).
% Pause (button): the run stops after the current line, the mirrors stay;
% change the laser power by hand (e.g. more counts), press Continue: the
% same line is scanned again and replaces the one before, and the "too dim"
% guard follows the new brightness (the balance does not depend on it).
% Nothing re-centres the beam and red is not moved onto green. Brightness
% (the shadow's depth) is only a guard: a side where the
% shadow is less than dimFrac as deep as at the plane's start counts as that
% side's edge.
%
% Every scan is checked: a line with zeros or absurd values (the lab
% scanner losing count) is scanned again (scanRetries), then the run stops.
% Along the line the shadow's centre is measured on every line: when it is
% more than followAt um from the line's centre, the next lines are centred
% on it (the line moves only along itself; its other coordinate stays at
% the middle). It may not jump more than maxJump um between two lines (+1 nm
% per mirror step moved in between: the mirror moves the shadow too), nor
% be more than maxShift um from the xy scan's middle (another bead or
% drift: the run stops).
%
% THE MIDDLE (fixedMiddle, true by default - the user, 3 Dec 2026): every
% line of a plane is folded at the middle of the circle found in that
% plane's xy scan (along the line), and the inside's width is that circle's
% radius - the same point for every line until the next xy scan (the next
% visit of the plane). (Moving the mirror also moves the shadow along the
% line, ~0.1-0.3 um over 170 urad on 3 Dec; with the fixed middle that move
% counts in the balance too.) false = each line folded at its own walls'
% middle (before 3 Dec).
%
% THE ARROW (assess, 3 Dec 2026) - how a plane is judged:
%   'line'  (default) the line scans above, one mirror axis at a time.
%   'arrow' the same lines and axes (y blocks, then x), but each line is
%           judged by the ARROW along it: the bead's position (the bright
%           point inside the shadow that stands out most, lineSymmetry)
%           minus the middle between the shadow's walls, in um (+ = the bead
%           on the right / upper side). Aligned = 0: the bead in the middle.
%           No fine xy scans. The bead shows on a line mostly near the
%           aligned place (2-3 Dec 2026), so: the inside balance (measure
%           'core') until the bead is seen on 2 lines in a row, then the
%           arrow; back to the inside after 2 lines without it (a line in
%           arrow mode without the bead is scanned once more first). The
%           arrow's own levels: very close within arrowTol (0.05 um; its
%           position jumps ~0.03 um from line to line), edge 0.5 um, done
%           within 5% (0.05 um). When the plane's xy scan shows the bead, the
%           line goes through it (a line through the middle can miss a bead
%           that sits off to the side). ('auto' = 'arrow'.)
%   'arrowxy' a fine xy scan (fineWindow 2.4 um, finePoints 25 = 0.1 um
%           pixels, finePixelTime 0.02 s) around the shadow: the middle of
%           the shadow (a circle fitted to its edge, beadArrow) and the bead
%           itself (the bright spot inside) - the ARROW from the middle to
%           the bead. Aligned = the bead in the middle: arrow (0, 0). The
%           plane's mirror moves in x and y together: first a probe on each
%           axis (arrowProbe 40 steps, doubled until the arrow changes by
%           arrowMinResp 0.06 um) gives how the arrow follows the mirror
%           (kept for the plane's next visits); then each move is
%           arrowGain (80%) of the way to (0, 0), at most arrowMaxStep 120
%           steps per axis. At |arrow| <= arrowTol (0.05 um) a repeat scan
%           must agree, then it ASKS (stay / stay, don't ask again /
%           continue - continue halves the tolerance). The axes are not
%           taken in turn (only the first block of axes runs).
%           No bead seen in the plane's scan: that plane uses the lines.
% The first move (knownDir): a + step moved the bead toward - (the inside
% balance up) for every mirror axis in the runs of 2-3 Dec 2026 (sted2 y in
% 10 of 10 planes, sted1 x 2 of 2, sted2 x 2 of 3 (weak), sted1 y 6 of 8):
% so the probe goes + when the bead is on the + side (arrow > 0, inside
% balance < 0), - when on the - side. 0 for an axis = not known: + first.
%   Guards ('arrowxy'): the surface level may not fall below dimFloor (0.5) x the
%   level of the plane's first fine scan in the run (laser power changes
%   with Pause are followed); the bead must stay seen; the shadow may not
%   jump (maxJump + 3 nm per step). A move that breaks one is undone (by
%   the json calibration) and it asks: to the shortest arrow seen / back
%   to the plane's start / stay.
%
% Options (struct): zPlanes (required, um), axes 'yx' ('y', 'x', 'xy'; axis
%   = the same), doneFrac 0.05, maxCycles 5 (per axis per pass), maxPasses 3,
%   planeMirrors
%   {'sted2','sted1'}, centre [], xyWindow 4.4 um, xyPoints 23, lineHalf []
%   (= circle radius + 1.5 um, at least 1.8), lineStep 0.05 um, pixelTime
%   0.005 s, fastScan false, autoSave [] (= the GUI's box), step 20, minStep
%   5, maxStep 80, maxTravel 600 (steps from the plane's start, every move
%   included), method 'approach' ('edges'), measure 'auto' ('core', 'outer',
%   'all'), maxSwitch 4; the balance levels follow the measure (auto, core,
%   outer / all): edge 0.3 / 0.1, tolB
%   0.015 / 0.004, symTol 0.02 / 0.005, noiseB 0.01 / 0.003, probeB 0.04 /
%   0.012; maxGuide 8, maxLines 40 (per pass / approach),
%   dimFrac 0.3, followAt 0.3 um, maxJump 0.4 um, maxShift 1.2 um,
%   scanRetries 2, xyAfter false, ask true (before step 6), answerFcn []
%   (tests: c = answerFcn(P, rec) returns 'go', 'goall', 'back' or 'stay'),
%   symAnswerFcn [] (tests: 'stay' or 'continue' at a very symmetric line),
%   settle_s 0.2, live true, liveView [], outDir
%   'C:\lab\piezoMirrorCalibration', json, stageName '', scanFcn [];
%   assess 'line' ('arrow' = measure 'arrow', 'arrowxy'), arrowTol 0.05 um,
%   arrowMinResp 0.06 um (the arrow's probe: a clear change), knownDir
%   struct('sted1', [1 1], 'sted2', [1 1]) (the first move's direction, see
%   above; 0 = not known), middle 'edge' ('depth' = before 3 Dec 2026),
%   fixedMiddle true (false = each line's own walls);
%   for 'arrowxy': fineWindow 2.4, finePoints 25, finePixelTime 0.02,
%   arrowProbe 40, arrowMaxProbe 160, arrowMaxStep 120, arrowMaxScans 12,
%   arrowGain 0.8, dimFloor 0.5 (its tests' answerFcn and symAnswerFcn get
%   (P, arec) - arec: the plane's fine scans)
%   (tests: S = scanFcn(centre, z, oo) with S.img, S.xv, S.yv; a line has
%   oo.points = [1 n] for y or [n 1] for x).
% Saved in outDir\stedLine_<time>: scans.csv (one line per scan),
% plane<k>.png (the window at the end of the plane), plane<k>_xy.png and
% plane<k>_xyAfter.png, plane<k>_lines.png (every line, folded),
% plane<k>.mat, summary.txt. Each scan is also printed in the command window.

if nargin < 1, opts = struct(); end
o = defaults(opts);
axNames = 'xy';
axName = ''; ai = 1; oi = 2; sides = {'left', 'right'}; view = [];
setAxis(o.axes(1));                 % ai = the aligned axis = the line's direction, oi = the line's fixed coordinate
% an old LineAlignView still loaded (MATLAB keeps a class while one of its
% windows is open): say how to reload it, before anything moves
if o.live && isempty(o.liveView) && ~all(ismember({'setAxis', 'ask', 'waitPause', 'setDimLevel', 'setMeasure', ...
        'markModes', 'showArrow', 'arrowMode', 'arrowPath', 'lineMode'}, methods('LineAlignView'))) || ...
        ~ismember('arrowLine', properties('LineAlignView'))
    error('alignStedLine:oldWindow', ['An old version of the line window (LineAlignView) is still loaded. Close it and ' ...
        'reload:\n  delete(findall(0, ''Type'', ''figure'', ''Name'', ''STED alignment on a bead (line scans)''));\n' ...
        '  clear alignStedLine LineAlignView lineSymmetry beadArrow\nthen run again (if MATLAB still says it cannot clear the ' ...
        'class: restart MATLAB).']);
end

% ---------------- mirrors ----------------
names = {'sted1', 'sted2'};
inst = PiezoMirrors.getInstanceIfExists();
if isempty(inst)
    PiezoMirrors.init(o.json, names);
else
    have = cellfun(@(mm) mm.name, inst.mirrors, 'UniformOutput', false);
    missing = names(~ismember(lower(names), lower(have)));
    if ~isempty(missing)
        error('alignStedLine:mirrors', 'Mirror(s) %s not in the open PiezoMirrors connection.', strjoin(missing, ', '));
    end
end
mir = {PiezoMirrors.get(o.planeMirrors{1}), PiezoMirrors.get(o.planeMirrors{2})};
start = struct('sted1', PiezoMirrors.get('sted1').getPosition(), 'sted2', PiezoMirrors.get('sted2').getPosition());

% ---------------- scanner ----------------
scanner = []; stageName = '';
if isempty(o.scanFcn)
    scanner = getObjByName(StageScanner.NAME);
    if isempty(scanner)
        error('alignStedLine:scanner', 'No stage scanner: start the lab setup (Setup.init / the GUI) in this MATLAB first.');
    end
    stageName = o.stageName;
    if isempty(stageName), stageName = scanner.mStageName; end
    if isempty(stageName) || (isnumeric(stageName) && isnan(stageName))
        error('alignStedLine:stage', 'No stage selected: choose the stage in the GUI (or give stageName).');
    end
    stage = getObjByName(stageName);
    if isempty(o.centre), o.centre = [stage.Pos('x') stage.Pos('y')]; end
    if isempty(o.autoSave)
        try, o.autoSave = logical(stage.scanParams.autoSave); catch, o.autoSave = false; end
    end
end
if isempty(o.autoSave), o.autoSave = false; end
if isempty(o.centre) || numel(o.centre) ~= 2
    error('alignStedLine:centre', 'Give centre = [x y] of the bead (um).');
end
centre = snapC(double(o.centre(:)'));

% ---------------- output, window ----------------
runDir = ''; csvFile = '';
if ~isempty(o.outDir)
    runDir = fullfile(o.outDir, ['stedLine_' datestr(now, 'yyyymmdd_HHMMSS')]);
    mkdir(runDir);
    csvFile = fullfile(runDir, 'scans.csv');
    fid = fopen(csvFile, 'w');
    if fid >= 0
        fprintf(fid, ['scan,time,cycle,plane,kind,pass,status,mirror,counter,fromPlaneStart,z_um,xFrom_um,xTo_um,nx,' ...
            'yFrom_um,yTo_um,ny,pixelTime_ms,fastScan,duration_s,centreX_um,centreY_um,balance,asym,depth,' ...
            'background,noise,balanceLine,balanceBead,tiltFromPlaneStart_urad,arrowX_um,arrowY_um,beadSeen,' ...
            'tiltX_urad,tiltY_urad,note\n']);
        fclose(fid);
    else
        csvFile = '';
    end
end
view = o.liveView;
viewWhat = {'', ''};    % the window's balance title and x label (for line planes)
if isempty(view) && o.live, view = LineAlignView('STED alignment on a bead (line scans)', axName); end
if ~isempty(view) && ~isempty(scanner), view.onStop = @() scanner.stopScan(); end
if ~isempty(view)
    if strcmp(o.method, 'approach'), xl = 'mirror tilt from the plane''s start [\murad] (json calibration)';
    else, xl = 'mirror steps from the plane''s start'; end
    switch o.measure
        case 'auto',  mw = ifelse(o.beadBoth, ['the outside, then the inside + outside (mean) once the bead''s ' ...
                          'bump is seen (green rings)'], 'the outside, then the bead once its bump is seen (green rings = the bead)');
        case 'core',  mw = 'the bead (inside the shadow)';
        case 'arrow', mw = 'the ARROW on the line (the bead - the middle, um; rings) - else the inside (bead) balance';
        case 'outer', mw = 'the outside (walls and rim)';
        otherwise,    mw = 'the whole line';
    end
    view.setMeasure(mw, xl);
    viewWhat = {mw, xl};
end
planeName = {'A', 'B'};
settingsLine = sprintf(['axes %s in turn (cycles of A, B until both within %.0f%%, at most %d cycles per axis, ' ...
    '%d passes); xy scans %.1f x %.1f um, %d x %d points; lines %.2f um apart; %g ms per point, ' ...
    '%s scans, GUI autosave %s; mirror steps %d (%d..%d), at most %d steps from a plane''s start; edge = balance +-%.2f'], ...
    o.axes, 100 * o.doneFrac, o.maxCycles, o.maxPasses, o.xyWindow, o.xyWindow, o.xyPoints, o.xyPoints, o.lineStep, ...
    1000 * o.pixelTime, ifelse(o.fastScan, 'fast', 'slow'), ifelse(o.autoSave, 'on', 'off'), o.step, o.minStep, ...
    o.maxStep, o.maxTravel, o.edge);
if o.fixedMiddle
    settingsLine = sprintf('%s; every line folded at the middle of the plane''s xy circle (fixed per plane)', settingsLine);
end
kdS = o.knownDir;
dirTxt = sprintf(['first move by the known direction (a + step moves the bead toward -): sted1 x %+d y %+d, sted2 x %+d ' ...
    'y %+d'], kdS.sted1, kdS.sted2);
if strcmp(o.assess, 'arrow')
    settingsLine = sprintf(['%s; judged by the ARROW on the lines (the bead - the middle between the walls, um; very ' ...
        'close within %.3f um), the inside balance where the bead is not seen on 2 lines in a row; %s'], settingsLine, ...
        o.arrowTol, dirTxt);
elseif strcmp(o.measure, 'core')
    settingsLine = sprintf('%s; %s', settingsLine, dirTxt);
end
aw = '';
if strcmp(o.assess, 'arrowxy')
    aw = 'the ARROW (fine xy scan: shadow''s middle -> bead), both mirror axes at once; lines where no bead is seen';
end
if ~isempty(aw)
    settingsLine = sprintf(['%s; judged by %s; fine xy scans %.1f x %.1f um, %d x %d points, %g ms per point; arrow ' ...
        'very close within %.3f um; probe %d steps (up to %d); moves %.0f%% of the way, at most %d steps per axis; ' ...
        'too dim below %.0f%% of the plane''s first surface level'], settingsLine, aw, o.fineWindow, o.fineWindow, ...
        o.finePoints, o.finePoints, 1000 * o.finePixelTime, o.arrowTol, o.arrowProbe, o.arrowMaxProbe, ...
        100 * o.arrowGain, o.arrowMaxStep, 100 * o.dimFloor);
end
fprintf(['\nalignStedLine: plane A z = %.3f um with %s, plane B z = %.3f um with %s.\n%s\n' ...
    'First xy scan centred at x %.3f, y %.3f um.\n' ...
    'Start counters: sted1 %s, sted2 %s (to go back: PiezoMirrors.get(''sted1'').moveTo(%s) etc. - open loop)\n'], ...
    o.zPlanes(1), o.planeMirrors{1}, o.zPlanes(2), o.planeMirrors{2}, settingsLine, ...
    centre(1), centre(2), mat2str(start.sted1), mat2str(start.sted2), mat2str(start.sted1));
if ~isempty(runDir)
    fprintf('Saving to %s (every scan: scans.csv)\n', runDir);
    if ~isempty(view), view.setStatus(['saving to ' runDir]); end
end

planes = struct('pass', {}, 'axis', {}, 'cycle', {}, 'plane', {}, 'z', {}, 'mirror', {}, 'middleXY', {}, ...
    'rCircle', {}, 'line', {}, 'cntStart', {}, 'cntEnd', {}, 'bStart', {}, 'bEnd', {}, 'Astart', {}, 'Aend', {}, ...
    'depthStart', {}, 'edges', {}, 'edgesOk', {}, 'middle', {}, 'target', {}, 'targetWhy', {}, 'offFrac', {}, ...
    'settled', {}, 'done', {}, 'nLines', {}, 'why', {}, 'choice', {}, 'resultLine', {}, 'assess', {}, ...
    'arrowStart', {}, 'arrowEnd', {}, 'tiltXY', {});
userKind = '';          % '' | 'finish' | 'now' (the STOP button) | 'abort' (a check stopped the run)
abortWhy = '';
autoGo = false;         % "Go, and don't ask again"
nScansAll = 0;          % every scan
scanLog = {};
iPass = 0; cyc = 0; plane = 1; z = o.zPlanes(1); m = mir{1}; cnt0 = 0; kPlane = 0;
lineC = NaN; lineC0 = NaN; fixedC = NaN; H = NaN; nPts = 0; rFold = 1.5; depth0 = NaN;
foldC = NaN; foldR = NaN;   % the fixed middle along the line and the circle's radius (fixedMiddle: from the plane's xy scan)
movedSince = 0;         % mirror steps since the last line (for the jump check)
nSwitch = 0;            % outside <-> bead switches in the plane
theta = 0;             % the moving axis's tilt from the plane's start (urad)
tiltRun = struct('sted1', [0 0], 'sted2', [0 0]);   % each mirror's tilt from the run's start [x y] (urad)
allPlanes = {};         % every plane's P, lines and xy scans (for the results figure)
autoSym = false;        % "Stay, don't ask again" at very symmetric lines
yesPressed = false;     % you pressed "Stay here, next plane" (or "Stay, don't ask again") in this plane
rec = []; P = [];
axisLog = {};           % one line per axis block: how many cycles, settled or not
powerLog = {};          % laser power changes (Pause button)
stopReason = '';
thXY = [0 0];           % the plane's mirror tilt from the plane's start [x y] (urad, json calibration)
Jstore = {[], []};      % per plane: how the arrow follows the mirror (um per urad, columns x y) - kept between visits
bgRef = [NaN NaN];      % per plane: the surface level of its first fine scan (the "too dim" floor's reference)
planeMid = {[], []};    % per plane: the shadow's last middle [x y] (um)
arec = [];              % the arrow plane's fine scans
arrowNow = false;       % the plane is judged by the arrow (for the window's words)
axesRun = o.axes;       % the axis blocks of a pass
if strcmp(o.assess, 'arrowxy'), axesRun = o.axes(1); end   % the xy arrow moves both axes at once

% ---------------- passes: y cycles until settled, then x, then again ----------------
for iPass = 1:o.maxPasses
    firstSettled = false(1, numel(axesRun));
    for ia = 1:numel(axesRun)
        setAxis(axesRun(ia));
        settledAxis = false;
        nYes = 0;               % "Stay here, next plane" answers in a row on this axis
        yesSkip = false;
        for cyc = 1:o.maxCycles
            stl = false(1, 2);
            for plane = 1:2
                if ~isempty(userKind), break; end
                kPlane = kPlane + 1;
                z = o.zPlanes(plane);
                m = mir{plane};
                yesPressed = false;
                P = runPlane();
                planes(end + 1) = P; %#ok<AGROW>
                stl(plane) = P.settled;
                writeSummary();
                % yes ("Stay here, next plane") twice in a row on this axis:
                % the axis is done for this pass - on to the next axis / pass
                if strcmp(P.choice, 'symmetric') && yesPressed, nYes = nYes + 1; else, nYes = 0; end
                if nYes >= o.yesSkip && o.yesSkip > 0 && ~strcmp(o.assess, 'arrowxy')   % (the xy arrow: cycles until settled)
                    yesSkip = true;
                    fprintf('\n   (you said yes %d times in a row on %s: %s %s is done for this pass)\n', nYes, axName, ...
                        axName, ifelse(ia < numel(axesRun), 'next axis', 'next pass'));
                    break
                end
            end
            if ~isempty(userKind), break; end
            if all(stl) || yesSkip
                settledAxis = true;
                firstSettled(ia) = cyc == 1 && all(stl);    % (a pass is "aligned" only when nothing had to move)
                break
            end
        end
        axisLog{end + 1} = sprintf('pass %d, %s: %d cycle(s), %s', iPass, axName, cyc, ifelse(yesSkip, ...
            sprintf('you said yes %d times in a row - on to the %s', nYes, ifelse(ia < numel(axesRun), ...
            'next axis', 'next pass')), ifelse(settledAxis, sprintf('both planes within %.0f%% in the last one', ...
            100 * o.doneFrac), ifelse(isempty(userKind), sprintf('not settled after %d cycles (maxCycles)', ...
            o.maxCycles), 'stopped')))); %#ok<AGROW>
        fprintf('\n   ---- %s ----\n', axisLog{end});
        if ~isempty(userKind), break; end
    end
    if ~isempty(userKind), break; end
    if all(firstSettled)
        if strcmp(o.assess, 'arrowxy')
            pl = planes([planes.pass] == iPass);
            if all(strcmp({pl.assess}, 'arrow'))
                stopReason = sprintf(['aligned: in pass %d both planes'' arrows were within %.3f um at the start - ' ...
                    'nothing more to gain'], iPass, o.arrowTol);
            else
                stopReason = sprintf(['aligned: in pass %d both planes were settled at the start (the arrow within ' ...
                    '%.3f um; a plane with no bead seen: its line balance within %.0f%%) - nothing more to gain'], ...
                    iPass, o.arrowTol, 100 * o.doneFrac);
            end
        else
            stopReason = sprintf(['aligned: in pass %d every axis (%s) was within %.0f%% in its first cycle - nothing ' ...
                'more to gain'], iPass, axesRun, 100 * o.doneFrac);
        end
        break
    end
    if iPass == o.maxPasses, stopReason = sprintf('maxPasses = %d done (not yet within %.0f%% everywhere)', ...
            o.maxPasses, 100 * o.doneFrac); end
end
if ~isempty(abortWhy)
    stopReason = abortWhy;
elseif strcmp(userKind, 'now')
    stopReason = 'stopped by you (STOP): mirrors left where they were';
elseif strcmp(userKind, 'finish')
    stopReason = 'finished early by you (Finish this plane)';
end
if isempty(stopReason), stopReason = sprintf('done: %d plane(s)', numel(planes)); end

res = struct();
res.planes = planes;
res.stopReason = stopReason;
res.ok = ~isempty(planes) && isempty(abortWhy) && isempty(userKind) && startsWith(stopReason, 'aligned');
res.axisLog = axisLog;
res.powerLog = powerLog;
res.tilt = tiltRun;     % each mirror's tilt from the run's start [x y], urad (json calibration)
res.back = struct();    % steps that undo it (json calibration; open loop - check with an xy scan)
for mn = fieldnames(tiltRun)'
    mm = PiezoMirrors.get(mn{1});
    res.back.(mn{1}) = [mm.stepsForAngle(1, -tiltRun.(mn{1})(1)), mm.stepsForAngle(2, -tiltRun.(mn{1})(2))];
end
res.counters = struct('start', start, 'final', struct('sted1', PiezoMirrors.get('sted1').getPosition(), ...
    'sted2', PiezoMirrors.get('sted2').getPosition()));
res.nScans = nScansAll;
res.scanLog = scanLog;
res.outDir = runDir;
res.summary = summaryText();
fprintf('%s', res.summary);
writeSummary();
if ~isempty(view)
    say('done', {sprintf('DONE: %s.', stopReason), sprintf('Counters: sted1 %s -> %s, sted2 %s -> %s.', ...
        mat2str(start.sted1), mat2str(res.counters.final.sted1), mat2str(start.sted2), mat2str(res.counters.final.sted2))});
    view.done(stopReason);
end
% the big results figure (shown, and saved as results.png; the arrow planes:
% results_arrow.png)
isArrow = cellfun(@(a) isfield(a, 'arec') && ~isempty(a.arec), allPlanes);     % (the planes judged in fine xy scans)
if any(~isArrow)
    try
        resultsFigure(allPlanes, res, o, runDir, settingsLine);
    catch e
        fprintf('   (results figure not made: %s)\n', e.message);
    end
end
if any(isArrow)
    try
        arrowResultsFigure(allPlanes, res, o, runDir, settingsLine);
    catch e
        fprintf('   (arrow results figure not made: %s)\n', e.message);
    end
end
if ~isempty(runDir), fprintf('Saved to %s\n', runDir); end

    % =================================================================
    function P = runPlane()
        P = struct('pass', iPass, 'axis', axName, 'cycle', cyc, 'plane', plane, 'z', z, 'mirror', m.name, ...
            'middleXY', [NaN NaN], 'rCircle', NaN, 'line', [NaN NaN NaN], 'cntStart', axisCounter(), 'cntEnd', NaN, ...
            'bStart', NaN, 'bEnd', NaN, 'Astart', NaN, 'Aend', NaN, 'depthStart', NaN, 'edges', [NaN NaN], ...
            'edgesOk', [false false], 'middle', NaN, 'target', NaN, 'targetWhy', '', 'offFrac', NaN, 'settled', false, ...
            'done', false, 'nLines', 0, 'why', '', 'choice', '', 'resultLine', '', 'assess', 'line', ...
            'arrowStart', [NaN NaN], 'arrowEnd', [NaN NaN], 'tiltXY', [0 0]);
        thXY = [0 0]; arrowNow = false;
        cntXY0 = m.getPosition();
        arec = newArec();
        tol = o.arrowTol;       % "very close" for the arrow (halved when you choose to continue)
        fc = [NaN NaN];         % the fine scans' centre: the shadow's last middle
        rec = struct('cnt', zeros(0, 1), 'b', zeros(0, 1), 'A', zeros(0, 1), 'xc', zeros(0, 1), ...
            'depth', zeros(0, 1), 'bg', zeros(0, 1), 'kind', zeros(0, 1), 'scanNo', zeros(0, 1), ...
            'bAll', zeros(0, 1), 'ang', zeros(0, 1), 'p', {{}}, 'pos', {{}}, 'core', zeros(0, 2), ...
            'mode', zeros(0, 1), 'beadSeen', false(0, 1), 'beadX', zeros(0, 3), 'bCore', zeros(0, 1), 'bOuter', zeros(0, 1), ...
            'bArrow', zeros(0, 1));
        nSwitch = 0;            % switches between the outside's and the bead's balance in this plane
        cnt0 = P.cntStart;
        theta = 0;              % this mirror axis's tilt from the plane's start (urad, json calibration)
        xyStart = []; xyEnd = [];
        fineSteer = true;       % false: the target is a place (the most balanced line), reached by the counter
        symStop = false;        % a very symmetric line was found during the search: stay there
        symAnswer = '';         % the answer at the last very symmetric line ('stay', 'continue', '')
        lastMove = 0;           % the last move (steps)
        hdr = sprintf('pass %d, %s cycle %d: plane %s (z = %.2f um) | %s %s', iPass, axName, cyc, planeName{plane}, z, ...
            m.name, axName);
        fprintf('\n======== %s ========\n', hdr);
        if ~isempty(view)
            if strcmp(o.assess, 'arrowxy'), view.lineMode(axName, viewWhat{:}); end
            view.planeStart(sprintf('%s cycle %d, plane %s: %s %s', axName, cyc, planeName{plane}, m.name, axName), o.edge, NaN);
        end

        % ---- 1. one xy scan: the middle and the circle ----
        qF = []; SF = [];
        if strcmp(o.assess, 'arrowxy') && ~isempty(planeMid{plane})
            % (the arrow: the middle is known from this plane's last visit - the fine scan only)
            say(1, {'Fine xy scan at this plane: the middle of the shadow, the bead and the arrow.'});
            [qF, SF] = fineHere(planeMid{plane}, 'fine', 'the plane''s first fine scan');
            if halted(), P.why = ifelse(isempty(abortWhy), 'stopped', abortWhy); finishPlane(); return; end
            if ~isempty(qF) && ~qF.lost && qF.closed, xyStart = fineAsXY(qF, SF); else, qF = []; end
        end
        if isempty(xyStart)
            say(1, {'xy scan at this plane: the middle of the bead''s shadow and its circle.'});
            xyStart = xyFind(centre, 'xy');
            if isempty(xyStart), P.why = ifelse(isempty(abortWhy), 'stopped', abortWhy); finishPlane(); return; end
        end
        centre = xyStart.c; planeMid{plane} = xyStart.c;
        P.middleXY = xyStart.c; P.rCircle = xyStart.r;

        % ---- the arrow or the line symmetry ----
        if strcmp(o.assess, 'arrowxy')
            if isempty(qF)
                say(1, {sprintf(['The middle is at x %.2f, y %.2f um. Now a fine xy scan around it (%.1f um, %d x %d): ' ...
                    'the bead and the arrow.'], xyStart.c(1), xyStart.c(2), o.fineWindow, o.finePoints, o.finePoints)});
                [qF, SF] = fineHere(xyStart.c, 'fine', 'the plane''s first fine scan');
                if halted() || isempty(qF), P.why = ifelse(isempty(abortWhy), 'stopped', abortWhy); finishPlane(); return; end
            end
            useArrow = chooseAssess();
            if halted(), P.why = ifelse(isempty(abortWhy), 'stopped', abortWhy); finishPlane(); return; end
            if useArrow
                arrowPlane();
                return
            end
            if ~isempty(view)
                view.lineMode(axName, viewWhat{:});
                view.planeStart(sprintf('%s cycle %d, plane %s: %s %s', axName, cyc, planeName{plane}, m.name, axName), ...
                    o.edge, NaN);
            end
        end
        lineC = xyStart.c(ai); fixedC = xyStart.c(oi); lineC0 = lineC;
        if strcmp(o.measure, 'arrow') && isfield(xyStart, 'beadSeen') && xyStart.beadSeen && ...
                abs(xyStart.bead(oi) - xyStart.c(oi)) <= xyStart.r
            % the arrow: the line goes through the bead when the xy scan shows it
            % (a line through the middle can miss a bead that is off to the side)
            fixedC = snapC(xyStart.bead(oi));
            fprintf('   the bead is seen in the xy scan at (%.2f, %.2f): the line goes through it (%s = %.2f; the middle %.2f)\n', ...
                xyStart.bead, axNames(oi), fixedC, xyStart.c(oi));
        end
        H = o.lineHalf;
        if isempty(H), H = max(1.8, xyStart.r + 1.5); end
        nPts = round(2 * H / o.lineStep) + 1;
        rFold = min(xyStart.r + 0.8, H - 0.5);
        foldC = xyStart.c(ai); foldR = xyStart.r;     % (fixedMiddle: every line of this plane is folded here)
        P.line = [lineC - H, lineC + H, fixedC];
        [lx, ly] = lineXY();
        if ~isempty(view)
            view.showXY(xyStart.img, xyStart.xv, xyStart.yv, xyStart.c, xyStart.r, lx, ly, sprintf(['plane %s, z %.2f: ' ...
                'middle (%.2f, %.2f) um, circle r %.2f um; line along %s at %s = %.2f'], planeName{plane}, z, ...
                xyStart.c(1), xyStart.c(2), xyStart.r, axName, axNames(oi), fixedC));
            if ~isempty(runDir), try, view.snapshot(fullfile(runDir, sprintf('plane%d_xy.png', kPlane))); catch, end, end
        end
        say(1, {sprintf('The middle is at x %.2f, y %.2f um; the circle (half-deep shadow) has radius %.2f um.', ...
            xyStart.c(1), xyStart.c(2), xyStart.r), sprintf(['From now on only lines along %s through the middle ' ...
            '(%s %.2f to %.2f um at %s = %.2f, %d points)%s.'], axName, axName, lineC - H, lineC + H, axNames(oi), fixedC, nPts, ...
            ifelse(o.fixedMiddle, sprintf('; every line is folded at the circle''s middle, %s = %.2f (fixed for this plane)', ...
            axName, foldC), ''))});

        % ---- 2. the first line ----
        q = lineHere(0);
        if halted() || q.lost
            if ~halted(), abort(sprintf('no clear shadow on the first line at plane %s - mirrors left where they are', ...
                    planeName{plane})); end
            P.why = abortWhy; finishPlane(); return
        end
        depth0 = q.depth;
        P.bStart = q.balance; P.Astart = q.A; P.depthStart = q.depth;
        if ~isempty(view)
            view.planeStart(sprintf('%s cycle %d, plane %s: %s %s', axName, cyc, planeName{plane}, m.name, axName), ...
                lv('edge'), o.dimFrac * depth0);
            plotPoints();
        end
        say(2, {sprintf('Start: %s (%s). Edges at %+.2f and %+.2f.', bTxt(q.balance, q.mode), balanceWords(q.balance), ...
            lv('edge'), -lv('edge'))});
        % very symmetric already: stay, next plane
        if symmetricHere(0)
            P.bStart = lastB(); stayedSymmetric('at the start'); finishPlane(); return
        end

        if strcmp(o.method, 'approach')
            % ---- 3-6. straight toward the bead's zero, smaller steps near it ----
            P.why = approach();
            if halted() || strcmp(P.choice, 'symmetric'), finishPlane(); return; end
            notReached();
            if halted(), finishPlane(); return; end
        else
        % ---- 3. pass 1: + to the edge ----
        why1 = sweep(+1, 1);
        % ---- 4. pass 2: - across to the other edge ----
        why2 = '';
        if ~halted() && ~symStop, why2 = sweep(-1, 2); end
        P.why = strtrim(strjoin({why1, why2}, ' '));
        if halted(), finishPlane(); return; end
        if symStop
            stayedSymmetric(sprintf('at %+d steps (the search stopped there)', axisCounter() - cnt0));
            finishPlane(); return
        end

        % ---- 5. the middle between the edges ----
        [P.edges, P.edgesOk, P.middle, P.target, P.targetWhy, fineSteer] = analyse();
        if ~isempty(view), view.marks(P.edges, P.middle, P.target); end
        say(5, {sprintf('Edges at %s steps (%s), middle at %+.0f steps from the plane''s start.', ...
            mat2str(round(P.edges)), edgeWords(P.edgesOk), P.middle), ...
            sprintf('Target: balance %+.3f (%s).', P.target, P.targetWhy)});
        fprintf('   analysis: edges %s steps (%s), middle %+.0f, target balance %+.3f (%s)\n', ...
            mat2str(round(P.edges)), edgeWords(P.edgesOk), P.middle, P.target, P.targetWhy);

        % ---- 6. ask, then to the target, steered by the lines ----
        P.choice = askMove();
        switch P.choice
            case 'go'
                if isfinite(P.target), goTarget(P.target, P.middle, fineSteer); else, backByCounter(); end
            case 'back'
                % back to the balance the plane started with (steered by the
                % lines; by the counter only when the balance hardly changes)
                if isfinite(P.target) && isfinite(P.bStart), goTarget(P.bStart); else, backByCounter(); end
            otherwise
                say(6, {sprintf('%s %s stays here (%+d steps from the plane''s start), as you chose.', m.name, ...
                    axName, axisCounter() - cnt0)});
        end
        if halted(), finishPlane(); return; end
        end     % (method)

        % ---- 7. xy scan after ----
        if o.xyAfter && ~halted()
            say(7, {'xy scan at this plane again, to see the result (nothing moves).'});
            xyEnd = xyFind(centre, 'xyAfter');
            if ~isempty(xyEnd)
                centre = xyEnd.c;
                if ~isempty(view)
                    view.showXY(xyEnd.img, xyEnd.xv, xyEnd.yv, xyEnd.c, xyEnd.r, lx, ly, sprintf(['plane %s after: ' ...
                        'middle (%.2f, %.2f) um, circle r %.2f um'], planeName{plane}, xyEnd.c(1), xyEnd.c(2), xyEnd.r));
                    if ~isempty(runDir), try, view.snapshot(fullfile(runDir, sprintf('plane%d_xyAfter.png', kPlane))); catch, end, end
                end
            end
        end
        finishPlane();

        % ---- helpers of the plane ----
        function why = sweep(dirn, passNo)
            why = '';
            sideName = ifelse(dirn > 0, '+', '-');
            S = o.step;
            bPrev = lastB();
            s1 = sign(bPrev);
            small1 = abs(bPrev) < o.edge / 4;       % pass 2 starts near 0: either side ends it
            for k = 1:o.maxLines
                userStop();                         % (Finish: this plane is finished first)
                if halted(), break; end
                d = axisCounter() - cnt0;
                left = o.maxTravel - dirn * d;      % steps left before maxTravel on this side
                if left < o.minStep
                    why = sprintf('%s side: %+d steps from the start (maxTravel).', sideName, d); break
                end
                S = min(S, left);
                moveAxis(dirn * S);
                q = lineHere(passNo);
                if halted(), break; end
                if q.lost
                    why = sprintf('%s side: the shadow was lost on the line.', sideName); break
                end
                if q.depth < o.dimFrac * depth0
                    why = sprintf('%s side: too dim (the shadow %.0f%% as deep as at the start).', sideName, ...
                        100 * q.depth / depth0); break
                end
                b = q.balance;
                away = abs(b) > abs(bPrev);
                crossed = passNo == 1 || small1 || sign(b) ~= s1;
                say(2 + passNo, {sprintf('%s %s moved %+d steps (now %+d from the plane''s start).', m.name, axName, ...
                    dirn * S, axisCounter() - cnt0), sprintf('Balance %+.3f (%s); edges at %+.2f and %+.2f.', b, ...
                    balanceWords(b), o.edge, -o.edge)});
                if symmetricHere(passNo), symStop = true; break; end          % very symmetric: stay here
                if crossed && away && abs(b) >= o.edge, break; end          % the edge on this side
                rate = abs(b - bPrev) / S;                                    % balance per step, this step
                if crossed && away && abs(b) > 0.5 * o.edge && rate > 0
                    % close to the edge: about two more steps to it, finer near it
                    S = max(o.minStep, min(o.maxStep, round(0.6 * (o.edge - abs(b)) / rate)));
                elseif abs(b - bPrev) < o.edge / 4
                    S = min(o.maxStep, 2 * S);                                % hardly changes: bigger steps
                end
                bPrev = b;
            end
        end

        function [edges, okE, mid, target, why, fine] = analyse()
            % pass 2's lines (and the line where it started): edges, middle
            % (counter from the plane's start, on pass 2), the balance there,
            % and whether to fine-steer to that balance afterwards
            edges = [NaN NaN]; okE = [false false]; mid = NaN; target = NaN; why = ''; fine = true;
            k2 = find(rec.kind == 2);
            if isempty(k2), why = 'no pass 2'; return; end
            idx = k2;
            if k2(1) > 1, idx = [k2(1) - 1; k2]; end
            n = rec.cnt(idx) - cnt0; b = rec.b(idx);
            g = isfinite(b); n = n(g); b = b(g);
            if numel(n) < 3, why = 'too few lines'; return; end
            s1 = sign(b(1)); if s1 == 0, s1 = 1; end
            i = find(abs(b) < o.edge, 1);
            if isempty(i)
                why = 'the balance never came inside the edges';
            else
                if i == 1, edges(1) = n(1); else, edges(1) = cross(n(i - 1), n(i), b(i - 1), b(i), s1 * o.edge); okE(1) = true; end
                j = find((1:numel(b))' > i & sign(b) == -s1 & abs(b) >= o.edge, 1);
                if isempty(j), edges(2) = n(end); else, edges(2) = cross(n(j - 1), n(j), b(j - 1), b(j), -s1 * o.edge); okE(2) = true; end
            end
            zc = find(sign(b(1:end-1)) ~= sign(b(2:end)) & b(1:end-1) ~= 0, 1);
            if all(okE)
                mid = mean(edges);
                target = interp1(n, b, mid, 'linear');
                why = 'the middle between the two edges';
            elseif ~isempty(zc)
                mid = cross(n(zc), n(zc + 1), b(zc), b(zc + 1), 0);
                target = 0;
                why = sprintf('%s; the balance crossed 0 - steered to 0', edgeWords(okE));
            else
                % no edge and no 0 crossing: the most balanced line of pass 2
                % (its counters are the ones the move back can use)
                [~, im] = min(abs(b));
                if abs(P.bStart) - abs(b(im)) > o.tolB
                    target = b(im); mid = n(im); fine = false;
                    why = sprintf(['no edge and no 0 crossing - to the most balanced line seen (%+.0f steps), ' ...
                        'by the counter'], n(im));
                else
                    target = NaN;
                    why = 'the balance hardly changes with this mirror - back to the start counter (open loop)';
                end
            end
        end

        function r = plusMinusRatio(target)
            % balance per + step / per - step near the target (the + and -
            % steps differ); 1 when it cannot be told
            kM = slopeOf(2, target); kP = slopeOf(1, target);
            r = kP / kM;
            if ~isfinite(r) || r < 0.5 || r > 2, r = 1; end
        end

        function goTarget(target, nAim, fine)
            % steer to the balance target.
            % nAim (finite): where pass 2 saw the target, in steps from the
            % plane's start: the first move goes there by the counter (a +
            % move scaled by the measured + / - step ratio, 85% of the way).
            % Then (fine) to the balance by the lines: from the passes' slopes
            % near the target (80% of the way), then from what the last move
            % really did (secant), each move at most 1.5x the last one.
            if nargin < 2, nAim = NaN; end
            if nargin < 3, fine = true; end
            kLoc = NaN; lastN = 0;
            if isfinite(nAim)
                here = axisCounter() - cnt0;
                dn = nAim - here;
                if dn > 0, n = round(0.85 * dn / plusMinusRatio(target)); else, n = round(dn); end
                n = max(-o.maxTravel - here, min(o.maxTravel - here, n));
                if n ~= 0
                    bNow = lastB();
                    moveAxis(n);
                    q = lineHere(3);
                    lastN = n;
                    if isfinite(q.balance) && abs(q.balance - bNow) > 0.005, kLoc = (q.balance - bNow) / n; end
                    say(6, {sprintf('%s %s to the %s (%+.0f steps on pass 2): moved %+d steps (now %+d from the plane''s start).', ...
                        m.name, axName, ifelse(fine, 'middle', 'most balanced line'), nAim, n, axisCounter() - cnt0), ...
                        sprintf('Balance %+.3f, target %+.3f.', q.balance, target)});
                    if halted() || q.lost, return; end
                end
            end
            if ~fine, return; end
            for it = 1:o.maxGuide
                userStop();
                if halted(), return; end
                bNow = lastB();
                err = target - bNow;
                if abs(err) <= o.tolB, break; end
                if ~isfinite(kLoc)
                    kM = slopeOf(2, target); kP = slopeOf(1, target);   % balance per step, - moves and + moves
                    kRef = kM; if ~isfinite(kRef), kRef = kP; end
                    if ~isfinite(kRef) || kRef == 0
                        say(6, {sprintf('%s %s: no clear link between steps and balance - staying here.', m.name, axName)});
                        break
                    end
                    dirn = sign(err / kRef);
                    kUse = ifelse(dirn > 0, kP, kM);
                    if ~isfinite(kUse) || sign(kUse) ~= sign(kRef) || abs(kUse) < abs(kRef) / 3 || abs(kUse) > 3 * abs(kRef)
                        kUse = kRef;
                    end
                    n = round(0.8 * err / kUse);
                else
                    n = round(err / kLoc);
                    n = sign(n) * min(abs(n), max(o.minStep, round(1.5 * abs(lastN))));
                end
                if n == 0, n = sign(err / ifelse(isfinite(kLoc), kLoc, kUse)) * o.minStep; end
                d = axisCounter() - cnt0;
                n = max(-o.maxTravel - d, min(o.maxTravel - d, n));
                if n == 0
                    say(6, {sprintf('%s %s: the target is beyond maxTravel - staying here.', m.name, axName)}); break
                end
                moveAxis(n);
                q = lineHere(3);
                lastN = n;
                if isfinite(q.balance) && abs(q.balance - bNow) > 0.005
                    kLoc = (q.balance - bNow) / n;                % what this move really did
                end
                say(6, {sprintf('%s %s to the target: moved %+d steps (now %+d from the plane''s start).', m.name, ...
                    axName, n, axisCounter() - cnt0), sprintf('Balance %+.3f, target %+.3f.', q.balance, target)});
                if halted() || q.lost, return; end
            end
        end

        function why = approach()
            % From the start straight toward the bead's zero balance: a probe
            % (+ steps, doubled until the balance clearly changes) gives the
            % direction and the rate (balance per urad); then each move is
            % 80% of the way the zero looks to be (by angle: the json
            % calibration turns it into + or - steps), between minStep and
            % maxStep - big when far, small when close. At a very symmetric
            % line it asks (stay / continue); "continue" walks on the same
            % way until the balance turns toward 0 again (another zero).
            why = ''; kAng = NaN; walkOn = false; walkDir = 1; thW = theta;
            b0 = lastB(); th0 = theta;
            [sgn, dirWhy] = firstDir(b0);
            S = sgn * o.step;
            say(3, {sprintf('First move %s %s %+d steps: %s.', m.name, axName, S, dirWhy)});
            fprintf('   first move %+d steps: %s\n', S, dirWhy);
            for pr = 1:4
                [ok, why] = stepLine(S);
                if ~ok, return; end
                if abs(lastB() - b0) >= lv('probeB') || abs(lastB()) <= lv('symTol'), break; end
                S = sgn * min(o.maxStep, 2 * abs(S));
            end
            if theta ~= th0 && rec.mode(end) == rec.mode(1), kAng = (lastB() - b0) / (theta - th0); end
            for it = 1:o.maxLines
                b = lastB();
                % the balance changed (outside <-> bead): measure its rate again
                if numel(rec.mode) >= 2 && rec.mode(end) ~= rec.mode(end - 1)
                    if nSwitch > o.maxSwitch
                        why = sprintf('the bead''s feature came and went %d times', nSwitch); return
                    end
                    kAng = NaN; bP = b; thP = theta; mNow = rec.mode(end);
                    say(3, {sprintf('Now the %s''s balance (%+.3f): one more step to see how fast it changes.', ...
                        ifelse(mNow == 2, 'bead', 'outside'), b)});
                    [ok, why] = stepLine(ifelse(lastMove == 0, 1, sign(lastMove)) * o.step);
                    if ~ok, return; end
                    if rec.mode(end) == mNow && theta ~= thP, kAng = (lastB() - bP) / (theta - thP); end
                    continue
                end
                if ~walkOn && abs(b) <= max(lv('symTol'), lv('tolB'))
                    if lv('symTol') <= 0            % (the question is off: reached, stay)
                        stayedSymmetric(sprintf('at %+.0f urad (%+d steps) from the plane''s start', theta, ...
                            axisCounter() - cnt0));
                        return
                    end
                    if symmetricHere(1 + (lastMove < 0))
                        stayedSymmetric(sprintf('at %+.0f urad (%+d steps) from the plane''s start', theta, ...
                            axisCounter() - cnt0));
                        return
                    end
                    if strcmp(symAnswer, 'continue'), walkOn = true; walkDir = sign(lastMove); thW = theta; end
                end
                if walkOn
                    % past the zero you did not want: on the same way until the
                    % balance turns back toward 0
                    bPrev = b; thPrev = theta;
                    [ok, why] = stepLine(walkDir * 2 * o.step);
                    if ~ok, return; end
                    if abs(lastB()) > 2 * lv('symTol') && abs(lastB()) < abs(bPrev) - lv('noiseB')
                        walkOn = false; kAng = (lastB() - bPrev) / (theta - thPrev);
                    elseif abs(theta - thW) > abs(m.angleForSteps(ai, o.maxTravel))
                        why = 'no other zero found this way'; return
                    end
                    continue
                end
                % where 0 is: between the last two lines when they are on the
                % two sides of it; else from the slope of the last few lines
                iL = find(isfinite(rec.b) & rec.mode == rec.mode(end));       % (the same balance only)
                b1 = NaN; b2 = NaN;
                if numel(iL) >= 2, b1 = rec.b(iL(end - 1)); b2 = rec.b(iL(end)); end
                if isfinite(b1) && sign(b1) ~= sign(b2) && b1 ~= b2
                    t1 = rec.ang(iL(end - 1)); t2 = rec.ang(iL(end));
                    dAng = t1 + (0 - b1) * (t2 - t1) / (b2 - b1) - theta;
                else
                    use = iL(max(1, end - 3):end);
                    kFit = NaN;
                    if numel(use) >= 3 && max(rec.ang(use)) > min(rec.ang(use))
                        pp = polyfit(rec.ang(use), rec.b(use), 1); kFit = pp(1);
                    end
                    if isfinite(kFit) && kFit ~= 0 && (~isfinite(kAng) || sign(kFit) == sign(kAng)), kAng = kFit; end
                    if ~isfinite(kAng) || kAng == 0
                        why = 'the bead''s balance does not change clearly with this mirror here'; return
                    end
                    dAng = -0.8 * b / kAng;
                end
                % between minStep and maxStep, and at most twice the last move
                aMax = abs(m.angleForSteps(ai, sign(dAng) * o.maxStep));
                if lastMove ~= 0, aMax = min(aMax, 2 * abs(m.angleForSteps(ai, lastMove))); end
                aMin = abs(m.angleForSteps(ai, sign(dAng) * o.minStep));
                dAng = sign(dAng) * min(max(abs(dAng), aMin), max(aMax, aMin));
                bPrev = b; thPrev = theta;
                [ok, why] = stepLine(m.stepsForAngle(ai, dAng));
                if ~ok, return; end
                if abs(lastB() - bPrev) >= lv('noiseB'), kAng = (lastB() - bPrev) / (theta - thPrev); end
            end
            why = sprintf('not reached in %d lines', o.maxLines);
        end

        function [sgn, s] = firstDir(b)
            % the first move's direction from what is known (knownDir: +1 = a
            % + step moves the bead toward -, the inside balance up)
            sgn = 1; s = 'direction not known: + first';
            kd = 0;
            if isfield(o.knownDir, m.name), kd = o.knownDir.(m.name)(ai); end
            md = rec.mode(end);
            if kd == 0 || ~isfinite(b) || b == 0 || ~any(md == [2 3]), return; end
            if md == 3
                sgn = sign(b) * kd;
                s = sprintf('the bead is on the %s side (arrow %+.3f um) and a %s step moves it toward -', ...
                    ifelse(b > 0, '+', '-'), b, ifelse(kd > 0, '+', '-'));
            else
                sgn = -sign(b) * kd;
                s = sprintf('the inside balance is %+.3f and a %s step raises it', b, ifelse(kd > 0, '+', '-'));
            end
            s = sprintf('%s (knownDir, from the runs of 2-3 Dec 2026)', s);
        end

        function [ok, why] = stepLine(n)
            % one move (within maxTravel of the plane's start), one line, the guards
            ok = false; why = '';
            userStop();
            if halted(), return; end
            d = axisCounter() - cnt0;
            n = max(-o.maxTravel - d, min(o.maxTravel - d, round(n)));
            if n == 0, why = sprintf('%+d steps from the start (maxTravel)', d); return; end
            moveAxis(n); lastMove = n;
            q = lineHere(1 + (n < 0));
            if halted(), return; end
            if q.lost, why = 'the bead''s shadow was lost on the line'; return; end
            if q.depth < o.dimFrac * depth0
                why = sprintf('too dim this way (the shadow %.0f%% as deep as at the start)', 100 * q.depth / depth0); return
            end
            say(3, {sprintf('%s %s moved %+d steps (%+.0f urad); now %+d steps, %+.0f urad from the plane''s start.', ...
                m.name, axName, n, m.angleForSteps(ai, n), axisCounter() - cnt0, theta), ...
                sprintf('%s (%s); very symmetric below %.3f.', bTxt(q.balance, q.mode), ...
                balanceWords(q.balance), lv('symTol'))});
            ok = true;
        end

        function notReached()
            % the approach stopped before a very symmetric line (P.why says
            % why): ask - to the most balanced bright line seen / back to the
            % start / stay
            g = find(isfinite(rec.b) & rec.depth >= o.dimFrac * depth0);
            if isempty(g), P.choice = 'stay'; return; end
            if any(rec.mode(g) == 3), g = g(rec.mode(g) == 3);              % the arrow's lines first,
            elseif any(rec.mode(g) == 2), g = g(rec.mode(g) == 2); end      % then the bead's
            [~, i] = min(abs(rec.b(g))); i = g(i);
            P.target = rec.b(i); P.middle = rec.ang(i); fineSteer = false;
            P.targetWhy = sprintf('not reached (%s); the most balanced line seen: %s at %+.0f urad', P.why, ...
                bTxt(rec.b(i), rec.mode(i)), rec.ang(i));
            q1 = sprintf(['%s %s: the zero was not reached (%s). The most balanced line seen: %s at %+.0f urad ' ...
                'from the plane''s start (now %+.0f urad, %s).'], m.name, axName, P.why, bTxt(rec.b(i), rec.mode(i)), ...
                rec.ang(i), theta, bTxt(lastB(), rec.mode(end)));
            say(6, {q1, 'Go to the most balanced line  /  Back to the start  /  Stay here'});
            fprintf('   QUESTION: %s\n', q1);
            c = 'go';
            if ~isempty(o.answerFcn)
                c = lower(char(o.answerFcn(P, rec)));
            elseif o.ask && ~isempty(view) && view.isOpen()
                k = view.ask('Waiting for you: where to?', {'Go to the most balanced line', 'Back to the start', 'Stay here'});
                keys = {'go', 'back', 'stay'};
                if k == 0, userStop(); c = 'stay'; else, c = keys{k}; end
            elseif o.ask
                s = lower(strtrim(input('   go / back / stay? ', 's')));
                c = 'stay'; if startsWith(s, 'g'), c = 'go'; elseif startsWith(s, 'b'), c = 'back'; end
            end
            if strcmp(c, 'goall'), c = 'go'; end
            if ~any(strcmp(c, {'go', 'back', 'stay'})), c = 'stay'; end
            fprintf('   your answer: %s\n', c);
            P.choice = c;
            switch c
                case 'go',   goAngle(rec.ang(i));
                case 'back', goAngle(0); P.target = P.bStart;
            end
        end

        function goAngle(th)
            % to the tilt th (urad from the plane's start) by the json calibration, one line there
            n = m.stepsForAngle(ai, th - theta);
            if n ~= 0, stepLine(n); end
            say(6, {sprintf('%s %s at %+.0f urad from the plane''s start (aimed at %+.0f): balance %+.3f.', m.name, ...
                axName, theta, th, lastB())});
        end

        function tf = symmetricHere(passNo)
            % the last line very symmetric (|balance| <= symTol)? One more
            % line at the same place (it replaces the first) must agree.
            tf = false; symAnswer = '';
            if lv('symTol') <= 0, return; end
            b1 = lastB();
            if ~(isfinite(b1) && abs(b1) <= lv('symTol')), return; end
            mdBefore = rec.mode(end);
            io1 = [rec.bCore(end) rec.bOuter(end)];     % (the inside and the outside of that line)
            say(2 + min(passNo, 2), {sprintf('%s: very symmetric (within %.3f). Once more here, to make sure.', ...
                bTxt(b1, mdBefore), lv('symTol'))});
            q2 = oneLine(passNo, true, sprintf('repeat: very symmetric? (the line before: %+.3f)', b1));
            if halted() || q2.lost, return; end
            if q2.mode > mdBefore && mdBefore >= 1
                % symmetric here by the outside (or the inside), and the bead's own
                % feature is now seen twice: it is preferred - go on with it
                say(2 + min(passNo, 2), {sprintf(['Symmetric here by the %s, and the bead is seen: from now on the %s ' ...
                    '(%s) - the search goes on.'], lower(modeName(mdBefore)), lower(modeName(q2.mode)), ...
                    bTxt(q2.balance, q2.mode))});
                return
            end
            if ~isfinite(q2.balance) || abs(q2.balance) > lv('symTol')
                say(2 + min(passNo, 2), {sprintf('Not confirmed (%s): the search goes on.', ifelse(isfinite(q2.balance), ...
                    bTxt(q2.balance, q2.mode), 'the bead not seen on the repeat line'))});
                return
            end
            % confirmed: YOU decide - stay here (next plane) or go on searching
            here = axisCounter() - cnt0;
            q1 = sprintf(['%s %s at %+d steps from the plane''s start: very symmetric (%s, then %+.3f; within ' ...
                '%.3f). Stay here and go on to the next plane, or continue the search?'], m.name, axName, here, ...
                bTxt(b1, mdBefore), q2.balance, lv('symTol'));
            if mdBefore == 2 && bothMode()
                % the inside AND the outside, each on both lines
                io2 = [q2.core q2.outer];
                both = all(isfinite([io1 io2])) && all(abs([io1 io2]) <= lv('symTol'));
                ioTxt = sprintf('inside %+.3f / %+.3f, outside %+.3f / %+.3f', io1(1), io2(1), io1(2), io2(2));
                if both
                    q1 = sprintf(['%s %s at %+d steps from the plane''s start: very symmetric - the inside AND the ' ...
                        'outside within %.3f (%s). Stay here and go on to the next plane, or continue the search?'], ...
                        m.name, axName, here, lv('symTol'), ioTxt);
                else
                    q1 = sprintf(['%s %s at %+d steps from the plane''s start: the mean of the inside and the outside ' ...
                        'is at 0 (%+.3f, then %+.3f), but they are not both within %.3f (%s). Stay here and go on ' ...
                        'to the next plane, or continue the search?'], m.name, axName, here, b1, q2.balance, ...
                        lv('symTol'), ioTxt);
                end
            end
            say(2 + min(passNo, 2), {q1, 'Stay here, next plane  /  Stay, and don''t ask again  /  Continue the search'});
            fprintf('   QUESTION: %s\n', q1);
            c = 'continue';
            if autoSym
                c = 'stay'; fprintf('   (not asked: you chose "Stay, don''t ask again")\n');
            elseif ~isempty(o.symAnswerFcn)
                c = lower(char(o.symAnswerFcn(P, rec)));
            elseif ~isempty(view) && view.isOpen()
                k = view.ask('Waiting for you: very symmetric here - stay?', ...
                    {'Stay here, next plane', 'Stay, don''t ask again', 'Continue the search'});
                keys = {'stay', 'stayall', 'continue'};
                if k == 0, userStop(); else, c = keys{k}; end
            elseif o.ask
                s = lower(strtrim(input('   stay / all (stay, don''t ask again) / continue? ', 's')));
                if startsWith(s, 's'), c = 'stay'; elseif startsWith(s, 'a'), c = 'stayall'; end
            end
            fprintf('   your answer: %s\n', c);
            yesPressed = ~autoSym && any(strcmp(c, {'stay', 'stayall'}));   % (a press, not the automatic stay)
            if strcmp(c, 'stayall'), autoSym = true; c = 'stay'; end
            symAnswer = c;
            tf = strcmp(c, 'stay');
            if ~tf, say(2 + min(passNo, 2), {'You chose to continue: the search goes on.'}); end
        end

        function stayedSymmetric(where)
            P.target = lastB(); P.middle = axisCounter() - cnt0; P.choice = 'symmetric';
            P.targetWhy = sprintf('very symmetric %s (%s, within %.3f): stayed there', where, bTxt(P.target, rec.mode(end)), ...
                lv('symTol'));
            say(6, {sprintf('%s %s: %s. On to the next step.', m.name, axName, P.targetWhy)});
            fprintf('   %s\n', P.targetWhy);
        end

        function c = askMove()
            % before moving: show where the middle is and ask (go / back /
            % stay). 'go' without asking when o.ask is false.
            c = 'go';
            here = axisCounter() - cnt0;
            if isfinite(P.target) && isfinite(P.middle)
                q1 = sprintf(['Move %s %s to the middle? It is at about %+.0f steps from the plane''s start (balance %+.3f ' ...
                    'there); the mirror is now at %+d steps (balance %+.3f).'], m.name, axName, P.middle, P.target, here, lastB());
            elseif isfinite(P.target)
                q1 = sprintf('Move %s %s to balance %+.3f (%s)? The mirror is now at %+d steps (balance %+.3f).', ...
                    m.name, axName, P.target, P.targetWhy, here, lastB());
            else
                q1 = sprintf('No clear middle (%s). Move %s %s back to the start counter (%+d steps)?', P.targetWhy, ...
                    m.name, axName, -here);
            end
            if isfinite(P.target) && isfinite(P.bStart)
                q1 = sprintf('%s The plane started %.0f%% of the edge-to-edge range from the middle (settled below %.0f%%).', ...
                    q1, 100 * abs(P.bStart - P.target) / (2 * lv('edge')), 100 * o.doneFrac);
            end
            q2 = sprintf(['Go to the middle  /  Go, and don''t ask again  /  Back to the start (balance %+.3f, steered ' ...
                'by the lines)  /  Stay here (%+d steps)'], P.bStart, here);
            say(6, {q1, q2});
            fprintf('   QUESTION: %s\n   %s\n', q1, q2);
            if ~o.ask || autoGo
                if autoGo, fprintf('   (not asked: you chose "Go, and don''t ask again")\n'); end
                return
            end
            labels = {'Go to the middle', 'Go, don''t ask again', 'Back to the start', 'Stay here'};
            keys = {'go', 'goall', 'back', 'stay'};
            if ~isempty(o.answerFcn)
                c = lower(char(o.answerFcn(P, rec)));
            elseif ~isempty(view) && view.isOpen()
                k = view.ask('Waiting for you: go to the middle?', labels);
                if k == 0, userStop(); c = 'stay'; else, c = keys{k}; end
            else
                s = lower(strtrim(input('   go / all (go, don''t ask again) / back / stay? ', 's')));
                c = 'stay';
                if startsWith(s, 'g'), c = 'go'; elseif startsWith(s, 'a'), c = 'goall';
                elseif startsWith(s, 'b'), c = 'back'; end
            end
            if ~any(strcmp(c, keys)), c = 'stay'; end
            fprintf('   your answer: %s\n', c);
            if strcmp(c, 'goall'), autoGo = true; c = 'go'; end
        end

        function backByCounter()
            n = cnt0 - axisCounter();
            if n ~= 0, moveAxis(n); end
            q = lineHere(3);
            say(6, {sprintf('%s %s back to the start counter: moved %+d steps. Balance %+.3f (start %+.3f).', ...
                m.name, axName, n, q.balance, P.bStart)});
        end

        function k = slopeOf(passNo, target)
            % balance per counter step from the lines of one pass, near the
            % target balance (within one edge of it), where it is about straight
            k = NaN;
            sel = find(rec.kind == passNo & isfinite(rec.b));
            if passNo == 2
                k2 = find(rec.kind == 2, 1);
                if ~isempty(k2) && k2 > 1 && isfinite(rec.b(k2 - 1)), sel = [k2 - 1; sel]; end
            end
            if numel(sel) < 2, return; end
            c = sel(abs(rec.b(sel) - target) <= o.edge);
            if numel(c) >= 2 && max(rec.cnt(c)) > min(rec.cnt(c)), sel = c; end
            if max(rec.cnt(sel)) == min(rec.cnt(sel)), return; end
            pp = polyfit(rec.cnt(sel), rec.b(sel), 1);
            k = pp(1);
        end

        function finishPlane()
            P.cntEnd = axisCounter();
            P.bEnd = lastB();
            g = find(isfinite(rec.A), 1, 'last'); if ~isempty(g), P.Aend = rec.A(g); end
            P.nLines = numel(rec.cnt);
            P.done = isempty(abortWhy) && any(strcmp(P.choice, {'go', 'symmetric'})) && isfinite(P.target) && isfinite(P.bEnd) && ...
                (abs(P.bEnd - P.target) <= lv('tolB') || ~fineSteer);
            % settled: the start was already within doneFrac of the middle
            % (in balance: doneFrac x the edge-to-edge range 2 x edge), and it
            % went there; or the balance hardly changes with this mirror
            flat = ~isfinite(P.target) && contains(P.targetWhy, 'hardly changes');
            bS = P.bStart;
            if ~isempty(rec.mode) && rec.mode(end) ~= rec.mode(1)
                % the plane ended on the other balance: the start line's value in that one
                switch rec.mode(end)
                    case 3, bS = rec.bArrow(1);         % (NaN when the bead was not seen at the start: not settled)
                    case 2, bS = rec.bCore(1);
                    otherwise, bS = rec.bOuter(1);
                end
            end
            if isfinite(P.target) && isfinite(bS), P.offFrac = abs(bS - P.target) / (2 * lv('edge')); end
            P.settled = isempty(abortWhy) && ((P.done && P.offFrac <= o.doneFrac) || flat);
            if strcmp(o.measure, 'arrow'), P.assess = ifelse(any(rec.mode == 3), 'arrow', 'line'); end
            stx = P.targetWhy;
            if ~isempty(P.why), stx = strtrim([stx '; ' P.why]); end
            if ~isempty(P.choice), stx = strtrim([stx '; your choice: ' P.choice]); end
            if strcmp(o.method, 'approach')
                if isempty(rec.mode), m1 = 0; m2 = 0; else, m1 = rec.mode(1); m2 = rec.mode(end); end
                if m1 == m2, vTxt = sprintf('%s -> %+.3f', bTxt(P.bStart, m1), P.bEnd);
                else, vTxt = sprintf('%s at the start -> %s', bTxt(P.bStart, m1), bTxt(P.bEnd, m2)); end
                if isfinite(P.offFrac), sTxt = sprintf('started %.0f%% of the edge-to-edge range from 0', 100 * P.offFrac);
                else, sTxt = 'the start not comparable (the bead not seen there)'; end
                P.resultLine = sprintf(['pass %d, %s cycle %d, plane %s (z %.2f, %s %s): %s; ' ...
                    '%s%s; moved %+.0f urad (counter %d -> %d); %d lines%s'], ...
                    iPass, axName, cyc, planeName{plane}, z, m.name, axName, vTxt, sTxt, ifelse(P.settled, ...
                    sprintf(' (within %.0f%%: settled)', 100 * o.doneFrac), ''), theta, P.cntStart, P.cntEnd, P.nLines, ...
                    ifelse(isempty(stx), '', ['; ' stx]));
            else
                P.resultLine = sprintf(['pass %d, %s cycle %d, plane %s (z %.2f, %s %s): balance %+.3f -> %+.3f (target %+.3f); ' ...
                    'started %.0f%% from the middle%s; edges %s steps (%s), middle %+.0f; counter %d -> %d; %d lines%s'], ...
                    iPass, axName, cyc, planeName{plane}, z, m.name, axName, P.bStart, P.bEnd, P.target, 100 * P.offFrac, ...
                    ifelse(P.settled, sprintf(' (within %.0f%%: settled)', 100 * o.doneFrac), ''), mat2str(round(P.edges)), ...
                    edgeWords(P.edgesOk), P.middle, P.cntStart, P.cntEnd, P.nLines, ifelse(isempty(stx), '', ['; ' stx]));
            end
            P.tiltXY = thXY;
            allPlanes{end + 1} = struct('P', P, 'rec', rec, 'xyStart', xyStart, 'xyEnd', xyEnd, 'theta', theta, ...
                'thXY', thXY, 'arec', []); %#ok<SETNU>
            fprintf('   %s\n', P.resultLine);
            say(7, {P.resultLine});
            if ~isempty(runDir)
                try, view.snapshot(fullfile(runDir, sprintf('plane%d.png', kPlane))); catch, end
                try, saveLines(rec, cnt0, fullfile(runDir, sprintf('plane%d_lines.png', kPlane)), ...
                        sprintf('plane %s (z = %.2f um), %s %s: every line, folded at the shadow''s centre', ...
                        planeName{plane}, z, m.name, axName), sides); catch, end
                save(fullfile(runDir, sprintf('plane%d.mat', kPlane)), 'P', 'rec', 'xyStart', 'xyEnd', '-v7');
            end
        end

        % ---------------- the arrow ----------------
        function tf = chooseAssess()
            % (assess 'arrowxy') the arrow when the bead is seen in the fine scan, else the line symmetry
            tf = false;
            if qF.lost
                say(1, {'No clear shadow in the fine scan: this plane uses the line symmetry.'});
                fprintf('   no clear shadow in the fine scan: line symmetry for this plane\n');
                return
            end
            tf = qF.beadSeen;
            if ~tf
                seenTxt = sprintf(['NO BEAD SEEN in the fine scan (the brightest spot inside the shadow stands %.0f kcps ' ...
                    'out, %.0f needed)'], qF.prom, qF.promNeed);
                say(1, {[seenTxt '.'], sprintf('This plane uses the line symmetry along %s.', axName)});
                fprintf('   %s: line symmetry along %s for this plane\n', seenTxt, axName);
            end
        end

        function arrowPlane()
            % the plane by the arrow: fine xy scans, the plane's mirror moves
            % in x and y together until the bead is in the middle
            P.assess = 'arrow'; arrowNow = true;
            if ~isfinite(bgRef(plane)), bgRef(plane) = qF.bg; end
            if ~isempty(view)
                view.arrowMode(sprintf('cycle %d, plane %s: %s x and y - the arrow', cyc, planeName{plane}, m.name), tol, ...
                    o.dimFloor * bgRef(plane));
                view.showArrow(SF.img, SF.xv, SF.yv, qF, arrowLabel(qF));
            end
            addArec(qF, SF, 0);
            fc = snapC(qF.c);
            P.arrowStart = qF.arrow; P.bStart = qF.len; P.depthStart = qF.depth; P.middleXY = qF.c; P.rCircle = qF.r;
            plotArrow();
            if ~isempty(view) && ~isempty(runDir), try, view.snapshot(fullfile(runDir, sprintf('plane%d_xy.png', kPlane))); catch, end, end
            say(1, {sprintf(['The middle of the shadow is at (%.2f, %.2f) um, the bead at (%.2f, %.2f): the arrow is ' ...
                '(%+.3f, %+.3f) um, length %.3f.'], qF.c, qF.bead, qF.arrow, qF.len), sprintf(['%s moves in x and y ' ...
                'together until the arrow is within %.3f um (the bead in the middle).'], m.name, tol)});
            fprintf('   the arrow at the start: (%+.3f, %+.3f) um, length %.3f (bead %.0f kcps above its surroundings)\n', ...
                qF.arrow, qF.len, qF.prom);
            % 1. very close already?
            if qF.len <= tol
                if arrowStay(), arrowStayed('at the start'); finishArrow(); return; end
                if halted(), finishArrow(); return; end
            end
            % 2. how the arrow follows the mirror: from this plane's last visit, or probes
            J = Jstore{plane};
            if isempty(J) || any(~isfinite(J(:)))
                J = NaN(2);
                for k = 1:2
                    [ok, dv, dth] = probeAxis(k);
                    if ~ok
                        if ~halted(), notReachedArrow(); end
                        finishArrow(); return
                    end
                    J(:, k) = dv / dth;
                end
                fprintf('   the arrow follows %s: x [%+.4f %+.4f], y [%+.4f %+.4f] um per urad\n', m.name, J(:, 1), J(:, 2));
            else
                say(2, {sprintf(['How the arrow follows %s is known from this plane''s last visit (x [%+.4f %+.4f], ' ...
                    'y [%+.4f %+.4f] um per urad): no probe.'], m.name, J(:, 1), J(:, 2))});
            end
            Jstore{plane} = J;
            % 3. toward (0, 0): each move arrowGain of the way
            best = min(arec.len(arec.seen)); noGain = 0; nMoves = 0; P.why = '';
            while ~halted()
                v = arec.v(end, :)';
                if norm(v) <= tol
                    if arrowStay()
                        arrowStayed(sprintf('at x %+.0f, y %+.0f urad from the plane''s start', thXY));
                        finishArrow(); return
                    end
                    if halted(), break; end
                    v = arec.v(end, :)';
                end
                if nMoves >= o.arrowMaxScans, P.why = sprintf('not reached in %d moves', o.arrowMaxScans); break; end
                if any(~isfinite(J(:))) || rcond(J) < 1e-6
                    P.why = sprintf('the arrow does not follow %s clearly here (its x and y move it the same way)', m.name);
                    break
                end
                dth = -o.arrowGain * (J \ v);
                nv = [m.stepsForAngle(1, dth(1)), m.stepsForAngle(2, dth(2))];
                if max(abs(nv)) > o.arrowMaxStep, nv = round(nv * o.arrowMaxStep / max(abs(nv))); end
                if all(abs(nv) < o.minStep)
                    [~, kk] = max(abs(dth)); nv = [0 0]; nv(kk) = sign(dth(kk)) * o.minStep;
                end
                nv = travelLimit(nv);
                if all(nv == 0)
                    P.why = sprintf('at the travel limit (%d steps from the plane''s start)', o.maxTravel); break
                end
                vB = v; thB = thXY;
                say(3, {sprintf(['Arrow (%+.3f, %+.3f) um: %s moves %+d / %+d steps (x / y; %+.0f / %+.0f urad), %.0f%% ' ...
                    'of the way to (0, 0).'], v, m.name, nv, dth, 100 * o.arrowGain)});
                [ok, why] = stepArrow(nv, 2);
                nMoves = nMoves + 1;
                if ~ok, P.why = why; break; end
                dv = arec.v(end, :)' - vB; dT = (thXY - thB)';
                if norm(dT) > 0 && all(isfinite(dv))
                    J = J + ((dv - J * dT) * dT') / (dT' * dT);         % (Broyden: the response, updated)
                    Jstore{plane} = J;
                end
                if arec.len(end) < 0.9 * best, best = arec.len(end); noGain = 0; else, noGain = noGain + 1; end
                if noGain >= 3, P.why = 'the arrow did not get shorter in 3 moves'; break; end
            end
            if ~halted(), notReachedArrow(); end
            finishArrow();
        end

        function [ok, dv, dth] = probeAxis(k)
            % + steps on one axis (doubled until the arrow clearly changes):
            % how the arrow follows it. When + is blocked (too dim, the bead
            % lost) the probe goes - instead.
            ok = false; dv = [NaN; NaN]; dth = 0;
            v0 = arec.v(end, :)'; th0 = thXY(k); n = o.arrowProbe; total = 0; dirn = 1; flipped = false;
            kdA = 0; if isfield(o.knownDir, m.name), kdA = o.knownDir.(m.name)(k); end
            if kdA ~= 0 && isfinite(v0(k)) && v0(k) ~= 0, dirn = sign(v0(k)) * kdA; end   % (knownDir: toward 0)
            while true
                nv = [0 0]; nv(k) = dirn * n; nv = travelLimit(nv);
                if nv(k) == 0, P.why = sprintf('travel limit during the probe of %s %s', m.name, axNames(k)); return; end
                say(2, {sprintf('Probe: %s %s %+d steps - how does the arrow follow it?', m.name, axNames(k), nv(k))});
                [ok2, why] = stepArrow(nv, 1);
                if halted(), return; end
                if ~ok2
                    if total == 0 && ~flipped
                        flipped = true; dirn = -1;
                        say(2, {sprintf('%s - the probe goes the other way.', why)});
                        continue
                    end
                    P.why = why; return
                end
                total = total + abs(nv(k));
                dv = arec.v(end, :)' - v0; dth = thXY(k) - th0;
                if norm(dv) >= o.arrowMinResp || total >= o.arrowMaxProbe
                    if norm(dv) < o.arrowMinResp
                        fprintf('   (the arrow changed only %.3f um after %d steps of %s %s)\n', norm(dv), total, m.name, axNames(k));
                    end
                    ok = dth ~= 0;
                    if ~ok, P.why = 'the probe did not move the mirror'; end
                    return
                end
                n = min(2 * n, o.arrowMaxProbe - total);
            end
        end

        function [ok, why] = stepArrow(nv, kind)
            % one move of both axes, one fine scan there, the guards (a move
            % that breaks one is undone by the json calibration)
            ok = false; why = '';
            userStop();
            if halted(), return; end
            thB = thXY;
            moveBoth(nv);
            [q, S] = fineHere(fc, 'fine', sprintf('after %s %+d / %+d steps (x / y)', m.name, nv(1), nv(2)));
            if halted() || isempty(q), return; end
            jumpLim = o.maxJump + 0.003 * sum(abs(nv));
            if q.lost
                why = 'the shadow was lost in the fine scan';
            elseif norm(q.c - fc) > jumpLim
                abort(sprintf(['the shadow jumped %.2f um after %s moved %s steps (more than %.2f um: another bead?) - ' ...
                    'mirrors left where they are'], norm(q.c - fc), m.name, mat2str(nv), jumpLim));
                return
            elseif q.bg < o.dimFloor * bgRef(plane)
                why = sprintf('too dim this way (the surface at %.0f%% of the plane''s first level)', 100 * q.bg / bgRef(plane));
            elseif ~q.beadSeen
                why = 'the bead was not seen after this move';
            end
            if ~isempty(why)
                undo = [m.stepsForAngle(1, thB(1) - thXY(1)), m.stepsForAngle(2, thB(2) - thXY(2))];
                moveBoth(undo);
                why = sprintf('%s - the move was undone (%s %s steps)', why, m.name, mat2str(undo));
                say(3, {why}); fprintf('   %s\n', why);
                return
            end
            addArec(q, S, kind);
            fc = snapC(q.c); planeMid{plane} = q.c; centre = q.c;
            plotArrow();
            say(3, {sprintf(['%s now x %+.0f, y %+.0f urad from the plane''s start. Arrow (%+.3f, %+.3f) um, length %.3f ' ...
                '(very close below %.3f).'], m.name, thXY, q.arrow, q.len, tol)});
            ok = true;
        end

        function nv = travelLimit(nv)
            cntNow = m.getPosition() - cntXY0;
            for kk = 1:2
                nv(kk) = max(-o.maxTravel - cntNow(kk), min(o.maxTravel - cntNow(kk), round(nv(kk))));
            end
        end

        function tf = arrowStay()
            % the arrow within tol: once more here (it must agree), then you decide
            tf = false;
            v1 = arec.len(end);
            say(4, {sprintf('Arrow %.3f um: very close (within %.3f). Once more here, to make sure.', v1, tol)});
            [q2, S2] = fineHere(fc, 'repeat', sprintf('repeat: arrow within %.3f um? (the scan before: %.3f)', tol, v1));
            if halted() || isempty(q2), return; end
            if q2.lost || ~q2.beadSeen
                say(4, {'Not confirmed (the bead was not seen this time): the search goes on.'}); return
            end
            addArec(q2, S2, arec.kind(end));
            plotArrow();
            if q2.len > tol
                say(4, {sprintf('Not confirmed (arrow %.3f um): the search goes on.', q2.len)}); return
            end
            q1 = sprintf(['%s at x %+.0f, y %+.0f urad from the plane''s start: the arrow is %.3f, then %.3f um (within ' ...
                '%.3f) - the bead is in the middle. Stay here and go on to the next plane, or continue?'], m.name, thXY, ...
                v1, q2.len, tol);
            say(4, {q1, 'Stay here, next plane  /  Stay, and don''t ask again  /  Continue'});
            fprintf('   QUESTION: %s\n', q1);
            c = 'continue';
            if autoSym
                c = 'stay'; fprintf('   (not asked: you chose "Stay, don''t ask again")\n');
            elseif ~isempty(o.symAnswerFcn)
                c = lower(char(o.symAnswerFcn(P, arec)));
            elseif ~isempty(view) && view.isOpen()
                k = view.ask('Waiting for you: the bead is in the middle - stay?', ...
                    {'Stay here, next plane', 'Stay, don''t ask again', 'Continue (tighter)'});
                keys = {'stay', 'stayall', 'continue'};
                if k == 0, userStop(); else, c = keys{k}; end
            elseif o.ask
                s = lower(strtrim(input('   stay / all (stay, don''t ask again) / continue? ', 's')));
                if startsWith(s, 's'), c = 'stay'; elseif startsWith(s, 'a'), c = 'stayall'; end
            end
            fprintf('   your answer: %s\n', c);
            yesPressed = ~autoSym && any(strcmp(c, {'stay', 'stayall'}));
            if strcmp(c, 'stayall'), autoSym = true; c = 'stay'; end
            tf = strcmp(c, 'stay');
            if ~tf && ~halted()
                tol = tol / 2;
                say(4, {sprintf('You chose to continue: "very close" is now %.3f um.', tol)});
            end
        end

        function arrowStayed(where)
            P.choice = 'symmetric';
            P.targetWhy = sprintf('the bead in the middle %s (arrow %.3f um, within %.3f): stayed there', where, ...
                arec.len(end), tol);
            say(5, {sprintf('%s: %s. On to the next step.', m.name, P.targetWhy)});
            fprintf('   %s\n', P.targetWhy);
        end

        function notReachedArrow()
            % stopped before the bead reached the middle (P.why): ask - to the
            % shortest arrow seen / back to the plane's start / stay
            g = find(arec.seen & arec.bg >= o.dimFloor * bgRef(plane));
            if isempty(g), P.choice = 'stay'; return; end
            [~, i] = min(arec.len(g)); i = g(i);
            P.targetWhy = sprintf(['not reached (%s); the shortest arrow seen: %.3f um at x %+.0f, y %+.0f urad from ' ...
                'the plane''s start'], P.why, arec.len(i), arec.th(i, :));
            q1 = sprintf(['%s: the bead did not reach the middle (%s). The shortest arrow seen: %.3f um at x %+.0f, y %+.0f ' ...
                'urad from the plane''s start (now x %+.0f, y %+.0f urad, arrow %.3f).'], m.name, P.why, arec.len(i), ...
                arec.th(i, :), thXY, arec.len(find(arec.seen, 1, 'last')));
            say(5, {q1, 'Go to the shortest arrow  /  Back to the start  /  Stay here'});
            fprintf('   QUESTION: %s\n', q1);
            c = 'go';
            if ~isempty(o.answerFcn)
                c = lower(char(o.answerFcn(P, arec)));
            elseif o.ask && ~isempty(view) && view.isOpen()
                k = view.ask('Waiting for you: where to?', {'Go to the shortest arrow', 'Back to the start', 'Stay here'});
                keys = {'go', 'back', 'stay'};
                if k == 0, userStop(); c = 'stay'; else, c = keys{k}; end
            elseif o.ask
                s = lower(strtrim(input('   go / back / stay? ', 's')));
                c = 'stay'; if startsWith(s, 'g'), c = 'go'; elseif startsWith(s, 'b'), c = 'back'; end
            end
            if strcmp(c, 'goall'), c = 'go'; end
            if ~any(strcmp(c, {'go', 'back', 'stay'})), c = 'stay'; end
            fprintf('   your answer: %s\n', c);
            P.choice = c;
            switch c
                case 'go',   goTilt(arec.th(i, :));
                case 'back', goTilt([0 0]);
            end
        end

        function goTilt(th)
            % to the tilt th [x y] (urad from the plane's start) by the json calibration, one fine scan there
            nv = [m.stepsForAngle(1, th(1) - thXY(1)), m.stepsForAngle(2, th(2) - thXY(2))];
            if all(nv == 0), return; end
            moveBoth(nv);
            [q, S] = fineHere(fc, 'fine', sprintf('to the chosen place (x %+.0f, y %+.0f urad)', th));
            if isempty(q) || q.lost, return; end
            addArec(q, S, 3);
            fc = snapC(q.c); planeMid{plane} = q.c; centre = q.c;
            plotArrow();
            say(5, {sprintf('%s at x %+.0f, y %+.0f urad from the plane''s start (aimed at %+.0f, %+.0f): %s.', m.name, ...
                thXY, th, ifelse(q.beadSeen, sprintf('arrow (%+.3f, %+.3f) um, length %.3f', q.arrow, q.len), ...
                'no bead seen'))});
        end

        function addArec(q, S, kind)
            j = numel(arec.len) + 1;
            arec.v(j, :) = ifelse(q.beadSeen, q.arrow, [NaN NaN]);
            arec.len(j, 1) = ifelse(q.beadSeen, q.len, NaN);
            arec.seen(j, 1) = q.beadSeen;
            arec.c(j, :) = q.c; arec.bead(j, :) = q.bead; arec.r(j, 1) = q.r;
            arec.bg(j, 1) = q.bg; arec.depth(j, 1) = q.depth; arec.prom(j, 1) = q.prom;
            arec.th(j, :) = thXY; arec.cnt(j, :) = m.getPosition(); arec.kind(j, 1) = kind;
            arec.scanNo(j, 1) = nScansAll;
            arec.img{j, 1} = S.img; arec.xv{j, 1} = S.xv; arec.yv{j, 1} = S.yv;
        end

        function plotArrow()
            if isempty(view), return; end
            view.points((1:numel(arec.len))', arec.len, arec.bg, arec.kind);
            view.arrowPath(arec.v(arec.seen, :));
        end

        function finishArrow()
            P.assess = 'arrow';
            P.cntEnd = axisCounter();
            P.tiltXY = thXY; theta = thXY(ai);
            iL = find(arec.seen, 1, 'last');
            if ~isempty(iL), P.arrowEnd = arec.v(iL, :); P.bEnd = arec.len(iL); end
            P.nLines = numel(arec.len);
            P.target = 0; P.middle = NaN;
            P.done = isempty(abortWhy) && (strcmp(P.choice, 'symmetric') || (strcmp(P.choice, 'go') && P.bEnd <= o.arrowTol));
            P.settled = isempty(abortWhy) && strcmp(P.choice, 'symmetric') && all(thXY == 0);
            stx = P.targetWhy;
            if ~isempty(P.why) && ~contains(stx, P.why), stx = strtrim([stx '; ' P.why]); end
            if ~isempty(P.choice), stx = strtrim([stx '; your choice: ' P.choice]); end
            P.resultLine = sprintf(['pass %d, %s cycle %d, plane %s (z %.2f, %s x and y - THE ARROW): arrow (%+.3f, %+.3f) ' ...
                '-> (%+.3f, %+.3f) um, length %.3f -> %.3f%s; moved x %+.0f, y %+.0f urad (counters %s -> %s); %d fine ' ...
                'scans%s'], iPass, axName, cyc, planeName{plane}, z, m.name, P.arrowStart, P.arrowEnd, P.bStart, P.bEnd, ...
                ifelse(P.settled, sprintf(' (within %.3f at the start: settled)', o.arrowTol), ''), thXY, ...
                mat2str(cntXY0), mat2str(m.getPosition()), P.nLines, ifelse(isempty(stx), '', ['; ' stx]));
            allPlanes{end + 1} = struct('P', P, 'rec', rec, 'xyStart', xyStart, 'xyEnd', xyEnd, 'theta', theta, ...
                'thXY', thXY, 'arec', arec);
            fprintf('   %s\n', P.resultLine);
            say(5, {P.resultLine});
            arrowNow = false;
            if ~isempty(runDir)
                try, view.snapshot(fullfile(runDir, sprintf('plane%d.png', kPlane))); catch, end
                try, saveArrowPlane(arec, fullfile(runDir, sprintf('plane%d_arrow.png', kPlane)), ...
                        sprintf('plane %s (z = %.2f um), %s x and y: the arrow (middle of the shadow -> bead)', ...
                        planeName{plane}, z, m.name), o.arrowTol); catch, end
                save(fullfile(runDir, sprintf('plane%d.mat', kPlane)), 'P', 'rec', 'xyStart', 'xyEnd', 'arec', '-v7');
            end
        end
    end

    % =================================================================
    function X = xyFind(c, label)
        % one xy scan at plane z around c: the middle and the circle. A
        % scan with lost lines is scanned again (scanRetries); when the
        % middle is far from the window's centre the scan is repeated once
        % centred on it (to see the whole circle).
        X = []; tries = 0; recentred = false;
        while tries <= o.scanRetries
            userStop();
            if halted(), return; end
            [S, err] = rawScan('xy', c, z);
            [okS, nDone, nTot] = scanComplete(S.img);
            if ~okS
                tries = tries + 1;
                logScan('xy', 0, 'not used', S, [], sprintf('incomplete: %d of %d lines good%s', nDone, nTot, ...
                    ifelse(isempty(err), '', ['; scanner: ' err])));
                continue
            end
            X = findCircle(S.img, S.xv, S.yv, c);
            % the middle: a circle fitted to the shadow's edge (beadArrow) - a
            % bright bead inside does not pull it, as it did the depth-weighted
            % centre (kept as X.cDepth; 3 Dec 2026)
            X.cDepth = X.c; X.bead = [NaN NaN]; X.beadSeen = false;
            if ~X.lost && (strcmp(o.middle, 'edge') || strcmp(o.measure, 'arrow'))
                qE = beadArrow(S.img, S.xv, S.yv, struct('hint', X.c));
                if ~qE.lost && qE.closed && norm(qE.c - X.c) < 0.6
                    if strcmp(o.middle, 'edge'), X.c = qE.c; X.r = qE.r; end
                    X.bead = qE.bead; X.beadSeen = qE.beadSeen;
                end
            end
            X.c = snapC(X.c);
            logScan(label, 0, 'used', S, X, '');
            if X.lost
                abort(sprintf('no bead shadow in the xy scan at plane %s (z %.2f um) - mirrors left where they are', ...
                    planeName{plane}, z));
                X = []; return
            end
            if norm(X.c - c) > 0.8 && ~recentred
                fprintf('      (the middle is %.2f um from the window''s centre: once more, centred on it)\n', norm(X.c - c));
                recentred = true; c = X.c;
                continue
            end
            return
        end
        abort(sprintf('xy scan incomplete %d times in a row - the lab scanner keeps losing lines; mirrors left where they are', ...
            o.scanRetries + 1));
        X = [];
    end

    function [q, S] = fineHere(c, kind, note)
        % one fine xy scan around c: the middle, the bead, the arrow
        % (beadArrow). Then, if Pause was pressed: wait while the laser
        % power is changed by hand, scan the same place again (it replaces
        % the one before) and rescale the "too dim" floor to the new level.
        [q, S] = fineOnce(c, kind, note);
        while ~isempty(q) && ~halted() && ~isempty(view) && view.pauseRequested
            bgOld = q.bg;
            view.explain({'PAUSED - change the laser power by hand now. The mirrors stay where they are.', ...
                ['Then press Continue: the fine scan is taken again here, and its surface level becomes the new ' ...
                'reference for the "too dim" floor. The arrow does not depend on the power.']});
            fprintf('   PAUSED: change the laser power, then press Continue\n');
            view.waitPause('PAUSED: change the laser power by hand, then press Continue');
            userStop();
            if halted(), return; end
            [q, S] = fineOnce(c, kind, 'after a laser power change (replaces the scan before)');
            if ~isempty(q) && isfinite(q.bg) && bgOld > 0
                ratio = q.bg / bgOld;
                if isfinite(bgRef(plane)), bgRef(plane) = bgRef(plane) * ratio; end
                powerLog{end + 1} = sprintf(['%s: laser power changed at plane %s (%s, fine scan): the surface %.2fx as ' ...
                    'bright (%.0f -> %.0f kcps)'], datestr(now, 'HH:MM:SS'), planeName{plane}, m.name, ratio, bgOld, q.bg); %#ok<AGROW>
                fprintf('   %s\n', powerLog{end});
                if arrowNow && isfinite(bgRef(plane)), view.setDimLevel(o.dimFloor * bgRef(plane)); end
            end
        end
    end

    function [q, S] = fineOnce(c, kind, note)
        q = []; S = [];
        for t = 1:(1 + o.scanRetries)
            userStop();
            if halted(), return; end
            [S, err] = rawScan('fine', c, z);
            [okS, nDone, nTot] = scanComplete(S.img);
            if ~okS
                logScan(kind, 0, 'not used', S, [], sprintf('incomplete: %d of %d lines good%s', nDone, nTot, ...
                    ifelse(isempty(err), '', ['; scanner: ' err])));
                continue
            end
            q = beadArrow(S.img, S.xv, S.yv, struct('hint', c));
            logScan(kind, 0, 'used', S, q, note);
            if ~isempty(view), view.showArrow(S.img, S.xv, S.yv, q, arrowLabel(q)); end
            return
        end
        abort(sprintf(['fine xy scan incomplete %d times in a row - the lab scanner keeps losing lines; mirrors left ' ...
            'where they are'], o.scanRetries + 1));
        q = []; S = [];
    end

    function s = arrowLabel(q)
        if q.lost
            s = sprintf('plane %s, z %.2f, fine scan: no clear shadow', planeName{plane}, z);
        elseif q.beadSeen
            s = sprintf('plane %s, z %.2f: middle (%.2f, %.2f), r %.2f; bead (%.2f, %.2f): ARROW (%+.3f, %+.3f) um, %.3f', ...
                planeName{plane}, z, q.c, q.r, q.bead, q.arrow, q.len);
        else
            s = sprintf('plane %s, z %.2f: middle (%.2f, %.2f), r %.2f; NO BEAD SEEN', planeName{plane}, z, q.c, q.r);
        end
    end

    function q = lineHere(passNo)
        % one line along the axis through the middle; checked, measured,
        % recorded, shown. Then, if Pause was pressed: wait while the laser
        % power is changed by hand, scan the same line again (it replaces
        % the one before) and rescale the "too dim" guard to the new
        % brightness. The balance is a ratio: the power does not change it.
        q = oneLine(passNo, false);
        if ~halted() && isfield(q, 'noBead') && q.noBead
            % the arrow: the bead not seen on this line - once more here (a
            % second miss switches to the inside balance)
            q = oneLine(passNo, true, 'the bead not seen on the line: once more here');
        end
        while ~halted() && ~isempty(view) && view.pauseRequested && ~isempty(rec.cnt)
            dOld = rec.depth(end); bOld = rec.b(end); sOld = rec.scanNo(end);
            view.explain({'PAUSED - change the laser power by hand now. The mirrors stay where they are.', ...
                ['Then press Continue: this line is scanned again, and its brightness becomes the new reference for ' ...
                'the "too dim" guard. The balance does not depend on the power.']});
            fprintf('   PAUSED after scan %d: change the laser power, then press Continue\n', sOld);
            view.waitPause('PAUSED: change the laser power by hand, then press Continue');
            userStop();
            if halted(), return; end
            q = oneLine(passNo, true, 'after a laser power change (replaces the line before)');
            if ~q.lost && isfinite(dOld) && dOld > 0 && isfinite(q.depth)
                ratio = q.depth / dOld;
                depth0 = depth0 * ratio;
                powerLog{end + 1} = sprintf(['%s: laser power changed at plane %s (%s %s %+d steps): the shadow %.2fx as ' ...
                    'deep (%.0f -> %.0f kcps), balance %+.3f -> %+.3f'], datestr(now, 'HH:MM:SS'), planeName{plane}, ...
                    m.name, axName, axisCounter() - cnt0, ratio, dOld, q.depth, bOld, q.balance); %#ok<AGROW>
                fprintf('   %s\n', powerLog{end});
                view.setDimLevel(o.dimFrac * depth0);
            end
        end
    end

    function q = oneLine(passNo, replace, replaceNote)
        % replace = true: the line replaces the last one recorded (the same
        % mirror position, scanned again: after a pause, or to confirm a very
        % symmetric line); replaceNote goes into scans.csv
        if nargin < 3, replaceNote = 'scanned again (replaces the line before)'; end
        q = lostLine();
        for t = 1:(1 + o.scanRetries)
            userStop();
            if halted(), return; end
            c2 = [0 0]; c2(ai) = lineC; c2(oi) = fixedC;
            [S, err] = rawScan('line', c2, z);
            p = S.p;
            bad = ~isfinite(p) | p <= 0;
            med = median(p(~bad));
            if isfinite(med), bad = bad | p > 20 * med; end
            if any(bad)
                logScan('line', passNo, 'not used', S, [], sprintf('%d of %d points zero or absurd (scanner lost count%s)', ...
                    nnz(bad), numel(p), ifelse(isempty(err), '', ['; ' err])));
                continue
            end
            lsOpts = struct('hint', lineC, 'searchR', 1, 'rFold', rFold);
            if o.fixedMiddle, lsOpts.foldAt = foldC; lsOpts.foldHalfW = foldR; end
            q = lineSymmetry(p, S.pos, lsOpts);
            % the balance used: 'auto' = the outside (walls, rim) until the
            % bead's own feature is seen on 2 lines in a row, then the bead
            % (inside the shadow) - back to the outside only when it is gone
            % on 2 lines in a row; 'core' / 'outer' / 'all' fixed
            q.balanceAll = q.balance;
            j = numel(rec.cnt) + 1;
            if replace && j > 1, j = j - 1; end
            % 'arrow' = the inside ('core') until the bead itself is seen on 2
            % lines in a row, then the arrow (the bead - the middle, um); back
            % to the inside when it is not seen on 2 lines in a row
            if strcmp(o.measure, 'arrow'), seen = q.arrowSeen; else, seen = q.bead; end
            switch o.measure
                case 'core',  md = 2;
                case 'outer', md = 1;
                case 'all',   md = 0;
                otherwise
                    if strcmp(o.measure, 'arrow'), mLo = 2; mHi = 3; else, mLo = 1; mHi = 2; end
                    if j == 1
                        md = ifelse(seen, mHi, mLo);            % the plane's first line decides alone
                    else
                        % the line before - or, when the same place is scanned
                        % again, its first scan - is the other sighting
                        if replace && j <= numel(rec.mode), jP = j; else, jP = j - 1; end
                        mdPrev = rec.mode(jP); prevBead = rec.beadSeen(jP);
                        md = mdPrev;
                        if md == mLo && seen && prevBead, md = mHi; end
                        if md == mHi && ~seen && ~prevBead, md = mLo; end
                        if md ~= mdPrev
                            nSwitch = nSwitch + 1;
                            if mHi == 3
                                fprintf('      (%s)\n', ifelse(md == 3, ['the bead is seen on the line: from now on ' ...
                                    'the arrow (the bead - the middle)'], ['the bead is not seen on the line: back to ' ...
                                    'the inside balance']));
                            else
                                fprintf('      (%s)\n', ifelse(md == 2, ['the bead''s own feature is seen: from now on ' ...
                                    'the bead''s balance'], 'the bead''s feature is gone: back to the outside''s balance'));
                            end
                        end
                    end
            end
            if md == 3, q.balance = q.arrow; elseif md == 2, q.balance = q.core; elseif md == 1, q.balance = q.outer; end
            % the bead seen ('auto', beadBoth): the inside and the outside together
            if md == 2 && bothMode() && isfinite(q.core) && isfinite(q.outer), q.balance = (q.core + q.outer) / 2; end
            q.noBead = md == 3 && ~q.arrowSeen;          % (arrow mode, this line without the bead: once more)
            if md == 3 && ~q.arrowSeen, q.balance = NaN; end
            if md > 0 && ~isfinite(q.balance) && ~q.noBead, q.lost = true; end   % the shadow could not be measured
            q.mode = md;
            rec.mode(j, 1) = md; rec.beadSeen(j, 1) = seen;
            rec.bArrow(j, 1) = ifelse(q.arrowSeen, q.arrow, NaN);
            gPrev = find(isfinite(rec.xc(1:j - 1)), 1, 'last');
            rec.cnt(j, 1) = axisCounter(); rec.b(j, 1) = q.balance; rec.A(j, 1) = q.A;
            rec.xc(j, 1) = q.xc; rec.depth(j, 1) = q.depth; rec.bg(j, 1) = q.bg;
            rec.kind(j, 1) = passNo; rec.scanNo(j, 1) = nScansAll + 1;
            rec.bAll(j, 1) = q.balanceAll; rec.ang(j, 1) = theta; rec.core(j, :) = q.coreRange; rec.beadX(j, :) = q.beadX;
            rec.bCore(j, 1) = q.core; rec.bOuter(j, 1) = q.outer;
            rec.p{j, 1} = p; rec.pos{j, 1} = S.pos;
            % same bead: no jump between two lines, not too far from the xy
            % scan's middle; the line moves along itself with the shadow
            note = ''; stopNote = '';
            if replace, note = replaceNote; end
            if ~q.lost
                jumpLim = o.maxJump + 0.001 * movedSince;    % (+1 nm per mirror step since the last line)
                if ~isempty(gPrev) && abs(q.xc - rec.xc(gPrev)) > jumpLim
                    stopNote = sprintf(['the shadow jumped %+.2f um along the line since the last line (more than ' ...
                        '%.2f um after %d mirror steps: another bead?)'], q.xc - rec.xc(gPrev), jumpLim, movedSince);
                elseif abs(q.xc - lineC0) > o.maxShift
                    stopNote = sprintf(['the shadow is %+.2f um from the xy scan''s middle along the line (more than ' ...
                        '%.1f um: drift or another bead)'], q.xc - lineC0, o.maxShift);
                elseif abs(q.xc - lineC) > o.followAt
                    note = strtrim(sprintf('%s the line follows the shadow: centre %s %.2f -> %.2f um', note, axName, ...
                        lineC, snapC(q.xc)));
                    lineC = snapC(q.xc);
                end
            end
            movedSince = 0;
            logScan('line', passNo, 'used', S, q, strtrim([note ' ' stopNote]));
            if ~isempty(view)
                if strcmp(o.measure, 'arrow')
                    extra = ifelse(q.arrowSeen, sprintf('; the bead at %.2f, %.0f kcps above its pass', q.beadPos, ...
                        q.arrowProm), '; the bead not seen on this line');
                else
                    extra = ifelse(q.bead, sprintf('; bead''s bump %.0f kcps', q.bump), '; no bead bump');
                end
                view.showLine(S.pos, p, q, sprintf('line %d (%s): %s (%s)%s', numel(rec.cnt), passName(passNo), ...
                    bTxt(q.balance, q.mode), balanceWords(q.balance), extra));
                plotPoints();
            end
            if ~isempty(stopNote)
                abort(sprintf('%s - mirrors left where they are. Run again', stopNote));
            end
            return
        end
        abort(sprintf('line scan incomplete %d times in a row - the lab scanner keeps losing count; mirrors left where they are', ...
            1 + o.scanRetries));
    end

    function plotPoints()
        % x: the tilt from the plane's start (urad, json calibration) for
        % the approach; the steps from the plane's start for the edges method
        if isempty(view), return; end
        if strcmp(o.method, 'approach'), xP = rec.ang; else, xP = rec.cnt - cnt0; end
        view.points(xP, rec.b, rec.depth, rec.kind);
        if strcmp(o.measure, 'arrow')
            view.markModes(xP, rec.b, 2 * (rec.mode == 3));     % (rings: the lines judged by the arrow)
        else
            view.markModes(xP, rec.b, rec.mode);
        end
    end

    function v = lv(name)
        % the level for the measure of the last line: the arrow's own (um) or
        % the balance's
        if isstruct(rec) && isfield(rec, 'mode') && ~isempty(rec.mode) && rec.mode(end) == 3
            v = o.arrowLev.(name);
        else
            v = o.(name);
        end
    end

    function s = bTxt(b, md)
        % a value in words: the arrow (um) or a balance
        if nargin < 2 || isempty(md), md = 0; end
        switch md
            case 3, s = sprintf('arrow %+.3f um (the bead - the middle)', b);
            case 2
                if bothMode(), s = sprintf('bead balance %+.3f (mean of inside and outside)', b);
                else, s = sprintf('inside (bead) balance %+.3f', b); end
            case 1, s = sprintf('outside balance %+.3f', b);
            otherwise, s = sprintf('balance %+.3f', b);
        end
    end

    function [lx, ly] = lineXY()
        if ai == 1, lx = [lineC - H, lineC + H]; ly = [fixedC fixedC];
        else, lx = [fixedC fixedC]; ly = [lineC - H, lineC + H]; end
    end

    function tf = bothMode()
        % once the bead is seen: the inside and the outside together
        tf = strcmp(o.measure, 'auto') && o.beadBoth;
    end

    function b = lastB()
        g = find(isfinite(rec.b), 1, 'last');
        if isempty(g), b = NaN; else, b = rec.b(g); end
    end

    function s = balanceWords(b)
        if isstruct(rec) && isfield(rec, 'mode') && ~isempty(rec.mode) && rec.mode(end) == 3
            % the arrow: where the bead is
            if ~isfinite(b), s = 'the bead not seen';
            elseif abs(b) < o.arrowTol, s = 'the bead in the middle';
            elseif b > 0, s = sprintf('the bead %.2f um to the %s', b, sides{2});
            else, s = sprintf('the bead %.2f um to the %s', -b, sides{1}); end
            return
        end
        if ~isfinite(b), s = 'no shadow';
        elseif abs(b) < 0.02, s = 'both halves alike';
        elseif b > 0, s = sprintf('%s half brighter', sides{1});
        else, s = sprintf('%s half brighter', sides{2}); end
    end

    function [S, msg] = rawScan(kind, c, zz)
        % one call of the scanner (or the test's scan function)
        msg = ''; lastwarn('');
        oo = struct('pixelTime', o.pixelTime, 'fastScan', o.fastScan, 'autoSave', o.autoSave);
        if strcmp(kind, 'xy')
            oo.window = [o.xyWindow o.xyWindow]; oo.points = [o.xyPoints o.xyPoints];
        elseif strcmp(kind, 'fine')
            oo.window = [o.fineWindow o.fineWindow]; oo.points = [o.finePoints o.finePoints];
            oo.pixelTime = o.finePixelTime;
        else
            oo.window = [0 0]; oo.window(ai) = 2 * H;
            oo.points = [1 1]; oo.points(ai) = nPts;
        end
        t0 = tic;
        try
            if ~isempty(o.scanFcn), S = o.scanFcn(c, zz, oo); else, S = labScan(c, zz, oo); end
        catch e
            msg = e.message;
            hw = oo.window / 2;
            S = struct('img', zeros(oo.points(2), oo.points(1)), 'xv', c(1) + linspace(-hw(1), hw(1), oo.points(1)), ...
                'yv', c(2) + linspace(-hw(2), hw(2), oo.points(2)), 'z', zz);
        end
        S.img = double(S.img(:, :, 1));
        S.kind = kind; S.z = zz; S.duration = toc(t0); S.pixelTime = oo.pixelTime;
        if strcmp(kind, 'line')
            S.p = S.img(:)';
            if ai == 1, S.pos = double(S.xv(:)'); else, S.pos = double(S.yv(:)'); end
            if numel(S.p) ~= numel(S.pos) || numel(S.p) ~= nPts
                S.p = zeros(1, nPts); S.pos = lineC + linspace(-H, H, nPts);
            end
        end
        if isempty(msg), msg = lastwarn; end
    end

    function S = labScan(c, zz, oo)
        % an xy scan, or a line along x or y, at height zz around c
        sp = StageScanParams();
        hw = oo.window / 2;
        sp.from = [c(1) - hw(1), c(2) - hw(2), zz];
        sp.to = [c(1) + hw(1), c(2) + hw(2), zz];
        sp.numPoints = [oo.points(1) oo.points(2) 1];
        sp.fixedPos = [c(1) c(2) zz];
        sp.isFixed = [oo.points(1) == 1, oo.points(2) == 1, true];
        sp.pixelTime = oo.pixelTime;
        sp.continuous = false;
        sp.fastScan = oo.fastScan;
        sp.autoSave = oo.autoSave;
        sp.isMWContrastScan = false;
        if ~isequal(scanner.mStageName, stageName), scanner.switchTo(stageName); end
        scanner.startScan(sp);
        img = scanner.mScan;
        if all(~sp.isFixed(1:2))
            if isempty(img) || ~isnumeric(img) || ~isequal(size(img(:, :, 1)), [oo.points(2) oo.points(1)])
                img = zeros(oo.points(2), oo.points(1));
            end
            S = struct('img', double(img(:, :, 1)), 'xv', sp.getFirstScanAxisVector(), ...
                'yv', sp.getSecondScanAxisVector(), 'z', zz);
        else
            v = sp.getFirstScanAxisVector();
            n = numel(v);
            if isempty(img) || ~isnumeric(img) || numel(img(:, 1)) ~= n, img = zeros(n, 1); end
            img = double(img(:, 1));
            if sp.isFixed(2)        % a line along x
                S = struct('img', img', 'xv', v, 'yv', c(2), 'z', zz);
            else                    % a line along y
                S = struct('img', img, 'xv', c(1), 'yv', v, 'z', zz);
            end
        end
    end

    function logScan(kind, passNo, status, S, q, note)
        nScansAll = nScansAll + 1;
        cnt = axisCounter();
        xv = S.xv; yv = S.yv;
        cx = NaN; cy = NaN; bal = NaN; asym = NaN; dep = NaN; bgv = NaN; nz = NaN; bLine = NaN; bBead = NaN;
        if ~isempty(q)
            if isfield(q, 'balance')            % a line
                bal = q.balance; asym = q.A; dep = q.depth; bgv = q.bg; nz = q.noise;
                if isfield(q, 'balanceAll'), bLine = q.balanceAll; else, bLine = q.balance; end
                if isfield(q, 'core'), bBead = q.core; end
                if ai == 1, cx = q.xc; cy = fixedC; else, cx = fixedC; cy = q.xc; end
            else                                % an xy scan
                cx = q.c(1); cy = q.c(2); dep = q.depth; bgv = q.bg; nz = q.noise;
            end
        end
        aX = NaN; aY = NaN; bSeen = NaN; aTxt = '';
        if ~isempty(q) && isfield(q, 'len')       % a fine xy scan (the arrow in x and y)
            aX = q.arrow(1); aY = q.arrow(2); bSeen = double(q.beadSeen);
            if q.beadSeen, aTxt = sprintf(' arrow (%+.3f, %+.3f) %.3f', q.arrow, q.len); else, aTxt = ' no bead seen'; end
        elseif ~isempty(q) && isfield(q, 'arrowSeen') && strcmp(o.measure, 'arrow')   % a line: the arrow along it
            bSeen = double(q.arrowSeen);
            if q.arrowSeen
                if ai == 1, aX = q.arrow; else, aY = q.arrow; end
                aTxt = sprintf(' arrow %+.3f (bead at %.3f)', q.arrow, q.beadPos);
            else
                aTxt = ' no bead on the line';
            end
        end
        if isfield(S, 'pixelTime'), ptS = S.pixelTime; else, ptS = o.pixelTime; end
        if strcmp(kind, 'line'), pn = passName(passNo); else, pn = kind; end
        line = sprintf(['   scan %3d  %s  plane %s %-8s %-8s | %s %s %d (%+d) | z %.3f | x %.2f..%.2f (%d) y %.2f..%.2f (%d) ' ...
            '| %.1f s | %s: centre (%.3f, %.3f) balance %+.3f depth %.0f%s%s'], nScansAll, datestr(now, 'HH:MM:SS'), ...
            planeName{plane}, pn, status, m.name, axName, cnt, cnt - cnt0, S.z, min(xv), max(xv), numel(xv), ...
            min(yv), max(yv), numel(yv), S.duration, kind, cx, cy, bal, dep, aTxt, ifelse(isempty(note), '', ['  ' note]));
        fprintf('%s\n', line);
        scanLog{end + 1} = line;
        if isempty(csvFile), return; end
        fid = fopen(csvFile, 'a');
        if fid < 0, return; end
        fprintf(fid, ['%d,%s,%d,%s,%s,%s,%s,%s,%d,%d,%.4f,%.4f,%.4f,%d,%.4f,%.4f,%d,%g,%d,%.2f,%.4f,%.4f,%.4f,%.4f,' ...
            '%.1f,%.1f,%.2f,%.4f,%.4f,%.1f,%.4f,%.4f,%g,%.1f,%.1f,"%s"\n'], ...
            nScansAll, datestr(now, 'HH:MM:SS'), cyc, planeName{plane}, kind, pn, status, m.name, cnt, cnt - cnt0, ...
            S.z, min(xv), max(xv), numel(xv), min(yv), max(yv), numel(yv), 1000 * ptS, o.fastScan, ...
            S.duration, cx, cy, bal, asym, dep, bgv, nz, bLine, bBead, theta, aX, aY, bSeen, thXY(1), thXY(2), ...
            strrep(note, '"', ''''));
        fclose(fid);
    end

    function abort(why)
        if isempty(abortWhy), abortWhy = why; end
        userKind = 'abort';
        fprintf('   STOPPING: %s\n', why);
        if ~isempty(view), view.setStatus(['STOPPED: ' why]); end
    end

    function moveAxis(n)
        d = [0 0]; d(ai) = n;
        m.moveBy(d);
        movedSince = movedSince + abs(n);
        dTh = m.angleForSteps(ai, n);                    % (json calibration: + and - steps differ)
        theta = theta + dTh;
        thXY(ai) = thXY(ai) + dTh;
        tiltRun.(m.name)(ai) = tiltRun.(m.name)(ai) + dTh;
        if o.settle_s > 0, pause(o.settle_s); end
    end

    function moveBoth(nv)
        % the plane's mirror, both axes at once (the arrow): nv = [x y] steps
        nv = round(nv);
        if all(nv == 0), return; end
        m.moveBy(nv);
        movedSince = movedSince + sum(abs(nv));
        for kk = 1:2
            if nv(kk) == 0, continue; end
            dTh = m.angleForSteps(kk, nv(kk));
            thXY(kk) = thXY(kk) + dTh;
            tiltRun.(m.name)(kk) = tiltRun.(m.name)(kk) + dTh;
        end
        theta = thXY(ai);
        if o.settle_s > 0, pause(o.settle_s); end
    end

    function c = axisCounter()
        pp = m.getPosition();
        c = pp(ai);
    end

    function tf = halted()
        tf = any(strcmp(userKind, {'now', 'abort'}));
    end

    function tf = userStop()
        if ~isempty(view)
            drawnow;
            kReq = view.stopRequested;
            if ~isempty(kReq) && ~strcmp(userKind, 'abort') && ~strcmp(userKind, 'now'), userKind = kReq; end
        end
        tf = ~isempty(userKind);
    end

    function say(stage, body)
        if ischar(body), body = {body}; end
        nm = {'step 1/7: one xy scan - the middle and the circle', 'step 2/7: the first line', ...
            'step 3/7: pass 1, + to the edge', 'step 4/7: pass 2, - across to the other edge', ...
            'step 5/7: the middle between the edges', 'step 6/7: to the middle (steered by the lines)', ...
            'step 7/7: result'};
        if ischar(stage)
            hdr = 'DONE';
        elseif arrowNow
            nmA = {'step 1/5: fine xy scan - the middle, the bead, the arrow', ...
                'step 2/5: probes - how the arrow follows the mirror', 'step 3/5: moves toward (0, 0)', ...
                'step 4/5: very close - once more, then you decide', 'step 5/5: result'};
            hdr = sprintf('PASS %d  |  CYCLE %d of up to %d  |  PLANE %s (z = %.2f um)  |  %s x and y: THE ARROW  |  %s', ...
                iPass, cyc, o.maxCycles, planeName{plane}, z, m.name, nmA{min(stage, 5)});
        else
            hdr = sprintf('PASS %d  |  %s AXIS, CYCLE %d of up to %d  |  PLANE %s (z = %.2f um)  |  %s %s  |  %s', ...
                iPass, upper(axName), cyc, o.maxCycles, planeName{plane}, z, m.name, axName, nm{min(stage, 7)});
        end
        if ~isempty(view), view.explain([{hdr}; body(:)]); end
    end

    function setAxis(a)
        % the axis that is aligned now: the mirrors' axis and the line's
        % direction (the line's other coordinate stays at the middle)
        axName = a;
        ai = find(axNames == a);
        oi = 3 - ai;
        if ai == 1, sides = {'left', 'right'}; else, sides = {'lower', 'upper'}; end
        if ~isempty(view), view.setAxis(a); end
    end

    function txt = summaryText()
        lines = arrayfun(@(PP) ['  ' PP.resultLine], planes, 'UniformOutput', false);
        tl = {};
        for mnS = fieldnames(tiltRun)'
            mS = PiezoMirrors.get(mnS{1}); tS = tiltRun.(mnS{1});
            tl{end + 1} = sprintf(['real tilt of %s from the run''s start (json calibration): x %+.0f, y %+.0f urad; ' ...
                'to undo: PiezoMirrors.get(''%s'').moveBy([%d %d]) (open loop: check with an xy scan)'], mnS{1}, tS(1), ...
                tS(2), mnS{1}, mS.stepsForAngle(1, -tS(1)), mS.stepsForAngle(2, -tS(2))); %#ok<AGROW>
        end
        axl = cellfun(@(s) ['  ' s], [axisLog, powerLog, tl], 'UniformOutput', false);
        txt = sprintf(['\n==== STED alignment on a bead, line scans  %s ====\nplane A z = %.3f um (%s), ' ...
            'plane B z = %.3f um (%s)\n%s\nfirst xy scan centred at x %.3f, y %.3f um\n%s\n%s\n' ...
            '%d scans (every scan: scans.csv)\ncounters: sted1 %s -> %s, sted2 %s -> %s\nstopped: %s\n'], ...
            datestr(now, 'yyyy-mm-dd HH:MM:SS'), o.zPlanes(1), o.planeMirrors{1}, o.zPlanes(2), ...
            o.planeMirrors{2}, settingsLine, snapC(double(o.centre(1))), snapC(double(o.centre(2))), ...
            strjoin(lines, newline), strjoin(axl, newline), nScansAll, mat2str(start.sted1), ...
            mat2str(PiezoMirrors.get('sted1').getPosition()), mat2str(start.sted2), ...
            mat2str(PiezoMirrors.get('sted2').getPosition()), stopReasonNow());
    end

    function s = stopReasonNow()
        if exist('stopReason', 'var') == 1, s = stopReason; else, s = '(running)'; end
    end

    function writeSummary()
        if isempty(runDir), return; end
        fid = fopen(fullfile(runDir, 'summary.txt'), 'w');
        if fid < 0, return; end
        fprintf(fid, '%s', summaryText());
        fclose(fid);
    end
end

% =====================================================================
function resultsFigure(allPlanes, res, o, runDir, settingsLine)
% the run at a glance (shown at the end; saved as results.png): every
% line's balance and brightness in order, each plane's start and end, the
% mirrors' tilt, and the first / last xy scans
if isempty(allPlanes), return; end
f = figure('Name', 'STED line alignment: results', 'NumberTitle', 'off', 'Color', 'w', ...
    'Visible', ifelse(o.live, 'on', 'off'), 'Position', [30 30 1650 980]);
tl = tiledlayout(f, 3, 4, 'TileSpacing', 'compact', 'Padding', 'compact');
sp = strsplit(settingsLine, '; '); h = ceil(numel(sp) / 2);
title(tl, {sprintf('STED alignment on a bead - %s', res.stopReason), strjoin(sp(1:h), '; '), ...
    strjoin(sp(h + 1:end), '; ')}, 'Interpreter', 'none', 'FontSize', 10);
cP = {[0.2 0.45 0.8], [0.9 0.45 0.15]};
nP = numel(allPlanes);
X = []; B = []; D = []; G = []; Md = [];
isA = cellfun(@(a) isfield(a, 'arec') && ~isempty(a.arec), allPlanes);
iL = find(~isA);            % the line planes (the arrow planes: results_arrow.png)
labAll = cellfun(@(a) sprintf('%s%d%s%s', a.P.axis, a.P.cycle, char('A' + a.P.plane - 1), ifelse(isfield(a.P, 'assess') ...
    && strcmp(a.P.assess, 'arrow'), '*', '')), allPlanes, 'UniformOutput', false);
mids = zeros(1, numel(iL)); ends = zeros(1, numel(iL)); n0 = 0;
for k = 1:numel(iL)
    i = iL(k); a = allPlanes{i}; r = a.rec; n = numel(r.b);
    X = [X; n0 + (1:n)']; B = [B; r.b(:)]; D = [D; r.depth(:)]; G = [G; i * ones(n, 1)]; %#ok<AGROW>
    if isfield(r, 'mode') && numel(r.mode) == n, Md = [Md; r.mode(:)]; else, Md = [Md; zeros(n, 1)]; end %#ok<AGROW>
    mids(k) = n0 + (max(n, 1) + 1) / 2; n0 = n0 + max(n, 1); ends(k) = n0;
end
lab = labAll(iL);
switch o.measure
    case 'auto',  bName = ifelse(o.beadBoth, 'balance (outside; in+out mean once the bead is seen)', ...
                      'balance (outside; bead once seen)');
    case 'core',  bName = 'balance of the bead (inside the shadow)';
    case 'arrow', bName = 'the arrow (bead - middle, um; rings) or the inside balance';
    case 'outer', bName = 'balance of the outside';
    otherwise,    bName = 'balance of the line';
end
mk = @(i) ifelse(allPlanes{i}.P.axis == 'x', 'o', 's');

ax1 = nexttile(tl, 1, [1 3]); hold(ax1, 'on'); grid(ax1, 'on');
for i = 1:nP
    s = G == i; c = cP{allPlanes{i}.P.plane};
    plot(ax1, X(s), B(s), ['-' mk(i)], 'Color', c, 'MarkerFaceColor', c, 'MarkerSize', 4);
end
if strcmp(o.measure, 'arrow'), sb = Md == 3; else, sb = Md == 2; end     % (rings: the arrow's lines / the bead's)
if any(sb), plot(ax1, X(sb), B(sb), 'o', 'Color', [0 0.6 0.3], 'MarkerSize', 9, 'LineWidth', 1.1); end
yline(ax1, 0, '-', 'Color', [0.4 0.4 0.4]);
yline(ax1, o.symTol, ':', 'Color', [0 0.6 0.3]); yline(ax1, -o.symTol, ':', 'Color', [0 0.6 0.3]);
for e = ends(1:end-1), xline(ax1, e + 0.5, '-', 'Color', [0.85 0.85 0.85]); end
set(ax1, 'XTick', mids, 'XTickLabel', lab, 'XTickLabelRotation', 45, 'XLim', [0 max(1, n0) + 1]);
ylabel(ax1, bName);
title(ax1, ['every line in order (blue = plane A, orange = plane B; squares = y, circles = x; green ring = the bead''s ' ...
    'balance, else the outside''s; dotted = very symmetric)'], 'FontWeight', 'normal');

ax2 = nexttile(tl, 5, [1 3]); hold(ax2, 'on'); grid(ax2, 'on');
for i = 1:nP
    s = G == i; c = cP{allPlanes{i}.P.plane};
    plot(ax2, X(s), max(D(s), 1), ['-' mk(i)], 'Color', c, 'MarkerFaceColor', c, 'MarkerSize', 4);
end
for e = ends(1:end-1), xline(ax2, e + 0.5, '-', 'Color', [0.85 0.85 0.85]); end
set(ax2, 'YScale', 'log', 'XTick', mids, 'XTickLabel', lab, 'XTickLabelRotation', 45, 'XLim', [0 max(1, n0) + 1]);
ylabel(ax2, 'shadow depth [kcps]'); title(ax2, 'brightness of every line (only a guard)', 'FontWeight', 'normal');

ax3 = nexttile(tl, 9, [1 2]); hold(ax3, 'on'); grid(ax3, 'on');
for i = 1:nP
    Pi = allPlanes{i}.P; c = cP{Pi.plane};
    if isfield(allPlanes{i}, 'arec') && ~isempty(allPlanes{i}.arec), continue; end     % (the xy arrow planes: results_arrow.png)
    plot(ax3, [i i], [Pi.bStart Pi.bEnd], '-', 'Color', [0.6 0.6 0.6], 'LineWidth', 1.5);
    plot(ax3, i, Pi.bStart, mk(i), 'Color', c, 'MarkerSize', 8, 'LineWidth', 1.2);
    plot(ax3, i, Pi.bEnd, mk(i), 'Color', c, 'MarkerFaceColor', c, 'MarkerSize', 8);
    if Pi.settled, text(ax3, i, Pi.bEnd, '  settled', 'FontSize', 7, 'Rotation', 90, 'Color', [0 0.5 0.2]); end
end
yline(ax3, 0, '-', 'Color', [0.4 0.4 0.4]);
yline(ax3, o.symTol, ':', 'Color', [0 0.6 0.3]); yline(ax3, -o.symTol, ':', 'Color', [0 0.6 0.3]);
set(ax3, 'XTick', 1:nP, 'XTickLabel', labAll, 'XTickLabelRotation', 45, 'XLim', [0.5 nP + 0.5]);
ylabel(ax3, bName); title(ax3, 'each plane: balance at its start (open) and at its end (filled)', 'FontWeight', 'normal');

ax4 = nexttile(tl, 11); hold(ax4, 'on'); grid(ax4, 'on');
mNames = unique(cellfun(@(a) a.P.mirror, allPlanes, 'UniformOutput', false));
T = struct(); for j = 1:numel(mNames), T.(mNames{j}) = zeros(nP + 1, 2); end
for i = 1:nP
    for j = 1:numel(mNames), T.(mNames{j})(i + 1, :) = T.(mNames{j})(i, :); end
    a = allPlanes{i};
    if isfield(a, 'thXY')       % both axes (the arrow moves x and y)
        T.(a.P.mirror)(i + 1, :) = T.(a.P.mirror)(i + 1, :) + a.thXY;
    else
        ax = find('xy' == a.P.axis);
        T.(a.P.mirror)(i + 1, ax) = T.(a.P.mirror)(i + 1, ax) + a.theta;
    end
end
lg = {}; sty = {'-', '--'}; axL = 'xy';
for j = 1:numel(mNames)
    for ax = 1:2
        stairs(ax4, 0:nP, T.(mNames{j})(:, ax), sty{ax}, 'LineWidth', 1.5);
        lg{end + 1} = sprintf('%s %s', mNames{j}, axL(ax)); %#ok<AGROW>
    end
end
legend(ax4, lg, 'Location', 'best', 'FontSize', 7);
set(ax4, 'XTick', 0:nP, 'XTickLabel', [{'start'}, labAll], 'XTickLabelRotation', 45);
ylabel(ax4, 'tilt from the run''s start [\murad]');
bk = fieldnames(res.back); bt = cellfun(@(nm) sprintf('%s %s', nm, mat2str(res.back.(nm))), bk, 'UniformOutput', false);
title(ax4, {'mirror tilt (json calibration)', ['steps to undo: ' strjoin(bt, ', ')]}, 'FontWeight', 'normal', 'FontSize', 8);

% xy scans: the run's first, and the last at each plane
iA = find(cellfun(@(a) a.P.plane == 1 && ~isempty(a.xyStart), allPlanes), 1, 'last');
iB = find(cellfun(@(a) a.P.plane == 2 && ~isempty(a.xyStart), allPlanes), 1, 'last');
xyTile(nexttile(tl, 4), allPlanes{1}.xyStart, sprintf('first xy scan (%s)', labAll{1}));
if ~isempty(iA), xyTile(nexttile(tl, 8), allPlanes{iA}.xyStart, sprintf('plane A, last xy scan (%s)', labAll{iA})); end
if ~isempty(iB), xyTile(nexttile(tl, 12), allPlanes{iB}.xyStart, sprintf('plane B, last xy scan (%s)', labAll{iB})); end

if ~isempty(runDir), print(f, fullfile(runDir, 'results.png'), '-dpng', '-r100'); end
if ~o.live, close(f); end
end

function xyTile(ax, Xs, ttl)
if isempty(Xs), axis(ax, 'off'); return; end
imagesc(ax, Xs.xv, Xs.yv, Xs.img); axis(ax, 'image'); set(ax, 'YDir', 'normal'); hold(ax, 'on');
if all(isfinite(Xs.c))
    plot(ax, Xs.c(1), Xs.c(2), 'm+', 'MarkerSize', 10, 'LineWidth', 1.5);
    t = linspace(0, 2 * pi, 60);
    if isfinite(Xs.r), plot(ax, Xs.c(1) + Xs.r * cos(t), Xs.c(2) + Xs.r * sin(t), 'w:'); end
end
colorbar(ax); title(ax, ttl, 'FontWeight', 'normal', 'Interpreter', 'none');
end

function a = newArec()
% the fine scans of an arrow plane: arrow v [x y] (um, NaN when no bead),
% its length, bead seen, middle c, bead, radius r, surface level bg, depth,
% the bead's prominence, the mirror's tilt th [x y] (urad from the plane's
% start), its counters, kind (0 start, 1 probe, 2 toward (0, 0), 3 to the
% chosen place), the scan's number, and the scans themselves
a = struct('v', zeros(0, 2), 'len', zeros(0, 1), 'seen', false(0, 1), 'c', zeros(0, 2), 'bead', zeros(0, 2), ...
    'r', zeros(0, 1), 'bg', zeros(0, 1), 'depth', zeros(0, 1), 'prom', zeros(0, 1), 'th', zeros(0, 2), ...
    'cnt', zeros(0, 2), 'kind', zeros(0, 1), 'scanNo', zeros(0, 1), 'img', {{}}, 'xv', {{}}, 'yv', {{}});
end

function X = fineAsXY(q, S)
% a fine scan in the form of xyFind's result (the middle and the circle)
X = struct('c', snapC(q.c), 'r', q.r, 'depth', q.depth, 'bg', q.bg, 'noise', q.noise, 'lost', q.lost, ...
    'img', S.img, 'xv', S.xv, 'yv', S.yv, 'cDepth', q.c);
end

function arrowTile(ax, a, j, ttl)
% one fine scan of an arrow plane: the circle, its middle, the bead, the arrow
if isempty(a) || j < 1 || j > numel(a.len), axis(ax, 'off'); return; end
imagesc(ax, a.xv{j}, a.yv{j}, a.img{j}); axis(ax, 'image'); set(ax, 'YDir', 'normal'); hold(ax, 'on');
t = linspace(0, 2 * pi, 80);
plot(ax, a.c(j, 1) + a.r(j) * cos(t), a.c(j, 2) + a.r(j) * sin(t), 'r-', 'LineWidth', 1.3);
plot(ax, a.c(j, 1), a.c(j, 2), 'r+', 'MarkerSize', 10, 'LineWidth', 1.5);
if a.seen(j)
    plot(ax, a.bead(j, 1), a.bead(j, 2), 'kx', 'MarkerSize', 12, 'LineWidth', 2);
    quiver(ax, a.c(j, 1), a.c(j, 2), a.v(j, 1), a.v(j, 2), 0, 'k', 'LineWidth', 1.5, 'MaxHeadSize', 0.6);
    ttl = sprintf('%s: arrow (%+.3f, %+.3f) um, %.3f', ttl, a.v(j, :), a.len(j));
else
    ttl = sprintf('%s: no bead seen', ttl);
end
colorbar(ax); title(ax, ttl, 'FontWeight', 'normal', 'Interpreter', 'none', 'FontSize', 9);
end

function saveArrowPlane(a, file, ttl, tol)
% an arrow plane at a glance: its first and last fine scans and the arrow's path
if isempty(a) || isempty(a.len), return; end
f = figure('Visible', 'off', 'Color', 'w', 'Position', [40 40 1500 480]);
tl = tiledlayout(f, 1, 3, 'TileSpacing', 'compact', 'Padding', 'compact');
title(tl, ttl, 'Interpreter', 'none');
arrowTile(nexttile(tl), a, 1, 'first fine scan');
ax = nexttile(tl); hold(ax, 'on'); grid(ax, 'on'); axis(ax, 'equal');
t = linspace(0, 2 * pi, 80);
plot(ax, tol * cos(t), tol * sin(t), ':', 'Color', [0 0.6 0.3], 'LineWidth', 1.2);
plot(ax, 0, 0, 'k+', 'MarkerSize', 12);
s = a.seen;
plot(ax, a.v(s, 1), a.v(s, 2), '.-', 'Color', [0.2 0.45 0.8], 'MarkerSize', 14);
i1 = find(s, 1); i2 = find(s, 1, 'last');
if ~isempty(i1)
    plot(ax, a.v(i1, 1), a.v(i1, 2), 'd', 'MarkerSize', 9, 'MarkerFaceColor', [0 0.7 0.3], 'MarkerEdgeColor', 'k');
    plot(ax, a.v(i2, 1), a.v(i2, 2), 'o', 'MarkerSize', 11, 'Color', [0.85 0.33 0.1], 'LineWidth', 1.5);
    for j = find(s)'
        text(ax, a.v(j, 1), a.v(j, 2), sprintf('  %d', j), 'FontSize', 8);
    end
end
L = max([0.1; reshape(abs(a.v(s, :)), [], 1)]) * 1.15;
set(ax, 'XLim', [-L L], 'YLim', [-L L]);
xlabel(ax, 'arrow x [\mum]'); ylabel(ax, 'arrow y [\mum]');
title(ax, sprintf('the arrow scan by scan (diamond: start, circle: end; dotted: %.3f um)', tol), 'FontWeight', 'normal');
arrowTile(nexttile(tl), a, numel(a.len), sprintf('last fine scan (%d)', numel(a.len)));
print(f, file, '-dpng', '-r90');
close(f);
end

function arrowResultsFigure(allPlanes, res, o, runDir, settingsLine)
% the arrow planes at a glance (results_arrow.png): every fine scan's arrow
% length and surface level, the arrow's path at each plane, the mirrors'
% tilt, the last fine scan at each plane
isA = cellfun(@(a) isfield(a, 'arec') && ~isempty(a.arec), allPlanes);
if ~any(isA), return; end
f = figure('Name', 'STED alignment by the arrow: results', 'NumberTitle', 'off', 'Color', 'w', ...
    'Visible', ifelse(o.live, 'on', 'off'), 'Position', [40 40 1650 900]);
tl = tiledlayout(f, 2, 4, 'TileSpacing', 'compact', 'Padding', 'compact');
sp = strsplit(settingsLine, '; '); h = ceil(numel(sp) / 3);
title(tl, {sprintf('STED alignment on a bead (the arrow) - %s', res.stopReason), strjoin(sp(1:h), '; '), ...
    strjoin(sp(h + 1:min(end, 2 * h)), '; '), strjoin(sp(2 * h + 1:end), '; ')}, 'Interpreter', 'none', 'FontSize', 9);
cP = {[0.2 0.45 0.8], [0.9 0.45 0.15]};
idx = find(isA);
ax1 = nexttile(tl, 1, [1 2]); hold(ax1, 'on'); grid(ax1, 'on');
ax2 = nexttile(tl, 5, [1 2]); hold(ax2, 'on'); grid(ax2, 'on');
n0 = 0; mids = []; lab = {};
for i = idx
    a = allPlanes{i}.arec; P = allPlanes{i}.P; n = numel(a.len);
    if n == 0, continue; end
    x = n0 + (1:n)'; c = cP{P.plane};
    plot(ax1, x, a.len, '-o', 'Color', c, 'MarkerFaceColor', c, 'MarkerSize', 4);
    plot(ax2, x, a.bg, '-o', 'Color', c, 'MarkerFaceColor', c, 'MarkerSize', 4);
    mids(end + 1) = n0 + (n + 1) / 2; lab{end + 1} = sprintf('%d%s', P.cycle, char('A' + P.plane - 1)); %#ok<AGROW>
    n0 = n0 + n;
    xline(ax1, n0 + 0.5, '-', 'Color', [0.85 0.85 0.85]); xline(ax2, n0 + 0.5, '-', 'Color', [0.85 0.85 0.85]);
end
yline(ax1, o.arrowTol, ':', 'very close', 'Color', [0 0.6 0.3]);
set([ax1 ax2], 'XTick', mids, 'XTickLabel', lab, 'XLim', [0 max(1, n0) + 1]);
ylabel(ax1, 'arrow length [\mum]'); ylabel(ax2, 'surface level [kcps]');
title(ax1, 'every fine scan in order (blue = plane A, orange = plane B; label = cycle and plane)', 'FontWeight', 'normal');
title(ax2, 'brightness of every fine scan (only a guard)', 'FontWeight', 'normal');
t = linspace(0, 2 * pi, 80);
for pl = 1:2
    ax = nexttile(tl, 2 + pl); hold(ax, 'on'); grid(ax, 'on'); axis(ax, 'equal');
    plot(ax, o.arrowTol * cos(t), o.arrowTol * sin(t), ':', 'Color', [0 0.6 0.3], 'LineWidth', 1.2);
    plot(ax, 0, 0, 'k+', 'MarkerSize', 12);
    L = 0.1;
    for i = idx
        if allPlanes{i}.P.plane ~= pl, continue; end
        a = allPlanes{i}.arec; s = a.seen;
        if ~any(s), continue; end
        plot(ax, a.v(s, 1), a.v(s, 2), '.-', 'Color', cP{pl}, 'MarkerSize', 12);
        j1 = find(s, 1); j2 = find(s, 1, 'last');
        plot(ax, a.v(j1, 1), a.v(j1, 2), 'd', 'MarkerSize', 8, 'MarkerFaceColor', [0 0.7 0.3], 'MarkerEdgeColor', 'k');
        plot(ax, a.v(j2, 1), a.v(j2, 2), 'o', 'MarkerSize', 10, 'Color', 'k', 'LineWidth', 1.3);
        text(ax, a.v(j2, 1), a.v(j2, 2), sprintf('  %d', allPlanes{i}.P.cycle), 'FontSize', 8);
        L = max(L, max(abs(a.v(s, :)), [], 'all'));
    end
    set(ax, 'XLim', [-1 1] * L * 1.15, 'YLim', [-1 1] * L * 1.15);
    xlabel(ax, 'arrow x [\mum]'); ylabel(ax, 'arrow y [\mum]');
    title(ax, sprintf('plane %s: the arrow (diamond: a visit''s start, circle: its end + cycle)', char('A' + pl - 1)), ...
        'FontWeight', 'normal', 'FontSize', 9);
    jL = idx(find(cellfun(@(a) a.P.plane == pl, allPlanes(idx)), 1, 'last'));
    if ~isempty(jL)
        a = allPlanes{jL}.arec;
        arrowTile(nexttile(tl, 6 + pl), a, numel(a.len), sprintf('plane %s, last fine scan', char('A' + pl - 1)));
    end
end
if ~isempty(runDir), print(f, fullfile(runDir, 'results_arrow.png'), '-dpng', '-r100'); end
if ~o.live, close(f); end
end

function X = findCircle(img, xv, yv, hint)
% the middle of the bead's shadow in an xy scan and its circle (the radius
% where the shadow is half as deep as in the middle)
img = double(img); xv = double(xv(:)'); yv = double(yv(:)');
[Xg, Yg] = meshgrid(xv, yv);
b = 2;
border = [reshape(img(1:b, :), [], 1); reshape(img(end-b+1:end, :), [], 1); ...
    reshape(img(:, 1:b), [], 1); reshape(img(:, end-b+1:end), [], 1)];
bg = median(border);
noise = max(1.4826 * median(abs(border - bg)), eps);
D = bg - img;                                   % shadow depth
Ds = conv2(D, ones(3) / 9, 'same');
inner = false(size(img)); inner(b + 1:end - b, b + 1:end - b) = true;
w = inner & hypot(Xg - hint(1), Yg - hint(2)) <= 1.5;
if ~any(w(:)), w = inner; end
t = Ds; t(~w) = -inf;
[dmax, k] = max(t(:));
X = struct('c', [NaN NaN], 'r', NaN, 'depth', dmax, 'bg', bg, 'noise', noise, 'lost', true, ...
    'img', img, 'xv', xv, 'yv', yv);
if ~(dmax >= 8 * noise), return; end
c = [Xg(k) Yg(k)];
Dp = D; Dp(Dp < 2 * noise) = 0;
for it = 1:3
    s = hypot(Xg - c(1), Yg - c(2)) <= 0.9;
    if sum(Dp(s)) <= 0, break; end
    c = [sum(Xg(s) .* Dp(s)) sum(Yg(s) .* Dp(s))] / sum(Dp(s));
end
r = hypot(Xg - c(1), Yg - c(2));
D0 = mean(D(r <= 0.2));
if ~isfinite(D0), D0 = dmax; end
edges = 0:0.1:max(r(:));
rm = NaN(1, numel(edges) - 1);
for e = 1:numel(edges) - 1
    s = r >= edges(e) & r < edges(e + 1);
    if any(s(:)), rm(e) = mean(D(s)); end
end
rc = edges(1:end-1) + 0.05;
i = find(rm < D0 / 2, 1);
rHalf = NaN;
if ~isempty(i) && i > 1 && isfinite(rm(i - 1))
    rHalf = rc(i - 1) + (D0 / 2 - rm(i - 1)) / (rm(i) - rm(i - 1)) * (rc(i) - rc(i - 1));
elseif ~isempty(i)
    rHalf = rc(i);
end
X.c = c; X.r = rHalf; X.depth = D0; X.lost = false;
if ~isfinite(X.r), X.r = 0.6; end
end

function [ok, nDone, nTotal] = scanComplete(img)
% an xy scan is complete when no line has an empty, zero or absurd pixel
% (the lab scanner gives up or loses count part way)
img = double(img(:, :, 1));
badPix = ~isfinite(img) | img <= 0;
pos = img(~badPix);
if ~isempty(pos), badPix = badPix | img > 20 * median(pos); end
if size(img, 1) <= size(img, 2), bad = any(badPix, 2); else, bad = any(badPix, 1)'; end
nTotal = numel(bad); nDone = nnz(~bad); ok = ~any(bad);
end

function saveLines(rec, cnt0, file, ttl, sides)
% every line of a plane, folded at the shadow's centre (one tile per line)
n = numel(rec.p);
if n == 0, return; end
nc = min(n, 6);
f = figure('Visible', 'off', 'Color', 'w', 'Position', [0 0 1600 max(400, 260 * ceil(n / nc))]);
cleanup = onCleanup(@() close(f));
t = tiledlayout(f, ceil(n / nc), nc, 'TileSpacing', 'compact', 'Padding', 'compact');
title(t, ttl, 'Interpreter', 'none');
for k = 1:n
    ax = nexttile(t); hold(ax, 'on');
    pos = rec.pos{k}; p = rec.p{k};
    plot(ax, pos, p, '-', 'Color', [0.2 0.45 0.8], 'LineWidth', 1.2);
    cF = rec.xc(k);
    if isfield(rec, 'core') && size(rec.core, 1) >= k && all(isfinite(rec.core(k, :)))
        cF = mean(rec.core(k, :));                           % the bead's part: folded at the middle of the shadow
        xline(ax, rec.core(k, 1), '-', 'Color', [0 0.6 0.3]); xline(ax, rec.core(k, 2), '-', 'Color', [0 0.6 0.3]);
    end
    if isfinite(cF)
        plot(ax, 2 * cF - pos, p, '--', 'Color', [0.85 0.33 0.1], 'LineWidth', 1);
        xline(ax, cF, ':', 'Color', [0.4 0.4 0.4]);
    end
    xlim(ax, [min(pos) max(pos)]);
    title(ax, sprintf('scan %d, %s, %+d steps: b %+.3f', rec.scanNo(k), passName(rec.kind(k)), rec.cnt(k) - cnt0, ...
        rec.b(k)), 'FontSize', 8, 'FontWeight', 'normal', 'Interpreter', 'none');
    set(ax, 'FontSize', 7);
end
annotation(f, 'textbox', [0 0 1 0.03], 'String', sprintf(['blue: the line; orange dashed: mirrored at the shadow''s ' ...
    'centre; b > 0 = the %s half brighter'], sides{1}), 'EdgeColor', 'none', 'FontSize', 9);
print(f, file, '-dpng', '-r80');
end

function s = modeName(md)
% the balance a line used: 3 the arrow (the bead - the middle, um), 2 the bead
% (inside the shadow), 1 the outside
% (walls, rim), 0 the whole line
nm = {'Line', 'Outside', 'Bead', 'Arrow'};
s = nm{max(0, min(3, md)) + 1};
end

function e = cross(n1, n2, b1, b2, level)
% where the balance passes level between two lines (linear)
if b2 == b1, e = (n1 + n2) / 2; return; end
t = (level - b1) / (b2 - b1);
t = max(0, min(1, t));
e = n1 + t * (n2 - n1);
end

function s = edgeWords(okE)
if all(okE), s = 'both edges reached';
elseif ~any(okE), s = 'no edge reached';
elseif okE(1), s = 'the second edge not reached';
else, s = 'the first edge not reached'; end
end

function q = lostLine()
q = struct('xc', NaN, 'balance', NaN, 'A', NaN, 'depth', NaN, 'bg', NaN, 'noise', NaN, 'lost', true, ...
    'fold', zeros(3, 0), 'xMin', NaN);
end

function s = passName(pass)
nm = {'start', 'pass+', 'pass-', 'to-mid'};
s = nm{min(pass, 3) + 1};
end

function c = snapC(c)
c = round(c / 0.01) * 0.01;                 % scan centres on a 10 nm grid
end

function v = ifelse(c, a, b)
if c, v = a; else, v = b; end
end

function o = defaults(opts)
o = struct('zPlanes', [], 'axes', 'yx', 'axis', '', 'doneFrac', 0.05, 'maxCycles', 5, 'maxPasses', 3, ...
    'planeMirrors', {{'sted2', 'sted1'}}, 'centre', [], ...
    'xyWindow', 4.4, 'xyPoints', 23, 'lineHalf', [], 'lineStep', 0.05, 'pixelTime', 0.005, 'fastScan', false, ...
    'method', 'approach', 'measure', 'auto', 'noiseB', [], 'probeB', [], 'maxSwitch', 4, 'yesSkip', 2, ...
    'autoSave', [], 'step', 20, 'minStep', 5, 'maxStep', 80, 'maxTravel', 600, 'edge', [], 'tolB', [], 'symTol', [], ...
    'maxGuide', 8, 'maxLines', 40, 'dimFrac', 0.3, 'followAt', 0.3, 'maxJump', 0.4, 'maxShift', 1.2, 'scanRetries', 2, ...
    'xyAfter', false, 'ask', true, 'answerFcn', [], 'symAnswerFcn', [], 'settle_s', 0.2, 'live', true, 'liveView', [], 'outDir', 'C:\lab\piezoMirrorCalibration', ...
    'json', PiezoMirrorGui.DEFAULT_JSON, 'stageName', '', 'scanFcn', [], ...
    'assess', 'line', 'fineWindow', 2.4, 'finePoints', 25, 'finePixelTime', 0.02, 'arrowTol', 0.05, 'arrowProbe', 40, ...
    'arrowMaxProbe', 160, 'arrowMinResp', 0.06, 'arrowMaxStep', 120, 'arrowMaxScans', 12, 'arrowGain', 0.8, ...
    'dimFloor', 0.5, 'middle', 'edge', ...
    'knownDir', [], 'fixedMiddle', true, 'beadBoth', true);
fn = fieldnames(opts);
for k = 1:numel(fn)
    if ~isfield(o, fn{k}), error('alignStedLine:opts', 'Unknown option "%s".', fn{k}); end
    o.(fn{k}) = opts.(fn{k});
end
if numel(o.zPlanes) ~= 2, error('alignStedLine:opts', 'zPlanes = [zA zB] (um, the two z planes).'); end
if ~isempty(o.axis), o.axes = o.axis; end                % (the old option: one axis)
o.axes = lower(char(o.axes));
if isempty(o.axes) || ~all(ismember(o.axes, 'xy')) || numel(unique(o.axes)) ~= numel(o.axes)
    error('alignStedLine:opts', 'axes: ''yx'' (default), ''xy'', ''y'' or ''x''.');
end
if ~iscell(o.planeMirrors) || numel(o.planeMirrors) ~= 2
    error('alignStedLine:opts', 'planeMirrors = {mirror for plane A, mirror for plane B}.');
end
o.method = lower(char(o.method)); o.measure = lower(char(o.measure));
if ~any(strcmp(o.method, {'approach', 'edges'})), error('alignStedLine:opts', 'method: ''approach'' or ''edges''.'); end
if ~any(strcmp(o.measure, {'auto', 'core', 'outer', 'all', 'arrow'}))
    error('alignStedLine:opts', ['measure: ''auto'' (outside, then the bead once seen), ''core'' (bead), ''outer'', ' ...
        '''all'' or ''arrow'' (the bead - the middle on the line; the inside balance where the bead is not seen).']);
end
o.middle = lower(char(o.middle));
if ~any(strcmp(o.middle, {'edge', 'depth'}))
    error('alignStedLine:opts', 'middle: ''edge'' (a circle fitted to the shadow''s edge) or ''depth'' (before 3 Dec 2026).');
end
o.assess = lower(char(o.assess));
if strcmp(o.assess, 'auto'), o.assess = 'arrow'; end      % (the arrow falls back to the inside balance by itself)
if ~any(strcmp(o.assess, {'line', 'arrow', 'arrowxy'}))
    error('alignStedLine:opts', ['assess: ''line'' (line symmetry), ''arrow'' (on the lines: the bead - the middle, ' ...
        'one axis at a time) or ''arrowxy'' (fine xy scans, both axes at once).']);
end
if strcmp(o.measure, 'arrow'), o.assess = 'arrow'; end
if strcmp(o.assess, 'arrow')
    o.measure = 'arrow'; o.method = 'approach';            % (the arrow on the lines: the approach)
end
if isempty(o.knownDir)
    % (from the runs of 2-3 Dec 2026: a + step moved the bead toward - on
    % every axis; with the middle fixed per xy scan sted1 y goes the other
    % way - + steps carry the shadow and the bead up off that middle, the
    % 12:09 plane B lines: arrow +0.25 -> +0.41 um over +205 urad)
    if o.fixedMiddle, o.knownDir = struct('sted1', [1 -1], 'sted2', [1 1]);
    else, o.knownDir = struct('sted1', [1 1], 'sted2', [1 1]); end
end
if ~isstruct(o.knownDir) || ~all(isfield(o.knownDir, {'sted1', 'sted2'})) || numel(o.knownDir.sted1) ~= 2 || ...
        numel(o.knownDir.sted2) ~= 2
    error('alignStedLine:opts', 'knownDir = struct(''sted1'', [x y], ''sted2'', [x y]) with +1, -1 or 0 (not known).');
end
% balance levels: the bead's and the outside's balance span about -0.5..+0.5
% (noise ~0.01, 2 Dec 2026); the whole line's about -0.1..+0.1 (noise ~0.003)
if ~strcmp(o.measure, 'all'), lev = [0.3 0.015 0.02 0.01 0.04]; else, lev = [0.1 0.004 0.005 0.003 0.012]; end
nm = {'edge', 'tolB', 'symTol', 'noiseB', 'probeB'};
for k = 1:numel(nm)
    if isempty(o.(nm{k})), o.(nm{k}) = lev(k); end
end
% the arrow on the lines (um): its position jumps ~0.03 um from line to line
% (one 0.05 um point), so its levels are its own
o.arrowLev = struct('edge', 0.5, 'tolB', 0.03, 'symTol', o.arrowTol, 'noiseB', 0.03, 'probeB', o.arrowMinResp);
end
