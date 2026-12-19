function testSlmDonutSearch()
% Offline tests of donutScore and slmDonutSearch: a fake SLM and a fake gold
% bead scanned by a donut whose vortex is off by (offsets - pTrue). No
% hardware. Run with figures hidden:
%   set(groot, 'DefaultFigureVisible', 'off'); testSlmDonutSearch

nPass = 0; nFail = 0;
pTrue = [0.42 -1.31];             % the offsets of the perfect donut (mm)
bead = [3324.19 734.00];          % where the bead is (um)
slmP = [0 0]; nSet = 0; failSetAt = Inf; nScan = 0; badScans = []; stopAt = Inf;
outRoot = fullfile(tempdir, 'slmDonutSearchTest');
if exist(outRoot, 'dir'), rmdir(outRoot, 's'); end

% ---------------- donutScore ----------------
[x, y] = deal(bead(1) + linspace(-1, 1, 31), bead(2) + linspace(-1, 1, 31));
D = donutScore(model(x, y, [0 0], 0, 0), x, y);
check('perfect donut: kind donut', strcmp(D.kind, 'donut'));
check(sprintf('perfect donut: null %.3f < 0.1, uneven %.3f < 0.1', D.null, D.uneven), D.null < 0.1 && D.uneven < 0.1);
check(sprintf('perfect donut: dark middle %.3f um from the bead', hypot(D.x - bead(1), D.y - bead(2))), ...
    hypot(D.x - bead(1), D.y - bead(2)) < 0.07);
check(sprintf('perfect donut: ring radius %.3f um (model 0.32)', D.radius), abs(D.radius - 0.32) < 0.08);
Ds = donutScore(model(x, y, [0 0], 0, 1), x, y);
check(sprintf('filled spot: kind spot (null %.2f)', Ds.null), strcmp(Ds.kind, 'spot') && Ds.null > 0.8);
Dm = donutScore(model(x, y, [0.15 0.05], 0, 0), x, y);
check(sprintf('vortex off by 0.16 um: cost %.3f > perfect %.3f + 0.1', Dm.cost, D.cost), Dm.cost > D.cost + 0.1);
Db = donutScore(150 + 5 * randn(31), x, y);
check('no light: not ok, cost NaN', ~Db.ok && isnan(Db.cost));
[xe, ye] = deal(bead(1) + 0.75 + linspace(-1, 1, 31), bead(2) + linspace(-1, 1, 31));
De = donutScore(model(xe, ye, [0 0], 0, 0), xe, ye);
check(sprintf('ring near the scan edge: cut %.2f > 0', De.cut), De.ok && De.cut > 0);

% ---------------- the search ----------------
% 1. from 0.35 / -0.25 mm off: finds pTrue, leaves the SLM there, saves
reset([pTrue(1) + 0.35, pTrue(2) - 0.25]);
r = slmDonutSearch(opts(struct('live', true)));
check(sprintf('search: best (%.4f, %.4f) within 0.05 mm of (%.2f, %.2f)', r.best, pTrue), all(abs(r.best - pTrue) <= 0.05));
check(sprintf('search: best is a donut, cost %.3f < start %.3f / 3', r.bestScore.cost, r.startScore.cost), ...
    strcmp(r.bestScore.kind, 'donut') && r.bestScore.cost < r.startScore.cost / 3);
check('search: the SLM is left at the best', isequal(slmP, r.best) && isequal(r.slmLeftAt, r.best));
check('search: a check scan at the best', ~isempty(r.check) && r.check.ok);
check(sprintf('search: %d tries (<= 40), ok, not stopped', numel(r.tries)), r.ok && ~r.stopped && numel(r.tries) <= 40);
check('search: files saved', ~isempty(r.outDir) && all(cellfun(@(f) exist(fullfile(r.outDir, f), 'file') == 2, ...
    {'result.mat', 'scans.csv', 'summary.txt', 'window.png'})));
check('search: the summary says how to go back', any(contains(r.summary, sprintf('setOffsets(%.4f, %.4f)', r.start))));
check(sprintf('search: the start (null %.2f) is no clear donut, so the coarse grid ran', r.startScore.null), ...
    r.startScore.null >= 0.5 && any([r.tries.step] == 0.25) && any(contains(r.summary, 'coarse grid')));
fprintf('%s\n', r.summary{:});
if ~isempty(r.outDir), copyfile(fullfile(r.outDir, 'window.png'), fullfile(outRoot, 'window_case1.png')); end

% 2. starting at the best: stays there
reset(pTrue);
r = slmDonutSearch(opts(struct()));
check(sprintf('start at the best: best (%.4f, %.4f) within 0.025 mm', r.best), all(abs(r.best - pTrue) <= 0.025));
check(sprintf('start at the best: no coarse grid (%d tries)', numel(r.tries)), ~any([r.tries.step] == 0.25));

% 3. bad scans (every other pixel 0) are taken again
reset([pTrue(1) - 0.2, pTrue(2)]); badScans = [2 5];
r = slmDonutSearch(opts(struct()));
notes = {r.tries.note};
check('bad scans: noted as taken again', any(contains(notes, 'taken again')));
check(sprintf('bad scans: still finds the best (%.4f, %.4f)', r.best), all(abs(r.best - pTrue) <= 0.05));

