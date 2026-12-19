function ok = testCentreStedBead(seed)
% testCentreStedBead - offline test of centreStedBead with dummy mirrors and
% a model bead: a dark shadow (half depth at 0.6 um) on the surface with
% the bead a bright spot inside, at middle + arrow. The arrow at each plane
% follows both mirrors (the plane's own mirror strongly, the other one
% coupled), in the true directions trueDir (+1: + steps move the arrow
% down), umPerUrad gT, the image turned rot from the mirror axes.
% Run with figures hidden:  set(0,'DefaultFigureVisible','off'); testCentreStedBead

if nargin < 1 || isempty(seed), seed = 7; end
rng(seed);
nPass = 0; nFail = 0;
PiezoMirrors.close();
cleanup = onCleanup(@() PiezoMirrors.close());
cfg.positionFile = '';
cfg.controllers = {struct('nickname', 'sted', 'serial', 'simSted', 'dummy', true, 'stepRate', 4000)};
cfg.mirrors = { ...
    struct('name', 'sted1', 'group', 'sted', 'controller', 'sted', 'channels', [1 2], 'maxSingleMove', 2000, ...
        'uradPerStep', [0.55 0.45; 0.55 0.45]), ...
    struct('name', 'sted2', 'group', 'sted', 'controller', 'sted', 'channels', [3 4], 'maxSingleMove', 2000, ...
        'uradPerStep', [0.71 0.5; 0.71 0.5])};
PiezoMirrors.init(cfg);
m1 = PiezoMirrors.get('sted1'); m2 = PiezoMirrors.get('sted2');
zPlanes = [4958.4 4961.0];
bead0 = [-1.60 12.72];

M = struct();      % the model (set by reset)
moves = [];        % every mirror move seen by the model ([dx dy] steps)
th = struct('sted1', [0 0], 'sted2', [0 0]); last = struct('sted1', [0 0], 'sted2', [0 0]);
common = struct('zPlanes', zPlanes, 'centre', bead0 + [0.2 -0.15], 'scanFcn', @fakeScan, 'settle_s', 0, ...
    'outDir', '', 'live', false);

% ---------------- 1. misaligned at both planes: to the middle ----------------
reset(struct());
r = centreStedBead(common);
[aA, aB] = truth();
check(r.aligned && norm(aA) <= 0.07 && norm(aB) <= 0.07, sprintf(['normal: "%s"; true arrows A %.3f, B %.3f um; ' ...
    '%d visits, %d scans'], r.stopReason, norm(aA), norm(aB), numel(r.planes), r.nScans));
check(any([r.planes.moves] > 0), sprintf('the mirrors moved (sted1 undo %s, sted2 undo %s)', ...
    mat2str(r.undo.sted1), mat2str(r.undo.sted2)));

% ---------------- 2. one direction wrong (sted1 y): flipped, still aligned ----------------
reset(struct('dir1', [1 -1]));
o2 = common; o2.maxRounds = 6;
r = centreStedBead(o2);
[aA, aB] = truth();
check(r.aligned && norm(aA) <= 0.07 && norm(aB) <= 0.07 && r.knownDir.sted1(2) == -1, sprintf(['wrong direction ' ...
    'sted1 y: flipped to %+d; "%s"; true arrows A %.3f, B %.3f'], r.knownDir.sted1(2), r.stopReason, norm(aA), norm(aB)));

% ---------------- 3. the image turned 20 deg, umPerUrad 2x off ----------------
reset(struct('rot', 0.35, 'g', 0.002));
o3 = common; o3.maxRounds = 6;
r = centreStedBead(o3);
[aA, aB] = truth();
check(r.aligned && norm(aA) <= 0.07 && norm(aB) <= 0.07, sprintf('turned 20 deg, gain 2x: "%s"; true arrows A %.3f, B %.3f', ...
    r.stopReason, norm(aA), norm(aB)));

% ---------------- 4. the surface dims as the mirror moves: halt, too dark ----------------
reset(struct('dimW', 120));
r = centreStedBead(common);
cntA = m2.getPosition(); cntB = m1.getPosition();
check(r.tooDark && contains(r.stopReason, 'increase the laser power') && ~r.aligned, sprintf(['the bead and the ' ...
    'surface dim: tooDark %d, "%s"'], r.tooDark, r.stopReason));
check(isequal(cntA, m2.getPosition()) && isequal(cntB, m1.getPosition()), 'after the halt the mirrors stay where they are');

% ---------------- 4b. only the surface dims (the bead stays bright): no halt ----------------
reset(struct('surfW', 100));
r = centreStedBead(common);
[aA, aB] = truth();
check(~r.tooDark && r.aligned && norm(aA) <= 0.07 && norm(aB) <= 0.07, sprintf(['the surface dims, the bead does not: ' ...
    'tooDark %d, "%s"; true arrows A %.3f, B %.3f'], r.tooDark, r.stopReason, norm(aA), norm(aB)));

% ---------------- 5. the bead fades (the surface does not): halt, too dark ----------------
reset(struct('beadW', 120));
r = centreStedBead(common);
check(r.tooDark && contains(r.stopReason, 'bead is not seen'), sprintf('the bead fades: tooDark %d, "%s"', r.tooDark, r.stopReason));

