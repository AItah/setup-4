function ok = testWalkMaxCounts(seed)
% testWalkMaxCounts - offline test of walkMaxCounts with dummy mirrors and a
% model gold bead (no hardware).
%
%   ok = testWalkMaxCounts();
%
% Model, per axis a: the far mirror's effective steps F(a) and the near
% mirror's N(a) (- steps can count less than + steps: mNeg). The bead sits at
% b0 + rF.*F + rN.*N (um); the beam's offset at the back aperture is
% u = cF*F - cN*N, and the counts at the bead are K0 x prod over the axes of
% (0.25 + 0.75 exp(-(u - uBest)^2 / (2 0.35^2))), times a Gaussian of the
% distance between the reading point and the bead (0.2 um). A walk step
% (far n, near -n) changes u by 0.1 per 50 steps; uBest = [-0.35 +0.45].
% Line scans: the bead on a background, 1.5% noise.

if nargin < 1 || isempty(seed), seed = 1216; end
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

M = []; F = [0 0]; N = [0 0]; lastF = [0 0]; lastN = [0 0]; startC = struct(); maxTrav = 0;
A = struct(); asked = {};
pt0 = [3323.50 732.90 4903.70];
common = struct('point', pt0, 'scanFcn', @fakeLine, 'readFcn', @fakeRead, 'lasers', struct('green', true, 'sted', false), ...
    'answerFcn', @answer, 'settle_s', 0, 'outDir', '', 'live', false);

% ---------------- 1. green on: walks to the top; files ----------------
setup('green', struct());
setAnswers(struct('start', 'go'));
o1 = common; o1.live = true; o1.outDir = tmp;
set(groot, 'DefaultFigureVisible', 'off');
res = walkMaxCounts(o1);
u = uNow();
check(res.ok, sprintf('green: %s', res.stopReason));
check(strcmp(res.laser, 'green') && isequal(res.mirrors, {'green1', 'green2'}), 'the green laser: green1 walks, green2 brings back');
check(all(abs(u - M.uBest) < 0.12), sprintf('the beam offset u = [%+.2f %+.2f] -> best [%+.2f %+.2f]', u, M.uBest));
check(res.kEnd > 2.0 * res.kStart, sprintf('counts %.0f -> %.0f kcps (x%.2f; the top is x%.2f)', res.kStart, res.kEnd, ...
    res.kEnd / res.kStart, M.K0 / res.kStart));
bp = beadPos();
check(norm(bp - M.b0) < 0.15, sprintf('the bead stayed: %.3f um from its start (near mirror steered back)', norm(bp - M.b0)));
check(isequal(cnt('sted1'), [0 0]) && isequal(cnt('sted2'), [0 0]), 'the STED mirrors did not move');
check(maxTrav <= 400, sprintf('never more than 400 steps from the start: at most %d', maxTrav));
check(sum(strcmp(asked, 'start')) == 1, 'asked Go / Stop once before the first move');
f = {'reads.csv', 'summary.txt', 'run.mat', 'window.png'};
have = cellfun(@(x) isfile(fullfile(res.outDir, x)), f);
check(all(have), sprintf('saved: %s', strjoin(f(have), ', ')));
s = fileread(fullfile(res.outDir, 'summary.txt'));
check(contains(s, 'PiezoMirrors.get(''green1'').moveBy') && contains(s, 'PiezoMirrors.get(''green2'').moveBy') && ...
    ~contains(s, 'sted1'), 'the summary has the undo commands (green only)');
close all force

% ---------------- 2. which laser ----------------
setup('green', struct());
o2 = common; o2.lasers = struct('green', true, 'sted', true);
check(strcmp(threw(o2), 'walkMaxCounts:laser') && isequal(cnt('green1'), [0 0]), 'both lasers on: refused, nothing moved');
o2.lasers = struct('green', false, 'sted', false);
check(strcmp(threw(o2), 'walkMaxCounts:laser'), 'no laser on: refused');
o2 = common; o2.laser = 'green'; o2.farMirror = 'sted2';
check(strcmp(threw(o2), 'walkMaxCounts:group'), 'green laser with a STED mirror: refused');

