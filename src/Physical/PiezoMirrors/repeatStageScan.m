function R = repeatStageScan(centre, n, opts)
% REPEATSTAGESCAN  The same yz (or xz / xy) scan n times, each checked for
% the sideways jump of the picture (rowJump), for the 17 Dec 2026 test of
% the stage's "forced slip" (ClassMCS2.scanForcedSlipOff).
%
%   R = repeatStageScan([x y z], 5)
%   R = repeatStageScan([x y z], 5, struct('kind', 'xz'))
%
% Same scan as alignStedTilt: slow (not fast), 25 x 25 points, 5 ms a
% point, yz / xz 3 x 4.5 um, xy 4.4 x 4.4 um, around centre (um). Nothing
% else moves: no mirror, the window stays where it is.
% After each scan it prints the jump (line, size) or "no jump", the
% number of zero points, and the bead's place before and after the jump.
% Every scan is saved in outDir\stageScan_<time>\scan_NN.mat with the
% stage's forced-slip setting; R lists them (R.T, a table).
%
% opts: kind 'yz', window [3 4.5] (xy [4.4 4.4]), points 25, pixelTime
% 0.005, pause_s 0 (between scans), autoSave false (the GUI's autosave as
% well), outDir 'C:\lab\piezoMirrorCalibration', stageName '' (the GUI's),
% scanFcn [] (tests: S = scanFcn(kind, centre, oo) with S.img, S.a, S.b).
% Ctrl+C stops it; the scans so far are saved.

if nargin < 2 || isempty(n), n = 5; end
if nargin < 3, opts = struct(); end
o = struct('kind', 'yz', 'window', [], 'points', 25, 'pixelTime', 0.005, 'pause_s', 0, ...
    'autoSave', false, 'outDir', 'C:\lab\piezoMirrorCalibration', 'stageName', '', 'scanFcn', []);
fn = fieldnames(opts);
for i = 1:numel(fn)
    if ~isfield(o, fn{i}), error('repeatStageScan:opts', 'Unknown option "%s".', fn{i}); end
    o.(fn{i}) = opts.(fn{i});
end
if ~isnumeric(centre) || numel(centre) ~= 3, error('repeatStageScan:centre', 'centre = [x y z] in um.'); end
centre = centre(:)';
if ~ismember(o.kind, {'xy', 'xz', 'yz'}), error('repeatStageScan:kind', 'kind: ''yz'', ''xz'' or ''xy''.'); end
if isempty(o.window), if strcmp(o.kind, 'xy'), o.window = [4.4 4.4]; else, o.window = [3 4.5]; end, end
if isscalar(o.window), o.window = [1 1] * o.window; end
if isscalar(o.points), o.points = [1 1] * o.points; end

% ---------------- scanner and stage ----------------
scanner = []; stageName = ''; slip = NaN;
if isempty(o.scanFcn)
    scanner = getObjByName(StageScanner.NAME);
    if isempty(scanner), error('repeatStageScan:scanner', 'No stage scanner: run main first.'); end
    stageName = o.stageName;
    if isempty(stageName), stageName = scanner.mStageName; end
    if (isempty(stageName) || (isnumeric(stageName) && isnan(stageName))) && ~isempty(getObjByName(ClassMCS2.NAME))
        stageName = ClassMCS2.NAME;
    end
    if isempty(stageName) || (isnumeric(stageName) && isnan(stageName))
        error('repeatStageScan:stage', 'No stage selected: choose the stage in the GUI (or give stageName).');
    end
    st = getObjByName(ClassMCS2.NAME);
    if ~isempty(st) && isprop(st, 'scanForcedSlipOff'), slip = st.scanForcedSlipOff; end
end

runDir = fullfile(o.outDir, ['stageScan_' datestr(now, 'yyyymmdd_HHMMSS')]);
mkdir(runDir);
fprintf('\n%d x the same %s scan around x %.3f y %.3f z %.3f um, %g x %g um, %d x %d points, %g ms\n', n, o.kind, centre, ...
    o.window, o.points, 1e3 * o.pixelTime);
if isnan(slip)
    fprintf('stage forced-slip setting: unknown (old stage code: restart MATLAB / main)\n');
elseif slip
    fprintf('stage: scanForcedSlipOff = true (as always: no forced slip on the scan axis)\n');
else
    fprintf('stage: scanForcedSlipOff = false (TEST: the scan axis may slip before each target)\n');
end
fprintf('saved in %s\n\n', runDir);

fig = figure('Name', sprintf('repeatStageScan %s', o.kind), 'NumberTitle', 'off', 'Color', 'w');
rows = cell(0, 1);
for k = 1:n
    t0 = now; tic;
    S = doScan();
    dur = toc;
    img = S.img; nz = nnz(~(img > 0));
    I2 = img; if nz > 0 && any(img(:) > 0), I2(~(I2 > 0)) = median(img(img > 0)); end
    J = rowJump(I2, S.a, S.b);
    [pre, post] = beadPlace(I2, S.a, J);
    if J.found
        msg = sprintf('JUMP %+.2f um in %s at line %d of %d (%s %.2f -> %.2f)', J.shift, o.kind(1), J.row + 1, numel(S.b), ...
            o.kind(2), J.b(1), J.b(2));
    else
        msg = 'no jump';
    end
    fprintf('scan %d  %s  %4.1f s  zeros %3d  %-52s bead %s: %.3f before, %.3f after\n', k, datestr(t0, 'HH:MM:SS'), dur, nz, ...
        msg, o.kind(1), pre, post);
    scanForcedSlipOff = slip; a = S.a; b = S.b; kind = o.kind; jump = J;
    save(fullfile(runDir, sprintf('scan_%02d.mat', k)), 'img', 'a', 'b', 'kind', 'centre', 'scanForcedSlipOff', 'jump', 't0', 'dur');
    rows{end + 1, 1} = {k, datestr(t0, 'HH:MM:SS'), dur, nz, J.found, J.row + 1, J.shift, pre, post, slip}; %#ok<AGROW>
    saveTable();                                    % after every scan, so Ctrl+C keeps them
    if isvalid(fig)
        figure(fig); clf(fig);
        imagesc(S.a, S.b, img); axis image xy; colorbar; hold on;
        if J.found, plot(S.a([1 end]), [1 1] * mean(J.b), 'w--', 'LineWidth', 1.5); end
        title(sprintf('scan %d of %d: %s, %d zeros', k, n, msg, nz), 'Interpreter', 'none');
        xlabel([o.kind(1) ' (um)']); ylabel([o.kind(2) ' (um)']); drawnow;
    end
    if k < n && o.pause_s > 0, pause(o.pause_s); end
end
R.runDir = runDir; R.scanForcedSlipOff = slip;
R.T = makeTable();
nj = nnz(R.T.jump);
fprintf('\n%d of %d scans with a jump (scanForcedSlipOff = %s)\n', nj, height(R.T), mat2str(slip));

    function S = doScan()
        oo = struct('window', o.window, 'points', o.points, 'pixelTime', o.pixelTime);
        if ~isempty(o.scanFcn), S = o.scanFcn(o.kind, centre, oo); return; end
        sp = StageScanParams();
        hw = o.window / 2; c = centre;
        switch o.kind
            case 'xy'
                sp.from = [c(1) - hw(1), c(2) - hw(2), c(3)]; sp.to = [c(1) + hw(1), c(2) + hw(2), c(3)];
                sp.numPoints = [o.points(1) o.points(2) 1]; sp.isFixed = [false false true];
            case 'xz'
                sp.from = [c(1) - hw(1), c(2), c(3) - hw(2)]; sp.to = [c(1) + hw(1), c(2), c(3) + hw(2)];
                sp.numPoints = [o.points(1) 1 o.points(2)]; sp.isFixed = [false true false];
            case 'yz'
                sp.from = [c(1), c(2) - hw(1), c(3) - hw(2)]; sp.to = [c(1), c(2) + hw(1), c(3) + hw(2)];
                sp.numPoints = [1 o.points(1) o.points(2)]; sp.isFixed = [true false false];
        end
        sp.fixedPos = c; sp.pixelTime = o.pixelTime; sp.continuous = false; sp.fastScan = false;
        sp.autoSave = o.autoSave; sp.isMWContrastScan = false;
        if ~isequal(scanner.mStageName, stageName), scanner.switchTo(stageName); end
        scanner.startScan(sp);
        im = scanner.mScan;
        a_ = sp.getFirstScanAxisVector(); b_ = sp.getSecondScanAxisVector();
        if isempty(im) || ~isnumeric(im) || ~isequal(size(im(:, :, 1)), [numel(b_) numel(a_)])
            im = zeros(numel(b_), numel(a_));
        end
        S = struct('img', double(im(:, :, 1)), 'a', a_(:)', 'b', b_(:)');
    end

    function T = makeTable()
        if isempty(rows)
            T = table(); return;
        end
        C = vertcat(rows{:});
        T = cell2table(C, 'VariableNames', {'scan', 'time', 'duration_s', 'zeros', 'jump', 'jumpLine', 'shift_um', ...
            'beadBefore_um', 'beadAfter_um', 'scanForcedSlipOff'});
    end

    function saveTable()
        T = makeTable();
        if ~isempty(T), writetable(T, fullfile(runDir, 'scans.csv')); end
    end
end

function [pre, post] = beadPlace(img, a, J)
% the bead's centre along a, in the bright lines before and after the jump
D = max(img - median(img(:)), 0); pk = max(D(:));
cen = nan(size(img, 1), 1);
for k = 1:size(img, 1)
    if pk > 0 && max(D(k, :)) >= 0.5 * pk, cen(k) = sum(a .* D(k, :)) / sum(D(k, :)); end
end
if J.found
    pre = median(cen(1:J.row), 'omitnan'); post = median(cen(J.row + 1:end), 'omitnan');
else
    pre = median(cen, 'omitnan'); post = NaN;
end
end