% ---------------- 6. already in the middle: aligned, no move ----------------
reset(struct('A0', [0.01 -0.01; -0.01 0.015]));
r = centreStedBead(common);
check(r.aligned && all([r.planes.moves] == 0) && numel(r.planes) == 2, sprintf('already in the middle: "%s", moves %s', ...
    r.stopReason, mat2str([r.planes.moves])));

% ---------------- 7. the moves: at least minStep, at most maxStep ----------------
reset(struct('A0', [0.40 -0.30; -0.30 0.35]));
o7 = common; o7.maxRounds = 1;
moves = [];
r = centreStedBead(o7);
mv = moves;
check(~isempty(mv) && all(abs(mv(mv ~= 0)) >= 30) && all(abs(mv(:)) <= 160), sprintf(['step sizes %d..%d ' ...
    '(minStep 30, maxStep 160; %d moves; "%s")'], min(abs(mv(mv ~= 0))), max(abs(mv(:))), size(mv, 1), r.stopReason));

% ---------------- 8. saved files ----------------
reset(struct());
o8 = common; o8.outDir = tempname; mkdir(o8.outDir); o8.live = true;
r = centreStedBead(o8);
fs = {'summary.txt', 'scans.csv', 'result.mat', 'centre.png'};
have = cellfun(@(f) isfile(fullfile(r.outDir, f)), fs);
check(all(have), sprintf('saved: %s', strjoin(fs(have), ', ')));
close all

% ---------------- 9. options ----------------
try, centreStedBead(struct('zPlanes', zPlanes, 'scanFcn', @fakeScan, 'live', false)); e9 = '';
catch e, e9 = e.identifier; end
check(strcmp(e9, 'centreStedBead:opts'), 'no centre: an error');

fprintf('\ntestCentreStedBead: %d passed, %d failed\n', nPass, nFail);
ok = nFail == 0;

% =====================================================================
    function reset(s)
        M = struct('A0', [0.30 -0.22; -0.18 0.28], 'dir1', [1 1], 'dir2', [1 1], 'g', 0.0013, 'couple', 0.3, ...
            'rot', 0, 'bg', 2000, 'depth', 0.93, 'spot', 0.25, 'dimW', inf, 'beadW', inf, 'surfW', inf, 'shift', 0.3);
        fn = fieldnames(s);
        for k = 1:numel(fn), M.(fn{k}) = s.(fn{k}); end
        m1.moveTo([0 0]); m2.moveTo([0 0]);
        th = struct('sted1', [0 0], 'sted2', [0 0]); last = struct('sted1', [0 0], 'sted2', [0 0]);
    end

    function track()
        % the mirrors' tilt from their counters (json calibration, as moved)
        for mn = {'sted1', 'sted2'}
            mm = PiezoMirrors.get(mn{1}); p = mm.getPosition(); d = p - last.(mn{1});
            for k = 1:2
                if d(k) ~= 0, th.(mn{1})(k) = th.(mn{1})(k) + mm.angleForSteps(k, d(k)); end
            end
            if any(d ~= 0), moves(end + 1, :) = d; end
            last.(mn{1}) = p;
        end
    end

    function [aA, aB] = truth()
        track();
        aA = arrowAt(1); aB = arrowAt(2);
    end

    function a = arrowAt(plane)
        % plane A: sted2 strongly, sted1 coupled; plane B the other way round
        if plane == 1, tMain = th.sted2 .* M.dir2; tOther = th.sted1 .* M.dir1;
        else, tMain = th.sted1 .* M.dir1; tOther = th.sted2 .* M.dir2; end
        v = M.A0(plane, :) - M.g * (tMain + M.couple * tOther);
        R = [cos(M.rot) -sin(M.rot); sin(M.rot) cos(M.rot)];
        a = (R * v')';
    end

    function S = fakeScan(c, z, oo)
        track();
        plane = 1 + (abs(z - zPlanes(2)) < abs(z - zPlanes(1)));
        a = arrowAt(plane);
        if plane == 1, tm = th.sted2; else, tm = th.sted1; end
        mid = bead0 + M.shift * M.g * tm;                    % (the shadow moves a little with the mirror)
        dim = exp(-(norm(tm) / M.dimW)^2);
        fade = exp(-(norm(tm) / M.beadW)^2);
        n = oo.points(1); hw = oo.window(1) / 2;
        xv = c(1) + linspace(-hw, hw, n); yv = c(2) + linspace(-hw, hw, oo.points(2));
        [X, Y] = meshgrid(xv, yv);
        r2 = (X - mid(1)).^2 + (Y - mid(2)).^2;
        sDim = 0.4 + 0.6 * exp(-(norm(tm) / M.surfW)^2);    % (the surface only, not the bead; down to 40%)
        I = M.bg * dim * sDim * (1 - M.depth * exp(-log(2) * (r2 / 0.36).^2) + 0.08 * exp(-(sqrt(r2) - 1.2).^2 / 0.05));
        b = mid + a;
        I = I + M.spot * M.bg * dim * fade * exp(-((X - b(1)).^2 + (Y - b(2)).^2) / (2 * 0.1^2));
        I = I + randn(size(I)) .* sqrt(max(I, 1)) * 0.8;
        S = struct('img', max(I, 1), 'xv', xv, 'yv', yv);
    end

    function check(cond, msg)
        if cond, nPass = nPass + 1; fprintf('  ok    %s\n', msg);
        else, nFail = nFail + 1; fprintf('  FAIL  %s\n', msg); end
    end
end
