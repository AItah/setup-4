function res = greenTwoZScan(opts)
% greenTwoZScan - GREEN only. At each z point: an xy scan, its middle, then an
% x line and a y line through that middle. NO questions, NO mirror moves
% (the user, 16 Dec 2026: "simplify code. dont ask me and just perform xy
% scans and x and y scans at the correct z (2 points)").
%
%   res = greenTwoZScan(struct('zPoints', [4905.3 4905.9]));
%   res = greenTwoZScan(struct('zPoints', [4905.3 4905.9], 'centre', [3324.21 733.09]));
%
% Put the stage on or near the green spot (centre [] = the stage's x y), the
% green laser on. At each z, in the order given:
%   1. an xy scan (xyHalf 1.2 um, xyPoints 25 x 25) around the middle found
%      so far (at the first z: centre);
%   2. its middle (greenRingCentre: a filled spot, or the middle of a ring);
%   3. an x line and a y line through that middle (lineHalf 2.0 um, 41 points);
%   4. on each line: the light's centre (the centroid of the light above 30%
%      of its top, over the background) and the balance around the middle
%      (greenLineBalance within foldHalf 1.2 um; + = more light on the - side).
% At the end: the middle at each z, and how far it moved from the first z
% (dx, dy, and per um of z: the lean).
% A scan that comes back empty (all zero, or rows not scanned) is taken again
% once, then used as it is and marked. No middle found (or more than maxShift
% 1.5 um from centre): the lines go through the last good middle, marked.
% STOP: stops after the scan running now. Mirrors are never moved or asked
% about; their positions are only read for the record (if connected).
% Saved in outDir\greenTwoZ_<time>: window.png, result.mat, summary.txt.
%
% Options: zPoints (um, required), centre [], xyHalf 1.2, xyPoints 25,
%   lineHalf 2.0, linePoints 41, foldHalf 1.2, pixelTime 0.015, fastScan true,
%   autoSave [] (= the GUI's box), maxShift 1.5, outDir
%   'C:\lab\piezoMirrorCalibration', stageName '', live true, scanFcn []
%   (tests: S = scanFcn(c, z, oo), the same as alignGreenLine's).

if nargin < 1 || isempty(opts), opts = struct(); end
o = struct('zPoints', [], 'centre', [], 'xyHalf', 1.2, 'xyPoints', 25, 'lineHalf', 2.0, 'linePoints', 41, ...
    'foldHalf', 1.2, 'pixelTime', 0.015, 'fastScan', true, 'autoSave', [], 'maxShift', 1.5, ...
    'outDir', 'C:\lab\piezoMirrorCalibration', 'stageName', '', 'live', true, 'scanFcn', []);
fn = fieldnames(opts);
for k = 1:numel(fn)
    if ~isfield(o, fn{k}), error('greenTwoZScan:opts', 'Unknown option "%s".', fn{k}); end
    o.(fn{k}) = opts.(fn{k});
end
if isempty(o.zPoints), error('greenTwoZScan:opts', 'Give zPoints = [z1 z2] (um): the z points to scan.'); end
o.zPoints = double(o.zPoints(:)');
for f = {'xyHalf', 'lineHalf', 'foldHalf'}
    if ~isscalar(o.(f{1})) || ~(o.(f{1}) > 0), error('greenTwoZScan:opts', '%s must be more than 0 um.', f{1}); end
end
if o.lineHalf < 0.4, error('greenTwoZScan:opts', 'lineHalf must be at least 0.4 um (its ends are the background).'); end
if o.xyPoints < 5, error('greenTwoZScan:opts', 'xyPoints must be at least 5.'); end
if o.linePoints < 15, error('greenTwoZScan:opts', 'linePoints must be at least 15 (5 at each end are the background).'); end
W = min(o.foldHalf, o.lineHalf - 0.3);      % (the balance window must fit inside the line)

% ---------------- scanner ----------------
scanner = []; stageName = '';
if isempty(o.scanFcn)
    scanner = getObjByName(StageScanner.NAME);
    if isempty(scanner)
        error('greenTwoZScan:scanner', 'No stage scanner: start the lab setup (the GUI) in this MATLAB first.');
    end
    stageName = o.stageName;
    if isempty(stageName), stageName = scanner.mStageName; end
    if isempty(stageName) || (isnumeric(stageName) && isnan(stageName))
        error('greenTwoZScan:stage', 'No stage selected: choose the stage in the GUI (or give stageName).');
    end
    stage = getObjByName(stageName);
    if isempty(o.centre), o.centre = [stage.Pos('x') stage.Pos('y')]; end
    if isempty(o.autoSave)
        try, o.autoSave = logical(stage.scanParams.autoSave); catch, o.autoSave = false; end
    end
end
if isempty(o.autoSave), o.autoSave = false; end
if isempty(o.centre) || numel(o.centre) ~= 2, error('greenTwoZScan:centre', 'Give centre = [x y] (um).'); end
o.centre = snap(double(o.centre(:)'));

% the mirrors: READ only, for the record
mirTxt = 'green mirrors: not connected here (not read)';
try
    P = PiezoMirrors.getInstanceIfExists();
    if ~isempty(P)
        mirTxt = sprintf('green1 %s, green2 %s', mat2str(P.get('green1').getPosition()), ...
            mat2str(P.get('green2').getPosition()));
    end
catch
end

% ---------------- the window ----------------
nZ = numel(o.zPoints);
stopped = false;
V = struct();
if o.live
    V.fig = figure('Name', 'greenTwoZScan (green: xy, then x and y lines; asks nothing, moves no mirror)', ...
        'NumberTitle', 'off', 'Color', 'w', 'Position', [60 40 1250 150 + 330 * nZ], 'CloseRequestFcn', @onClose);
    V.banner = uicontrol(V.fig, 'Style', 'text', 'Units', 'normalized', 'Position', [0.01 0.955 0.86 0.04], ...
        'FontSize', 11, 'FontWeight', 'bold', 'HorizontalAlignment', 'left', 'BackgroundColor', [0.92 0.95 1]);
    uicontrol(V.fig, 'Style', 'pushbutton', 'String', 'STOP', 'Units', 'normalized', ...
        'Position', [0.885 0.955 0.105 0.04], 'FontWeight', 'bold', 'BackgroundColor', [1 0.8 0.8], ...
        'Callback', @(~, ~) doStop());
    V.ax = gobjects(nZ, 3);
    for i = 1:nZ
        top = 0.87 - (i - 1) * (0.86 / nZ); h = 0.86 / nZ - 0.13;
        V.ax(i, 1) = axes(V.fig, 'Position', [0.05 top - h 0.22 h]);
        V.ax(i, 2) = axes(V.fig, 'Position', [0.34 top - h 0.30 h]);
        V.ax(i, 3) = axes(V.fig, 'Position', [0.69 top - h 0.30 h]);
    end
end

rec = struct('z', {}, 'middle', {}, 'found', {}, 'kind', {}, 'middleNote', {}, 'xy', {}, 'xyNote', {}, ...
    'xLine', {}, 'xNote', {}, 'yLine', {}, 'yNote', {});
t0 = datetime('now');
guess = o.centre;
banner(sprintf('Starting: %d z points, around (%.3f, %.3f); %s', nZ, o.centre, mirTxt));

% ---------------- the scans ----------------
for iz = 1:nZ
    if stopped, break; end
    z = o.zPoints(iz);
    r = struct('z', z, 'middle', guess, 'found', false, 'kind', '', 'middleNote', '', 'xy', [], 'xyNote', '', ...
        'xLine', [], 'xNote', '', 'yLine', [], 'yNote', '');
    % 1-2. the xy scan and its middle
    banner(sprintf('z %d of %d (%.3f um): xy scan around (%.3f, %.3f)', iz, nZ, z, guess));
    [X, r.xyNote] = scanRetry(struct('kind', 'xy', 'half', o.xyHalf, 'n', o.xyPoints), guess, z);
    r.xy = X;
    R = greenRingCentre(X.img, X.x, X.y, struct('hint', guess));
    if R.ok && hypot(R.x - o.centre(1), R.y - o.centre(2)) <= o.maxShift
        r.middle = snap([R.x R.y]); r.found = true; r.kind = R.kind;
        r.middleNote = sprintf('%s middle (%.3f, %.3f)', R.kind, r.middle);
    elseif R.ok
        r.middleNote = sprintf(['the %s middle (%.3f, %.3f) is %.2f um from the start point (more than %.1f): ' ...
            'NOT used, the lines go through (%.3f, %.3f)'], R.kind, R.x, R.y, ...
            hypot(R.x - o.centre(1), R.y - o.centre(2)), o.maxShift, guess);
    else
        r.middleNote = sprintf('no middle found (%s): the lines go through (%.3f, %.3f)', R.reason, guess);
    end
    showXY(iz, r, R);
    % 3. the x line and the y line through the middle
    if ~stopped
        banner(sprintf('z %d of %d (%.3f um): x line through (%.3f, %.3f)', iz, nZ, z, r.middle));
        [Lx, r.xNote] = scanRetry(struct('kind', 'line', 'dir', 'x', 'half', o.lineHalf, 'n', o.linePoints), r.middle, z);
        r.xLine = lineInfo(Lx, r.middle(1));
        showLine(iz, 2, r.xLine, 'x', r);
    end
    if ~stopped
        banner(sprintf('z %d of %d (%.3f um): y line through (%.3f, %.3f)', iz, nZ, z, r.middle));
        [Ly, r.yNote] = scanRetry(struct('kind', 'line', 'dir', 'y', 'half', o.lineHalf, 'n', o.linePoints), r.middle, z);
        r.yLine = lineInfo(Ly, r.middle(2));
        showLine(iz, 3, r.yLine, 'y', r);
    end
    rec(end + 1) = r; %#ok<AGROW>
    if r.found, guess = r.middle; end
end

% ---------------- the result ----------------
txt = summaryLines();
res = struct('ok', ~stopped && numel(rec) == nZ && all([rec.found]), 'stopped', stopped, 'z', o.zPoints, ...
    'points', rec, 'shift', [], 'lean', [], 'summary', {txt}, 'mirrors', mirTxt, 'opts', o, 'outDir', '');
if numel(rec) >= 2 && rec(1).found
    res.shift = zeros(numel(rec) - 1, 2); res.lean = res.shift;
    for i = 2:numel(rec)
        res.shift(i - 1, :) = rec(i).middle - rec(1).middle;
        res.lean(i - 1, :) = res.shift(i - 1, :) / (rec(i).z - rec(1).z);
    end
end
if stopped, head = 'STOPPED'; else, head = 'DONE'; end
fprintf('greenTwoZScan %s\n%s\n', head, strjoin(txt, newline));
res.outDir = fullfile(o.outDir, ['greenTwoZ_' stamp('yyyyMMdd_HHmmss')]);
if o.live && isgraphics(V.fig), set(V.banner, 'BackgroundColor', ifelse(stopped, [1 0.88 0.75], [0.85 1 0.85])); end
banner(sprintf('%s. %s   Saved in %s', head, txt{end}, res.outDir));
res.outDir = saveAll(res.outDir);          % (the window is saved with this banner)

% ====================================================================
    function [S, note] = scanRetry(oo, c, z)
        % one scan; empty -> taken again once; then used as it is (marked)
        note = '';
        S = scanOne(oo, c, z);
        if isEmptyScan(S, oo)
            if ~stopped, S = scanOne(oo, c, z); end
            if isEmptyScan(S, oo), note = 'came back empty twice: used as it is';
            else, note = 'came back empty once: taken again'; end
        end
    end

    function S = scanOne(oo, c, z)
        oo.pixelTime = o.pixelTime; oo.fastScan = o.fastScan; oo.autoSave = o.autoSave;
        msg = '';
        try
            if ~isempty(o.scanFcn), S = o.scanFcn(c, z, oo); else, S = labScan(c, z, oo); end
        catch e
            S = struct(); msg = e.message;
        end
        S.err = msg; S.c = c; S.z = z;
        if strcmp(oo.kind, 'line')
            pv = c(1 + strcmp(oo.dir, 'y')) + linspace(-oo.half, oo.half, oo.n);
            if ~isfield(S, 'p') || ~isfield(S, 'pos') || numel(S.p) ~= oo.n || numel(S.pos) ~= oo.n
                S.p = zeros(1, oo.n); S.pos = pv;
            end
            S.p = double(S.p(:)'); S.pos = double(S.pos(:)'); S.dir = oo.dir;
        else
            xv = c(1) + linspace(-oo.half, oo.half, oo.n); yv = c(2) + linspace(-oo.half, oo.half, oo.n);
            if ~isfield(S, 'img') || ~isequal(size(S.img), [oo.n oo.n]), S.img = zeros(oo.n); S.x = xv; S.y = yv; end
            if ~isfield(S, 'x') || numel(S.x) ~= oo.n, S.x = xv; end
            if ~isfield(S, 'y') || numel(S.y) ~= oo.n, S.y = yv; end
            S.img = double(S.img); S.x = double(S.x(:)'); S.y = double(S.y(:)');
        end
    end

    function tf = isEmptyScan(S, oo)
        % all zero, or (xy) more than a fifth of its rows flat (not scanned)
        if strcmp(oo.kind, 'line'), tf = all(S.p == 0);
        else, tf = all(S.img(:) == 0) || mean(std(S.img, 0, 2) == 0) > 0.2;
        end
    end

    function S = labScan(c, z, oo)
        % the lab's stage scanner (as alignGreenLine): a line at z through c,
        % or an xy scan at z around c (rows = y)
        sp = StageScanParams();
        hw = oo.half;
        if strcmp(oo.kind, 'line') && strcmp(oo.dir, 'y')
            sp.from = [c(1), c(2) - hw, z]; sp.to = [c(1), c(2) + hw, z];
            sp.numPoints = [1 oo.n 1]; sp.isFixed = [true false true];
        elseif strcmp(oo.kind, 'line')
            sp.from = [c(1) - hw, c(2), z]; sp.to = [c(1) + hw, c(2), z];
            sp.numPoints = [oo.n 1 1]; sp.isFixed = [false true true];
        else
            sp.from = [c(1) - hw, c(2) - hw, z]; sp.to = [c(1) + hw, c(2) + hw, z];
            sp.numPoints = [oo.n oo.n 1]; sp.isFixed = [false false true];
        end
        sp.fixedPos = [c(1) c(2) z];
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
        else
            xv = sp.getFirstScanAxisVector(); yv = sp.getSecondScanAxisVector();
            nx = numel(xv); ny = numel(yv);
            if isempty(img) || ~isnumeric(img), img = zeros(ny, nx); end
            img = double(img(:, :, 1));
            if isequal(size(img), [nx ny]) && nx ~= ny, img = img'; end     % (rows must be y)
            if ~isequal(size(img), [ny nx]), img = zeros(ny, nx); end
            S = struct('img', img, 'x', double(xv(:))', 'y', double(yv(:))');
        end
    end

    function L = lineInfo(S, m)
        % the light's centre on a line and its balance around m
        p = S.p; pos = S.pos; ne = min(5, floor(numel(p) / 4));
        bg = median([p(1:ne) p(end - ne + 1:end)]);
        A = p - bg; tp = max(A);
        L = struct('p', p, 'pos', pos, 'dir', S.dir, 'z', S.z, 'through', m, 'bg', bg, 'top', tp, ...
            'centre', NaN, 'offset', NaN, 'balance', NaN, 'balanceOk', false, 'err', S.err);
        if tp > 0
            w = A .* (A >= 0.3 * tp);
            L.centre = sum(w .* pos) / sum(w); L.offset = L.centre - m;
        end
        q = greenLineBalance(p, pos, m, struct('W', W));
        L.balance = q.balance; L.balanceOk = q.ok;
    end

    function txt = summaryLines()
        txt = {sprintf('%s | start (%.3f, %.3f) | %s', stamp('yyyy-MM-dd HH:mm:ss'), o.centre, mirTxt)};
        for ii = 1:numel(rec)
            rr = rec(ii);
            ss = sprintf('z %.3f: %s', rr.z, rr.middleNote);
            if ~isempty(rr.xyNote), ss = [ss ' (xy scan ' rr.xyNote ')']; end %#ok<AGROW>
            if ~isempty(rr.xLine), ss = [ss sprintf('; x line: light centre %.3f (%+.3f), balance %+.2f', ...
                    rr.xLine.centre, rr.xLine.offset, rr.xLine.balance)]; end %#ok<AGROW>
            if ~isempty(rr.xNote), ss = [ss ' (x line ' rr.xNote ')']; end %#ok<AGROW>
            if ~isempty(rr.yLine), ss = [ss sprintf('; y line: light centre %.3f (%+.3f), balance %+.2f', ...
                    rr.yLine.centre, rr.yLine.offset, rr.yLine.balance)]; end %#ok<AGROW>
            if ~isempty(rr.yNote), ss = [ss ' (y line ' rr.yNote ')']; end %#ok<AGROW>
            txt{end + 1} = ss; %#ok<AGROW>
        end
        if numel(rec) < 2
            txt{end + 1} = 'Fewer than 2 z points scanned: no shift.';
        end
        for ii = 2:numel(rec)
            dZ = rec(ii).z - rec(1).z; dM = rec(ii).middle - rec(1).middle;
            if rec(1).found && rec(ii).found
                txt{end + 1} = sprintf(['From z %.3f to %.3f (%+.2f um): the middle moved dx %+.3f, dy %+.3f um ' ...
                    '(per um of z: %+.3f, %+.3f).'], rec(1).z, rec(ii).z, dZ, dM, dM / dZ); %#ok<AGROW>
            else
                txt{end + 1} = sprintf('From z %.3f to %.3f: no shift - a middle was not found.', rec(1).z, rec(ii).z); %#ok<AGROW>
            end
        end
    end

    function s = stamp(fmt)
        t1 = t0; t1.Format = fmt; s = char(t1);
    end

    function d = saveAll(d)
        % (d: the folder; '' if it could not be saved)
        try
            if ~exist(d, 'dir'), mkdir(d); end
            result = res;
            save(fullfile(d, 'result.mat'), 'result');
            fid = fopen(fullfile(d, 'summary.txt'), 'w');
            fprintf(fid, '%s\n', txt{:}); fclose(fid);
            if o.live && isgraphics(V.fig), print(V.fig, fullfile(d, 'window.png'), '-dpng', '-r90'); end
        catch e
            warning('greenTwoZScan:save', 'Could not save the results: %s', e.message);
            d = '';
        end
    end

    % ---------------- the window ----------------
    function banner(s)
        if o.live && isgraphics(V.fig), set(V.banner, 'String', s); drawnow; end
    end

    function showXY(i, r, R)
        if ~o.live || ~isgraphics(V.fig), return; end
        ax = V.ax(i, 1); cla(ax);
        imagesc(ax, r.xy.x, r.xy.y, r.xy.img); axis(ax, 'xy', 'image'); colormap(ax, parula); hold(ax, 'on');
        if R.ok && any(strcmp(R.kind, {'ring', 'partial ring'}))
            t = linspace(0, 2 * pi, 90);
            plot(ax, R.x + R.radius * cos(t), R.y + R.radius * sin(t), 'w-', 'LineWidth', 1);
        end
        xl = r.middle(1) + o.lineHalf * [-1 1]; yl = r.middle(2) + o.lineHalf * [-1 1];
        plot(ax, xl, r.middle(2) * [1 1], 'r--', 'LineWidth', 1);       % (the x line)
        plot(ax, r.middle(1) * [1 1], yl, 'm--', 'LineWidth', 1);       % (the y line)
        plot(ax, r.middle(1), r.middle(2), 'r+', 'MarkerSize', 14, 'LineWidth', 2);
        hold(ax, 'off');
        xlim(ax, r.xy.x([1 end])); ylim(ax, r.xy.y([1 end]));
        xlabel(ax, 'x [\mum]'); ylabel(ax, 'y [\mum]');
        if r.found, s2 = sprintf('+ %s middle (%.3f, %.3f)', r.kind, r.middle); else, s2 = 'NO middle found'; end
        title(ax, {sprintf('z %.3f: xy scan', r.z), s2}, 'FontSize', 9);
        drawnow;
    end

    function showLine(i, j, L, dirTxt, r)
        if ~o.live || ~isgraphics(V.fig), return; end
        ax = V.ax(i, j); cla(ax);
        plot(ax, L.pos, L.p, 'k.-'); hold(ax, 'on');
        yl = [0, max(1, max(L.p) * 1.1)];
        plot(ax, L.through * [1 1], yl, 'r--', 'LineWidth', 1.2);
        if isfinite(L.centre), plot(ax, L.centre * [1 1], yl, 'b-', 'LineWidth', 1.2); end
        plot(ax, L.pos([1 end]), L.bg * [1 1], 'k:');
        hold(ax, 'off'); ylim(ax, yl); xlim(ax, L.pos([1 end]));
        xlabel(ax, sprintf('%s [\\mum]', dirTxt)); ylabel(ax, 'kcps');
        if dirTxt == 'x', other = sprintf('y %.3f', r.middle(2)); else, other = sprintf('x %.3f', r.middle(1)); end
        title(ax, {sprintf('%s line at z %.3f, %s (red: the middle)', dirTxt, r.z, other), ...
            sprintf('blue: light centre %+.3f um from the middle; balance %+.2f', ...
            L.offset, L.balance)}, 'FontSize', 9);
        drawnow;
    end

    function doStop()
        stopped = true;
        banner('STOP pressed: stopping after the scan running now ...');
    end

    function onClose(src, ~)
        stopped = true;
        delete(src);
    end
end

function c = snap(c)
c = round(c * 1000) / 1000;
end

function v = ifelse(t, a, b)
if t, v = a; else, v = b; end
end