% 4. the SLM fails on the 3rd setting: stops cleanly
reset([pTrue(1) + 0.3, pTrue(2)]); failSetAt = 3;
r = slmDonutSearch(opts(struct()));
check(sprintf('SLM error: stopped, reason "%s"', r.stopReason), r.stopped && startsWith(r.stopReason, 'SLM:'));
check('SLM error: no setting after the error', nSet == 3);

% 5. maxTravel: the best is far away
reset([pTrue(1) - 1.5, pTrue(2)]);
r = slmDonutSearch(opts(struct('maxTravel', 0.5)));
check(sprintf('maxTravel 0.5: best (%.4f, %.4f) within 0.5 mm of the start', r.best), all(abs(r.best - r.start) <= 0.5 + 1e-9));
check('maxTravel 0.5: says NO clear donut found', any(contains(r.summary, 'NO clear donut')));

% 6. maxScans 5
reset([pTrue(1) + 0.4, pTrue(2) + 0.4]);
r = slmDonutSearch(opts(struct('maxScans', 5)));
check(sprintf('maxScans 5: %d tries, reason "%s"', numel(r.tries), r.stopReason), numel(r.tries) == 5 && contains(r.stopReason, 'maxScans'));
check('maxScans 5: the SLM is at the best', isequal(slmP, r.best));

% 7. STOP during the 4th scan
reset([pTrue(1) + 0.4, pTrue(2)]); stopAt = 4;
r = slmDonutSearch(opts(struct('live', true)));
check(sprintf('STOP: stopped ("%s"), %d tries', r.stopReason, numel(r.tries)), r.stopped && strcmp(r.stopReason, 'STOP pressed') && numel(r.tries) <= 4);
check('STOP: the SLM goes to the best, no check scan', isequal(slmP, r.best) && isempty(r.check));

% 8. options
check('option: minStep > step refused', throws(@() slmDonutSearch(opts(struct('minStep', 0.5)))));
check('option: unknown refused', throws(@() slmDonutSearch(opts(struct('bogus', 1)))));
check('option: xyPoints 5 refused', throws(@() slmDonutSearch(opts(struct('xyPoints', 5)))));

close all force;
fprintf('\ntestSlmDonutSearch: %d passed, %d failed\n', nPass, nFail);

% ====================================================================
    function reset(p0)
        slmP = p0; nSet = 0; failSetAt = Inf; nScan = 0; badScans = []; stopAt = Inf;
    end

    function oo = opts(extra)
        oo = struct('slm', struct('getOffsets', @() slmP, 'setOffsets', @fakeSet), 'scanFcn', @fakeScan, ...
            'centre', bead + [0.1 -0.08], 'z', 4906.55, 'settle', 0, 'live', false, 'outDir', outRoot);
        f = fieldnames(extra);
        for i = 1:numel(f), oo.(f{i}) = extra.(f{i}); end
    end

    function xy = fakeSet(x1, y1)
        nSet = nSet + 1;
        if nSet >= failSetAt, error('SlmRemote:app', 'SLM app: SLM: write failed (test)'); end
        slmP = [x1 y1]; xy = slmP;
    end

    function S = fakeScan(c, ~, oo)
        nScan = nScan + 1;
        if nScan == stopAt
            b = findall(groot, 'Type', 'uicontrol', 'String', 'STOP');
            if ~isempty(b), feval(b(1).Callback, b(1), []); end
        end
        xv = c(1) + linspace(-oo.half, oo.half, oo.n); yv = c(2) + linspace(-oo.half, oo.half, oo.n);
        e = slmP - pTrue;
        a = 0.6 * [cosd(35) -sind(35); sind(35) cosd(35)] * e(:);     % the vortex off-centre in the sample (um)
        shift = 0.2 * (slmP - pTrue);                                  % the donut moves a little with the offsets
        img = model(xv - shift(1), yv - shift(2), a', min(1, (norm(a) / 0.25)^2) * 0.6, 0);
        if any(nScan == badScans), img(:, 2:2:end) = 0; end
        S = struct('img', img, 'x', xv, 'y', yv);
    end

    function I = model(xv, yv, a, fill, spot)
        % a donut (vortex zero at a from the beam centre) + a filled part, seen
        % through a 0.07 um bead; spot = 1 gives a plain filled spot
        [X, Y] = meshgrid(xv - bead(1), yv - bead(2));
        % (the same total light for any a: far off, the donut becomes a
        % filled spot 1/0.37 times as bright as the perfect donut's ring)
        w = 0.45; r2 = X.^2 + Y.^2;
        g = exp(-2 * r2 / w^2);
        don = ((X - a(1)).^2 + (Y - a(2)).^2) / (w^2 / 2 + a(1)^2 + a(2)^2) .* g;
        if spot, don = g; end
        I0 = 4000 / exp(-1) * (don + fill * g);
        px = abs(xv(2) - xv(1)); sg = 0.03 / px; k = -ceil(3 * sg):ceil(3 * sg);   % (a ~0.12 um bead)
        kk = exp(-k.^2 / (2 * sg^2)); kk = kk / sum(kk);
        I0 = conv2(kk, kk, I0, 'same');
        I = 150 + I0 + sqrt(I0 + 150) .* randn(size(I0)) * 0.3;
        I = max(I, 1);
    end

    function check(name, ok)
        if ok, nPass = nPass + 1; fprintf('PASS  %s\n', name);
        else, nFail = nFail + 1; fprintf('FAIL  %s\n', name); end
    end

    function tf = throws(f)
        try, f(); tf = false; catch, tf = true; end
    end
end
