function res = slmDonutSearch(opts)
% slmDonutSearch - finds the SLM vortex offsets (x, y, mm) that give the best
% donut on a gold bead, from xy scans of the bead with the STED beam.
% The user, 16 Dec 2026: "build a similar matlab program that takes a scan of
% gold bead and change paramaters offset x and y and tries to find the best
% offset values to view the donut". Asks nothing; STOP stops it.
%
%   res = slmDonutSearch();                                  % all defaults
%   res = slmDonutSearch(struct('step', 0.2, 'maxTravel', 1.0));
%
% BEFORE: start the SLM app with slm_remote_launcher.py (not main.py) and
% press Connect SLM in it; STED laser on, green off; put the stage on the
% gold bead at the red focus (centre [] / z [] = where the stage is now).
%
% Each try: put the offsets on the SLM (the app builds the mask from its
% Vortex Generator settings and these offsets), wait settle s, xy scan
% (xyHalf, xyPoints) around the donut, score it (donutScore: null = light in
% the dark middle / ring peak; uneven = how uneven the ring is; cost = null +
% wUneven * uneven, lower is better). The scan window follows the donut (at
% most maxShift um from centre).
% The search:
% 1. If the start shows no clear donut (null 0.5 or more: a filled spot or a
%    half donut; grid 'auto'), a coarse grid first: +-gridHalf mm in gridStep
%    steps around the start (5 x 5), from the start outwards; it ends early
%    at a clear donut (null below gridEnough 0.3). Far from the right offsets
%    the bead looks the same (a filled spot) at every offset, so a step-by-
%    step search alone would not know where to go.
% 2. Pattern search (like the app's own optimizer) from the best so far:
%    try +x, -x, +y, -y at the step (after a grid: at most gridStep/2); a try
%    that lowers the cost by more than minGain (3%) is taken, and the search
%    keeps going that way while it helps. When no direction helps, the step
%    halves, down to minStep.
% Offsets stay within maxTravel mm of the start; at most maxScans tries.
% A scan with pixels of exactly 0 (extra stage pulses) or unscanned rows is
% taken again once; still bad = not used.
% At the end (also after STOP) the SLM is left at the best offsets found, and
% one more scan there checks it. To go back: SlmRemote().setOffsets(start).
% Saved in outDir\slmDonut_<time>: window.png, result.mat, scans.csv,
% summary.txt.
%
% Options: start [] (= the app's offsets now), grid 'auto' (or true / false),
%   gridHalf 0.5, gridStep 0.25, gridEnough 0.3, step 0.2, minStep 0.025,
%   maxTravel 1.0 (mm), maxScans 60, minGain 0.03, wUneven 1, settle 2 (s),
%   slot [] (= the app's Vortex Generator slot), port 5560, centre [], z [],
%   xyHalf 1.0, xyPoints 31, pixelTime 0.015, fastScan true, autoSave [] (= the
%   GUI's box), maxShift 0.6 (um), outDir 'C:\lab\slmDonutSearch',
%   stageName '', live true; tests: slm (getOffsets()/setOffsets(x, y)),
%   scanFcn (S = scanFcn(c, z, oo), as greenTwoZScan's).

if nargin < 1 || isempty(opts), opts = struct(); end
o = struct('start', [], 'grid', 'auto', 'gridHalf', 0.5, 'gridStep', 0.25, 'gridEnough', 0.3, ...
    'step', 0.2, 'minStep', 0.025, 'maxTravel', 1.0, 'maxScans', 60, ...
    'minGain', 0.03, 'wUneven', 1, 'settle', 2, 'slot', [], 'port', 5560, 'centre', [], 'z', [], ...
    'xyHalf', 1.0, 'xyPoints', 31, 'pixelTime', 0.015, 'fastScan', true, 'autoSave', [], ...
    'maxShift', 0.6, 'outDir', 'C:\lab\slmDonutSearch', 'stageName', '', 'live', true, ...
    'slm', [], 'scanFcn', []);
fn = fieldnames(opts);
for k = 1:numel(fn)
    if ~isfield(o, fn{k}), error('slmDonutSearch:opts', 'Unknown option "%s".', fn{k}); end
    o.(fn{k}) = opts.(fn{k});
end
if ~(isequal(o.grid, true) || isequal(o.grid, false) || (ischar(o.grid) && strcmpi(o.grid, 'auto')))
    error('slmDonutSearch:opts', 'grid must be ''auto'', true or false.');
end
mustPos = {'step', 'minStep', 'maxTravel', 'xyHalf', 'maxShift', 'gridHalf', 'gridStep'};
for k = 1:numel(mustPos)
    v = o.(mustPos{k});
    if ~isscalar(v) || ~(v > 0), error('slmDonutSearch:opts', '%s must be more than 0.', mustPos{k}); end
end
if o.minStep > o.step, error('slmDonutSearch:opts', 'minStep (%g) must not be more than step (%g).', o.minStep, o.step); end
if o.maxTravel < o.step, error('slmDonutSearch:opts', 'maxTravel (%g mm) must be at least one step (%g mm).', o.maxTravel, o.step); end
if ~isscalar(o.maxScans) || o.maxScans < 1, error('slmDonutSearch:opts', 'maxScans must be at least 1.'); end
if o.xyPoints < 11, error('slmDonutSearch:opts', 'xyPoints must be at least 11.'); end
if o.settle < 0, error('slmDonutSearch:opts', 'settle must be 0 s or more.'); end

% ---------------- the SLM ----------------
slm = o.slm;
if isempty(slm), slm = SlmRemote(o.port); end
startP = o.start;
if isempty(startP)
    startP = slm.getOffsets();
end
startP = mm4(double(startP(:)'));
if numel(startP) ~= 2 || any(~isfinite(startP)), error('slmDonutSearch:start', 'start must be [x y] in mm.'); end

% ---------------- the stage scanner ----------------
scanner = []; stageName = '';
if isempty(o.scanFcn)
    scanner = getObjByName(StageScanner.NAME);
    if isempty(scanner)
        error('slmDonutSearch:scanner', 'No stage scanner: start the lab setup (the GUI) in this MATLAB first.');
    end
    stageName = o.stageName;
    if isempty(stageName), stageName = scanner.mStageName; end
    if isempty(stageName) || (isnumeric(stageName) && isnan(stageName))
        error('slmDonutSearch:stage', 'No stage selected: choose the stage in the GUI (or give stageName).');
    end
    stage = getObjByName(stageName);
    if isempty(o.centre), o.centre = [stage.Pos('x') stage.Pos('y')]; end
    if isempty(o.z), o.z = stage.Pos('z'); end
    if isempty(o.autoSave)
        try, o.autoSave = logical(stage.scanParams.autoSave); catch, o.autoSave = false; end
    end
end
if isempty(o.autoSave), o.autoSave = false; end
if isempty(o.centre) || numel(o.centre) ~= 2, error('slmDonutSearch:centre', 'Give centre = [x y] (um).'); end
if isempty(o.z) || ~isscalar(o.z), error('slmDonutSearch:z', 'Give z (um).'); end
o.centre = um3(double(o.centre(:)'));

% ---------------- the window ----------------
stopped = false; stopReason = '';
V = struct('fig', []);
if o.live
    V.fig = figure('Name', 'slmDonutSearch (SLM vortex offsets x, y from gold-bead scans; asks nothing)', ...
        'NumberTitle', 'off', 'Color', 'w', 'Position', [40 40 1380 820], 'CloseRequestFcn', @onClose);
    V.banner = uicontrol(V.fig, 'Style', 'text', 'Units', 'normalized', 'Position', [0.01 0.955 0.86 0.04], ...
        'FontSize', 11, 'FontWeight', 'bold', 'HorizontalAlignment', 'left', 'BackgroundColor', [0.92 0.95 1]);
    uicontrol(V.fig, 'Style', 'pushbutton', 'String', 'STOP', 'Units', 'normalized', ...
        'Position', [0.885 0.955 0.105 0.04], 'FontWeight', 'bold', 'BackgroundColor', [1 0.8 0.8], ...
        'Callback', @(~, ~) doStop());
    V.axNow = axes(V.fig, 'Position', [0.04 0.47 0.25 0.40]);
    V.axBest = axes(V.fig, 'Position', [0.36 0.47 0.25 0.40]);
    V.axMap = axes(V.fig, 'Position', [0.69 0.47 0.27 0.40]);
    V.axCost = axes(V.fig, 'Position', [0.05 0.07 0.91 0.30]);
end

% ---------------- the search ----------------
recs = struct('n', {}, 'p', {}, 'ok', {}, 'cost', {}, 'null', {}, 'uneven', {}, 'round', {}, ...
    'kind', {}, 'cut', {}, 'peak', {}, 'bg', {}, 'dark', {}, 'centroid', {}, 'radius', {}, ...
    'note', {}, 'img', {}, 'x', {}, 'y', {}, 'time', {}, 'step', {});
t0 = datetime('now');
guess = o.centre;
nEval = 0;
s = o.step;
slmNow = NaN(1, 2);          % what is on the SLM (last offsets it confirmed)
check = [];
best = emptyRec(startP, 0);
banner(sprintf('Starting at offsets x %.3f, y %.3f mm; bead at (%.3f, %.3f) um, z %.3f', startP, o.centre, o.z));
best = evalAt(startP);
startRec = best;
dirs = [1 0; -1 0; 0 1; 0 -1];
dirName = {'+x', '-x', '+y', '-y'};
lastD = 1;
limitHit = false;

% 1. the coarse grid (when the start shows no clear donut)
nGrid = 0;
doGrid = isequal(o.grid, true) || (ischar(o.grid) && ~(best.ok && best.null < 0.5));
if doGrid && ~stopped
    gv = -o.gridHalf:o.gridStep:o.gridHalf + 1e-9;
    [GX, GY] = meshgrid(gv, gv); G = [GX(:) GY(:)];
    G(all(abs(G) < 1e-9, 2), :) = [];                          % (the start is done)
    [~, ord] = sort(hypot(G(:, 1), G(:, 2)) + 1e-6 * mod(atan2(G(:, 2), G(:, 1)), 2 * pi));
    G = G(ord, :);                                               % from the start outwards
    fprintf('  no clear donut at the start: coarse grid of %d offsets (+-%.2f mm, step %.2f)\n', ...
        size(G, 1), o.gridHalf, o.gridStep);
    for gi = 1:size(G, 1)
        if stopped || nEval >= o.maxScans, break; end
        q = mm4(startP + G(gi, :));
        if max(abs(q - startP)) > o.maxTravel + 1e-9, limitHit = true; continue; end
        r = evalAt(q, o.gridStep);
        nGrid = nGrid + 1;
        if isBetter(r, best), best = r; end
        if best.ok && best.null < o.gridEnough
            fprintf('  clear donut found on the grid: fine search from there\n');
            break;
        end
    end
    s = min(o.step, o.gridStep / 2);
end

% 2. the pattern search from the best so far
while ~stopped && s >= o.minStep * (1 - 1e-9) && nEval < o.maxScans
    improved = false;
    order = [lastD, setdiff(1:4, lastD, 'stable')];
    for d = order
        if stopped || nEval >= o.maxScans, break; end
        q = mm4(best.p + s * dirs(d, :));
        if max(abs(q - startP)) > o.maxTravel + 1e-9, limitHit = true; continue; end
        r = evalAt(q, s);
        if isBetter(r, best)
            best = r; lastD = d; improved = true;
            fprintf('  better going %s: keep going that way\n', dirName{d});
            while ~stopped && nEval < o.maxScans          % keep going while it helps
                q = mm4(best.p + s * dirs(d, :));
                if max(abs(q - startP)) > o.maxTravel + 1e-9, limitHit = true; break; end
                r = evalAt(q, s);
                if isBetter(r, best), best = r; else, break; end
            end
            break;
        end
    end
    if ~improved && ~stopped
        s = s / 2;
        if s >= o.minStep * (1 - 1e-9), fprintf('  no direction helps: step now %.4f mm\n', s); end
    end
end
if ~stopped && nEval >= o.maxScans, stopReason = sprintf('maxScans (%d) reached', o.maxScans); end

% ---------------- leave the SLM at the best, check it ----------------
% (after STOP: the best goes on the SLM, but no check scan)
if ~startsWith(stopReason, 'SLM:') && best.ok
    try
        if ~isequal(slmNow, best.p)
            banner(sprintf('Putting the best offsets on the SLM: x %.4f, y %.4f mm', best.p));
            slm.setOffsets(best.p(1), best.p(2));
            slmNow = best.p;
            pauseOrStop(o.settle, true);
        end
        if ~stopped
            banner(sprintf('Check scan at the best offsets x %.4f, y %.4f mm', best.p));
            check = scoreScan(best.p, 0, 'check at the best offsets', true);
        end
    catch e
        stopReason = ['SLM: ' e.message];
    end
end
slmAt = slmNow;

% ---------------- the result ----------------
txt = summaryLines();
res = struct('ok', ~stopped && best.ok, 'stopped', stopped, 'stopReason', stopReason, ...
    'start', startP, 'best', best.p, 'bestScore', rmImg(best), 'startScore', rmImg(startRec), ...
    'check', rmImg(check), 'slmLeftAt', slmAt, 'limitHit', limitHit, 'tries', recs, ...
    'summary', {txt}, 'opts', rmfield(o, {'slm', 'scanFcn'}), 'outDir', '');
if stopped, head = 'STOPPED'; else, head = 'DONE'; end
fprintf('slmDonutSearch %s\n%s\n', head, strjoin(txt, newline));
res.outDir = fullfile(o.outDir, ['slmDonut_' stamp('yyyyMMdd_HHmmss')]);
if o.live && isgraphics(V.fig), set(V.banner, 'BackgroundColor', ifelse(stopped, [1 0.88 0.75], [0.85 1 0.85])); end
banner(sprintf('%s. Best offsets x %.4f, y %.4f mm (cost %.3f; start %.3f); the SLM is at x %.4f, y %.4f.   Saved in %s', ...
    head, best.p, best.cost, startRec.cost, slmAt, res.outDir));
res.outDir = saveAll(res.outDir);

% ====================================================================
    function ev = evalAt(pq, stepNow)
        % one try: the offsets on the SLM, wait, scan, score (repeats are not rescanned)
        if nargin < 2, stepNow = 0; end
        for ii = 1:numel(recs)
            if all(abs(recs(ii).p - pq) < 1e-6), ev = recs(ii); return; end
        end
        ev = emptyRec(pq, stepNow);
        if stopped, return; end
        banner(sprintf('Try %d: offsets x %.4f, y %.4f mm (step %.3f) - setting the SLM', nEval + 1, pq, stepNow));
        try
            slm.setOffsets(pq(1), pq(2));
            slmNow = pq;
        catch e
            stopped = true; stopReason = ['SLM: ' e.message];
            ev.note = stopReason;
            banner(['STOPPED - ' stopReason]);
            return;
        end
        pauseOrStop(o.settle, false);
        if stopped, return; end
        ev = scoreScan(pq, stepNow, '', false);
    end

    function ev = scoreScan(pq, stepNow, extra, isCheck)
        % the xy scan around the donut and its score (cut ring -> once more, centred)
        ev = emptyRec(pq, stepNow);
        banner(sprintf('%s offsets x %.4f, y %.4f mm: xy scan around (%.3f, %.3f) um', ...
            ifelse(isCheck, 'Check:', sprintf('Try %d:', nEval + 1)), pq, guess));
        [Sx, nt] = scanRetry(guess);
        Dd = donutScore(Sx.img, Sx.x, Sx.y, struct('wUneven', o.wUneven));
        if Dd.ok && Dd.cut > 0.25 && ~stopped
            g2 = um3([Dd.cx Dd.cy]);
            if hypot(g2(1) - o.centre(1), g2(2) - o.centre(2)) <= o.maxShift && hypot(g2(1) - guess(1), g2(2) - guess(2)) > 0.05
                guess = g2;
                [Sx, nt2] = scanRetry(guess);
                Dd = donutScore(Sx.img, Sx.x, Sx.y, struct('wUneven', o.wUneven));
                nt = strjoin([{nt} {'ring cut by the scan edge: scanned again, centred'} {nt2}], '; ');
            end
        end
        if ~isCheck, nEval = nEval + 1; end
        ev.n = nEval; ev.img = Sx.img; ev.x = Sx.x; ev.y = Sx.y;
        ev.ok = Dd.ok && ~Sx.bad;
        if Sx.bad, nt = strjoin([{nt} {'not used (bad scan)'}], '; '); end
        if ~Dd.ok, nt = strjoin([{nt} {Dd.reason}], '; '); end
        ev.cost = ifelse(ev.ok, Dd.cost, NaN); ev.null = Dd.null; ev.uneven = Dd.uneven; ev.round = Dd.round;
        ev.kind = Dd.kind; ev.cut = Dd.cut; ev.peak = Dd.peak; ev.bg = Dd.bg; ev.dark = [Dd.x Dd.y];
        ev.centroid = [Dd.cx Dd.cy]; ev.radius = Dd.radius;
        ev.note = strtrim(regexprep(strjoin([{extra} {nt}], '; '), '^(;\s*)+|(;\s*)+$', ''));
        ev.note = regexprep(ev.note, '(;\s*)+', '; ');
        if Dd.ok
            g2 = um3([Dd.cx Dd.cy]);
            if hypot(g2(1) - o.centre(1), g2(2) - o.centre(2)) <= o.maxShift, guess = g2; end
        end
        if ~isCheck
            recs(end + 1) = ev;
            fprintf('try %2d: x %.4f y %.4f mm | %s | cost %.3f (null %.3f, uneven %.3f) | peak %.0f bg %.0f%s\n', ...
                ev.n, pq, ifelse(isempty(ev.kind), '-', ev.kind), ev.cost, ev.null, ev.uneven, ev.peak, ev.bg, ...
                ifelse(isempty(ev.note), '', [' | ' ev.note]));
        end
        showAll(ev, isCheck);
    end

    function ev = emptyRec(pq, stepNow)
        ev = struct('n', NaN, 'p', pq, 'ok', false, 'cost', NaN, 'null', NaN, 'uneven', NaN, 'round', NaN, ...
            'kind', '', 'cut', NaN, 'peak', NaN, 'bg', NaN, 'dark', [NaN NaN], 'centroid', [NaN NaN], ...
            'radius', NaN, 'note', '', 'img', [], 'x', [], 'y', [], 'time', stamp2(), 'step', stepNow);
    end

    function tf = isBetter(ra, rb)
        if ~ra.ok || ~isfinite(ra.cost), tf = false; return; end
        if ~rb.ok || ~isfinite(rb.cost), tf = true; return; end
        tf = ra.cost < rb.cost - max(o.minGain * rb.cost, 1e-6);
    end

    function [Sx, nt] = scanRetry(cc)
        nt = '';
        Sx = scanOne(cc);
        [b1, why1] = badScan(Sx);
        if b1 && ~stopped
            Sx = scanOne(cc);
            [b2, why2] = badScan(Sx);
            if b2, nt = sprintf('bad twice (%s; %s)', why1, why2); else, nt = sprintf('bad once (%s): taken again', why1); end
        elseif b1
            nt = sprintf('bad (%s)', why1);
        end
        Sx.bad = badScan(Sx);
    end

    function [tf, why] = badScan(Sx)
        im = Sx.img; why = '';
        if all(im(:) == 0), tf = true; why = 'empty'; return; end
        if mean(std(im, 0, 2) == 0) > 0.2, tf = true; why = 'rows not scanned'; return; end
        nz = nnz(im == 0);
        if nz > 0.02 * numel(im) && median(im(im > 0)) > 5
            tf = true; why = sprintf('%d pixels read exactly 0 - extra stage pulses?', nz); return;
        end
        tf = false;
    end

    function Sx = scanOne(cc)
        oo = struct('kind', 'xy', 'half', o.xyHalf, 'n', o.xyPoints, 'pixelTime', o.pixelTime, ...
            'fastScan', o.fastScan, 'autoSave', o.autoSave);
        msg = '';
        try
            if ~isempty(o.scanFcn), Sx = o.scanFcn(cc, o.z, oo); else, Sx = labScan(cc, o.z, oo); end
        catch e
            Sx = struct(); msg = e.message;
        end
        xv = cc(1) + linspace(-oo.half, oo.half, oo.n); yv = cc(2) + linspace(-oo.half, oo.half, oo.n);
        if ~isfield(Sx, 'img') || ~isequal(size(Sx.img), [oo.n oo.n]), Sx.img = zeros(oo.n); Sx.x = xv; Sx.y = yv; end
        if ~isfield(Sx, 'x') || numel(Sx.x) ~= oo.n, Sx.x = xv; end
        if ~isfield(Sx, 'y') || numel(Sx.y) ~= oo.n, Sx.y = yv; end
        Sx.img = double(Sx.img); Sx.x = double(Sx.x(:)'); Sx.y = double(Sx.y(:)'); Sx.err = msg;
    end

    function Sx = labScan(cc, zz, oo)
        % the lab's stage scanner (as greenTwoZScan): an xy scan at zz around cc (rows = y)
        sp = StageScanParams();
        hw = oo.half;
        sp.from = [cc(1) - hw, cc(2) - hw, zz]; sp.to = [cc(1) + hw, cc(2) + hw, zz];
        sp.numPoints = [oo.n oo.n 1]; sp.isFixed = [false false true];
        sp.fixedPos = [cc(1) cc(2) zz];
        sp.pixelTime = oo.pixelTime;
        sp.continuous = false;
        sp.fastScan = oo.fastScan;
        sp.autoSave = oo.autoSave;
        sp.isMWContrastScan = false;
        if ~isequal(scanner.mStageName, stageName), scanner.switchTo(stageName); end
        scanner.startScan(sp);
        img = scanner.mScan;
        xv = sp.getFirstScanAxisVector(); yv = sp.getSecondScanAxisVector();
        nx = numel(xv); ny = numel(yv);
        if isempty(img) || ~isnumeric(img), img = zeros(ny, nx); end
        img = double(img(:, :, 1));
        if isequal(size(img), [nx ny]) && nx ~= ny, img = img'; end
        if ~isequal(size(img), [ny nx]), img = zeros(ny, nx); end
        Sx = struct('img', img, 'x', double(xv(:))', 'y', double(yv(:))');
    end

    function pauseOrStop(sec, force)
        tEnd = tic;
        while toc(tEnd) < sec && (force || ~stopped)
            pause(min(0.1, sec));
        end
    end

    function txt2 = summaryLines()
        txt2 = {sprintf('%s | slmDonutSearch | bead at (%.3f, %.3f) um, z %.3f | xy scans %.2f um half, %d x %d, %.0f ms', ...
            stamp('yyyy-MM-dd HH:mm:ss'), o.centre, o.z, o.xyHalf, o.xyPoints, o.xyPoints, 1e3 * o.pixelTime)};
        txt2{end + 1} = sprintf('Start offsets x %.4f, y %.4f mm: %s', startP, scoreTxt(startRec));
        txt2{end + 1} = sprintf('Best offsets  x %.4f, y %.4f mm: %s', best.p, scoreTxt(best));
        if ~isempty(check)
            txt2{end + 1} = sprintf('Check scan at the best offsets: %s', scoreTxt(check));
        end
        stp = [recs.step]; stp = stp(stp > 0);
        if isempty(stp), stpTxt = 'no steps taken'; else, stpTxt = sprintf('steps %.4f down to %.4f mm', max(stp), min(stp)); end
        txt2{end + 1} = sprintf('%d tries (%d on the coarse grid); %s; %s', nEval, nGrid, stpTxt, ...
            ifelse(limitHit, sprintf('some moves would go beyond maxTravel %.2f mm (not taken)', o.maxTravel), 'all within maxTravel'));
        if ~best.ok || best.null >= 0.5
            txt2{end + 1} = sprintf(['NO clear donut found (best null %.2f; a clear donut is below 0.5). The right ' ...
                'offsets may be more than maxTravel %.2f mm from the start, the vortex may be off in the app, ' ...
                'or the beam may miss the bead.'], best.null, o.maxTravel);
        end
        if ~isempty(stopReason), txt2{end + 1} = ['Stopped: ' stopReason]; end
        if all(isfinite(slmAt))
            txt2{end + 1} = sprintf('The SLM is left at x %.4f, y %.4f mm. To go back to the start: SlmRemote().setOffsets(%.4f, %.4f)', ...
                slmAt, startP);
        else
            txt2{end + 1} = 'The SLM offsets were not changed.';
        end
    end

    function t = scoreTxt(ev)
        if isempty(ev) || ~ev.ok
            t = 'no usable scan';
            if ~isempty(ev) && ~isempty(ev.note), t = [t ' (' ev.note ')']; end
            return;
        end
        t = sprintf('%s, cost %.3f (null %.3f, uneven %.3f, round %.3f), ring radius %.3f um, peak %.0f, background %.0f kcps', ...
            ev.kind, ev.cost, ev.null, ev.uneven, ev.round, ev.radius, ev.peak, ev.bg);
    end

    function s2 = stamp(fmt)
        t1 = t0; t1.Format = fmt; s2 = char(t1);
    end

    function s2 = stamp2()
        t1 = datetime('now'); t1.Format = 'HH:mm:ss'; s2 = char(t1);
    end

    function dd = saveAll(dd)
        try
            if ~exist(dd, 'dir'), mkdir(dd); end
            result = res; %#ok<NASGU>
            save(fullfile(dd, 'result.mat'), 'result');
            fid = fopen(fullfile(dd, 'summary.txt'), 'w');
            fprintf(fid, '%s\n', txt{:}); fclose(fid);
            fid = fopen(fullfile(dd, 'scans.csv'), 'w');
            fprintf(fid, 'try,time,step_mm,x_mm,y_mm,used,kind,cost,null,uneven,round,cut,radius_um,peak,background,dark_x,dark_y,note\n');
            for ii = 1:numel(recs)
                e2 = recs(ii);
                fprintf(fid, '%d,%s,%.4f,%.4f,%.4f,%d,%s,%.4f,%.4f,%.4f,%.4f,%.2f,%.3f,%.0f,%.0f,%.3f,%.3f,"%s"\n', ...
                    e2.n, e2.time, e2.step, e2.p, e2.ok, e2.kind, e2.cost, e2.null, e2.uneven, e2.round, e2.cut, ...
                    e2.radius, e2.peak, e2.bg, e2.dark, strrep(e2.note, '"', ''''));
            end
            fclose(fid);
            if o.live && isgraphics(V.fig), print(V.fig, fullfile(dd, 'window.png'), '-dpng', '-r90'); end
        catch e
            warning('slmDonutSearch:save', 'Could not save the results: %s', e.message);
            dd = '';
        end
    end

    % ---------------- the window ----------------
    function banner(s2)
        if o.live && isgraphics(V.fig), set(V.banner, 'String', s2); drawnow; end
    end

    function showAll(ev, isCheck)
        if ~o.live || ~isgraphics(V.fig), return; end
        showScan(V.axNow, ev, ifelse(isCheck, 'CHECK at the best offsets', sprintf('try %d (latest)', ev.n)));
        bb = best;
        if ~isCheck && isBetter(ev, best), bb = ev; end
        if ~isempty(bb.img), showScan(V.axBest, bb, 'BEST so far'); end
        % the offsets map
        ax = V.axMap; cla(ax); hold(ax, 'on');
        P = reshape([recs.p], 2, [])';
        if ~isempty(P)
            plot(ax, P(:, 1), P(:, 2), '-', 'Color', [0.7 0.7 0.7]);
            cst = [recs.cost];
            okc = isfinite(cst);
            scatter(ax, P(okc, 1), P(okc, 2), 60, reshape(cst(okc), [], 1), 'filled', 'MarkerEdgeColor', 'k');   % (a column: 3 values are not a colour)
            if any(~okc), plot(ax, P(~okc, 1), P(~okc, 2), 'rx', 'MarkerSize', 9, 'LineWidth', 1.5); end
            colormap(ax, flipud(parula)); cb = colorbar(ax); cb.Label.String = 'cost (lower = better donut)';
        end
        plot(ax, startP(1), startP(2), 'ks', 'MarkerSize', 12, 'LineWidth', 1.5);
        plot(ax, bb.p(1), bb.p(2), 'p', 'MarkerSize', 18, 'MarkerFaceColor', [1 0.85 0], 'MarkerEdgeColor', 'k');
        rectangle(ax, 'Position', [startP - o.maxTravel, 2 * o.maxTravel 2 * o.maxTravel], 'LineStyle', ':', 'EdgeColor', [0.5 0.5 0.5]);
        hold(ax, 'off'); axis(ax, 'equal'); grid(ax, 'on');
        xlabel(ax, 'offset x [mm]'); ylabel(ax, 'offset y [mm]');
        title(ax, {'SLM offsets tried (square: start, star: best)', sprintf('step now %.4f mm; dotted: maxTravel', s)}, 'FontSize', 9);
        % cost per try
        ax = V.axCost; cla(ax); hold(ax, 'on');
        if ~isempty(recs)
            nn = [recs.n];
            plot(ax, nn, [recs.cost], 'o-', 'Color', [0.15 0.49 0.88], 'MarkerFaceColor', [0.15 0.49 0.88], 'LineWidth', 1.5, 'DisplayName', 'cost = null + uneven x (1 - null)');
            plot(ax, nn, [recs.null], 's--', 'Color', [0.96 0.45 0.19], 'LineWidth', 1, 'DisplayName', 'null (light in the dark middle / ring)');
            plot(ax, nn, [recs.uneven], 'd:', 'Color', [0 0.6 0.5], 'LineWidth', 1, 'DisplayName', 'uneven (ring)');
            legend(ax, 'Location', 'northeast');
            xlim(ax, [0.5, max(nn) + 0.5]);
        end
        hold(ax, 'off'); grid(ax, 'on');
        xlabel(ax, 'try'); ylabel(ax, 'ratio (0 = perfect)');
        title(ax, 'The donut at each try (lower is better)', 'FontSize', 9);
        drawnow;
    end

    function showScan(ax, ev, label)
        cla(ax);
        imagesc(ax, ev.x, ev.y, ev.img); axis(ax, 'xy', 'image'); colormap(ax, hot); colorbar(ax);
        hold(ax, 'on');
        if all(isfinite(ev.dark))
            plot(ax, ev.dark(1), ev.dark(2), 'c+', 'MarkerSize', 14, 'LineWidth', 2);
            if isfinite(ev.radius)
                tt = linspace(0, 2 * pi, 90);
                plot(ax, ev.dark(1) + ev.radius * cos(tt), ev.dark(2) + ev.radius * sin(tt), 'c:', 'LineWidth', 1);
            end
        end
        hold(ax, 'off');
        xlabel(ax, 'x [\mum]'); ylabel(ax, 'y [\mum]');
        if ev.ok
            l2 = sprintf('%s: cost %.3f (null %.2f, uneven %.2f)', ev.kind, ev.cost, ev.null, ev.uneven);
        else
            l2 = ['NOT used: ' ev.note];
        end
        title(ax, {sprintf('%s: offsets x %.4f, y %.4f mm', label, ev.p), l2}, 'FontSize', 9, 'Interpreter', 'none');
    end

    function doStop()
        stopped = true;
        if isempty(stopReason), stopReason = 'STOP pressed'; end
        banner('STOP pressed: stopping after the scan running now; the SLM goes to the best offsets so far ...');
    end

    function onClose(src, ~)
        stopped = true;
        if isempty(stopReason), stopReason = 'window closed'; end
        delete(src);
    end
end

function r = rmImg(r)
if isempty(r), return; end
r = rmfield(r, {'img', 'x', 'y'});
end

function v = mm4(v)
v = round(v * 1e4) / 1e4;
end

function c = um3(c)
c = round(c * 1000) / 1000;
end

function v = ifelse(t, a, b)
if t, v = a; else, v = b; end
end