% ---------------- 3. STED on, no directions given (learned) ----------------
setup('sted', struct('sF', [1 -1], 'sN', [1 -1]));
setAnswers(struct('start', 'go'));
o3 = common; o3.lasers = struct('green', false, 'sted', true);
res = walkMaxCounts(o3);
u = uNow();
check(res.ok && strcmp(res.laser, 'sted') && isequal(res.mirrors, {'sted2', 'sted1'}), ...
    sprintf('STED: sted2 walks, sted1 brings back: %s', res.stopReason));
check(all(abs(u - M.uBest) < 0.12) && norm(beadPos() - M.b0) < 0.15, sprintf(['STED: u = [%+.2f %+.2f], bead ' ...
    '%.3f um from its start'], u, norm(beadPos() - M.b0)));
check(isequal(cnt('green1'), [0 0]) && isequal(cnt('green2'), [0 0]), 'STED: the green mirrors did not move');

% ---------------- 4. weak - steps on the near mirror, and a wrong direction given ----------------
setup('green', struct('mNegN', [1 0.5]));
setAnswers(struct('start', 'go', 'limit', 'more'));
o4 = common; o4.beadDir = struct('green2', [-1 -1]);     % (y given wrong: the model's green2 y + is +y)
res = walkMaxCounts(o4);
u = uNow();
check(res.ok && all(abs(u - M.uBest) < 0.15), sprintf('weak - steps (0.5x) and a wrong y direction: %s, u = [%+.2f %+.2f]', ...
    res.stopReason, u));
check(norm(beadPos() - M.b0) < 0.1, sprintf('... the bead still came back: %.3f um from its start', norm(beadPos() - M.b0)));
check(res.rate(2, 1) > 0 && res.rate(2, 2) > 0 && res.rate(2, 2) < 0.85 * res.rate(2, 1), sprintf(['... learned: y + %.4f, ' ...
    '- %.4f um per step (model 0.0010 / 0.0005)'], res.rate(2, 1), res.rate(2, 2)));
check(any(strcmp(asked, 'limit')) && maxTrav <= 400 + 100 * sum(strcmp(asked, 'limit')), sprintf(['... the near mirror ' ...
    'reached 400: asked %d time(s), allowed 100 more each; at most %d steps from the start'], sum(strcmp(asked, 'limit')), maxTrav));

% the same, weaker (0.3x): the near mirror can't bring it back within 400 -> "Back to the best"
setup('green', struct('mNegN', [1 0.3]));
setAnswers(struct('start', 'go', 'limit', 'best'));
res = walkMaxCounts(o4);
check(sum(strcmp(asked, 'limit')) == 1 && contains(res.stopReason, 'near mirror') && maxTrav <= 400, sprintf(['weak - ' ...
    'steps (0.3x): asked once at the near mirror''s limit, went back to the best: %s; at most %d steps'], res.stopReason, ...
    maxTrav));
check(res.kEnd >= 0.9 * res.kBest && norm(beadPos() - M.b0) < 0.25, sprintf(['... back at the best: %.0f kcps (best %.0f), ' ...
    'bead %.3f um from its start'], res.kEnd, res.kBest, norm(beadPos() - M.b0)));

% ---------------- 5. the travel limit ----------------
setup('green', struct());
setAnswers(struct('start', 'go', 'limit', 'stay'));
o5 = common; o5.maxTravel = 100;
res = walkMaxCounts(o5);
check(any(strcmp(asked, 'limit')) && contains(res.stopReason, 'travel limit'), sprintf('limit 100: asked, %s', res.stopReason));
check(maxTrav <= 100, sprintf('never more than 100 steps from the start: at most %d', maxTrav));

% ---------------- 6. Stop at the start ----------------
setup('green', struct());
setAnswers(struct('start', 'stop'));
res = walkMaxCounts(common);
check(contains(res.stopReason, 'at the start') && isequal(cnt('green1'), [0 0]) && isequal(cnt('green2'), [0 0]), ...
    sprintf('Stop at the start: %s; nothing moved', res.stopReason));

% ---------------- 7. above the detector's range: asked once ----------------
setup('green', struct('K0', 6000));
setAnswers(struct('start', 'go', 'sat', 'continue'));
res = walkMaxCounts(common);
check(sum(strcmp(asked, 'sat')) == 1 && res.ok, sprintf('counts above 2000 kcps: asked once, then %s', res.stopReason));

fprintf('\ntestWalkMaxCounts: %d passed, %d failed\n', nPass, nFail);
ok = nFail == 0;

% =====================================================================
    function setup(laser, ov)
        PiezoMirrors.close();
        PiezoMirrors.init(cfgBoth);
        M = struct('laser', laser, 'far', ifelseT(strcmp(laser, 'green'), 'green1', 'sted2'), ...
            'near', ifelseT(strcmp(laser, 'green'), 'green2', 'sted1'), 'b0', pt0(1:2), ...
            'sF', [-1 1], 'sN', [-1 1], 'r', 0.001, 'cF', 0.0015, 'cN', 0.0005, 'uBest', [-0.35 0.45], 'w', 0.35, ...
            'K0', 1500, 'bg', 800, 'mNegF', [1 1], 'mNegN', [1 1]);
        fn = fieldnames(ov);
        for i = 1:numel(fn), M.(fn{i}) = ov.(fn{i}); end
        F = [0 0]; N = [0 0];
        lastF = cnt(M.far); lastN = cnt(M.near);
        startC = struct('green1', cnt('green1'), 'green2', cnt('green2'), 'sted1', cnt('sted1'), 'sted2', cnt('sted2'));
        maxTrav = 0;
    end

    function track()
        cf = cnt(M.far); cn = cnt(M.near);
        dF = cf - lastF; dN = cn - lastN; lastF = cf; lastN = cn;
        F = F + dF .* ((dF > 0) + (dF < 0) .* M.mNegF);
        N = N + dN .* ((dN > 0) + (dN < 0) .* M.mNegN);
        nm = fieldnames(startC);
        for i = 1:numel(nm), maxTrav = max(maxTrav, max(abs(cnt(nm{i}) - startC.(nm{i})))); end
    end

    function p = beadPos()
        track();
        p = M.b0 + M.r * (M.sF .* F + M.sN .* N);
    end

    function u = uNow()
        track();
        u = M.cF * F - M.cN * N .* (M.sN .* M.sF);     % (a translate: far n, near -n x sF/sN)
    end

    function k = kTrue()
        u = uNow();
        k = M.K0 * prod(0.25 + 0.75 * exp(-(u - M.uBest) .^ 2 / (2 * M.w ^ 2)));
    end

    function S = fakeLine(c, z, oo)
        bp = beadPos(); k = kTrue();
        ia = 1 + strcmp(oo.dir, 'y'); io = 3 - ia;
        pos = c(ia) + linspace(-oo.half, oo.half, oo.n);
        amp = k * exp(-(c(io) - bp(io)) ^ 2 / (2 * 0.18 ^ 2));
        p = M.bg + amp * exp(-(pos - bp(ia)) .^ 2 / (2 * 0.18 ^ 2));
        p = p + 0.015 * k * randn(size(p));
        S = struct('p', max(p, 1), 'pos', pos, 'stage', [c(1) c(2) z]);
    end

    function [k, s] = fakeRead(p, ~)
        bp = beadPos();
        k = kTrue() * exp(-sum((p(1:2) - bp) .^ 2) / (2 * 0.2 ^ 2));
        k = k * (1 + 0.01 * randn);
        s = 0.01 * k;
    end

    function c = cnt(nm)
        c = PiezoMirrors.get(nm).getPosition();
    end

    function setAnswers(a)
        A = a; asked = {};
    end

    function c = answer(kind, info)
        asked{end + 1} = kind;
        c = '';
        if isfield(A, kind), c = A.(kind); end
        if ~any(strcmp(info.options, c)), c = info.options{1}; end
        fprintf('  (test answers %s: %s)\n', kind, c);
    end

    function id = threw(o)
        id = '';
        try
            walkMaxCounts(o);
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
