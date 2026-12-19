function q = scanBeadArrow(z, centre, window, points, pixelTime, scanFcn)
% scanBeadArrow - one xy scan around the bead and its arrow: the middle of
% the shadow (a circle fitted to its edge), the bead (the bright spot
% inside), and the arrow from the middle to the bead (beadArrow). Nothing
% moves except the stage scan.
%
%   q = scanBeadArrow(4961.034, [-1.90 12.60]);              % 2.4 um, 25 x 25 (0.1 um pixels)
%   q = scanBeadArrow(4958.423, [-1.60 12.72], 2.4, 31);     % finer
%
% z (um), centre [x y] (um), window (um, default 2.4), points per side
% (default 25), pixelTime (s, default 0.005). Shows a window and saves
% C:\lab\piezoMirrorCalibration\beadArrow_<time>.png and .mat.
% (scanFcn: tests only - S = scanFcn(centre, z, oo) with S.img, S.xv, S.yv.)

if nargin < 3 || isempty(window), window = 2.4; end
if nargin < 4 || isempty(points), points = 25; end
if nargin < 5 || isempty(pixelTime), pixelTime = 0.005; end
if nargin < 6, scanFcn = []; end
centre = double(centre(:)');
t0 = tic;
if isempty(scanFcn)
    scanner = getObjByName(StageScanner.NAME);
    if isempty(scanner), error('scanBeadArrow:scanner', 'No stage scanner: start the lab setup (Setup.init / the GUI) first.'); end
    stageName = scanner.mStageName;
    stage = getObjByName(stageName);
    sp = StageScanParams();
    hw = window / 2;
    sp.from = [centre(1) - hw, centre(2) - hw, z];
    sp.to = [centre(1) + hw, centre(2) + hw, z];
    sp.numPoints = [points points 1];
    sp.fixedPos = [centre(1) centre(2) z];
    sp.isFixed = [false false true];
    sp.pixelTime = pixelTime;
    sp.continuous = false;
    sp.fastScan = false;
    try, sp.autoSave = logical(stage.scanParams.autoSave); catch, sp.autoSave = false; end
    sp.isMWContrastScan = false;
    scanner.startScan(sp);
    img = scanner.mScan;
    if isempty(img) || ~isnumeric(img) || ~isequal(size(img(:, :, 1)), [points points])
        error('scanBeadArrow:scan', 'The scan came back empty or the wrong size.');
    end
    S = struct('img', double(img(:, :, 1)), 'xv', sp.getFirstScanAxisVector(), 'yv', sp.getSecondScanAxisVector());
else
    S = scanFcn(centre, z, struct('window', [window window], 'points', [points points], 'pixelTime', pixelTime));
end
dur = toc(t0);
img = S.img; xv = double(S.xv(:)'); yv = double(S.yv(:)');
bad = ~isfinite(img) | img <= 0;
if any(bad(:)), warning('scanBeadArrow:bad', '%d of %d pixels are zero or empty (the scanner lost count?)', nnz(bad), numel(img)); end
q = beadArrow(img, xv, yv, struct('hint', centre));
q.z = z; q.window = window; q.points = points; q.duration = dur;

pix = median(diff(xv));
if q.lost
    msg = sprintf('no shadow found (depth %.0f, noise %.0f)', q.depth, q.noise);
elseif q.beadSeen
    msg = sprintf(['middle (%.3f, %.3f) r %.2f um; bead (%.3f, %.3f) - %.0f kcps above its surroundings (needed %.0f); ' ...
        'ARROW (%+.3f, %+.3f) um, length %.3f'], q.c, q.r, q.bead, q.prom, q.promNeed, q.arrow, q.len);
else
    msg = sprintf(['middle (%.3f, %.3f) r %.2f um; NO BEAD SEEN (the brightest spot inside is %.0f kcps above its ' ...
        'surroundings, %.0f needed)'], q.c, q.r, q.prom, q.promNeed);
end
fprintf('scanBeadArrow z %.3f, %.1f um, %d x %d (%.3f um pixels), %.0f s: %s\n', z, window, points, points, pix, dur, msg);

f = figure('Name', 'bead arrow', 'NumberTitle', 'off', 'Color', 'w', 'Position', [100 80 760 720]);
ax = axes(f); hold(ax, 'on');
imagesc(ax, xv, yv, img); axis(ax, 'image'); set(ax, 'YDir', 'normal'); colormap(ax, parula(256));
cb = colorbar(ax); cb.Label.String = 'kcps';
th = linspace(0, 2 * pi, 120);
h = gobjects(0); lab = {};
if ~q.lost
    h(end + 1) = plot(ax, q.edge(:, 1), q.edge(:, 2), 'w.', 'MarkerSize', 7); lab{end + 1} = 'the shadow''s edge (half depth)';
    if any(~q.used)
        h(end + 1) = plot(ax, q.edge(~q.used, 1), q.edge(~q.used, 2), 'wo', 'MarkerSize', 6); lab{end + 1} = 'left out of the fit';
    end
    h(end + 1) = plot(ax, q.c(1) + q.r * cos(th), q.c(2) + q.r * sin(th), 'r-', 'LineWidth', 1.8);
    lab{end + 1} = 'circle fitted to the edge';
    h(end + 1) = plot(ax, q.c(1), q.c(2), 'r+', 'MarkerSize', 16, 'LineWidth', 2); lab{end + 1} = 'its middle';
    if all(isfinite(q.bead))
        if q.beadSeen, mk = 'kx'; lb = 'the bead'; else, mk = 'mx'; lb = 'brightest spot inside (not enough for a bead)'; end
        h(end + 1) = plot(ax, q.bead(1), q.bead(2), mk, 'MarkerSize', 16, 'LineWidth', 3); lab{end + 1} = lb;
        if q.beadSeen
            h(end + 1) = quiver(ax, q.c(1), q.c(2), q.arrow(1), q.arrow(2), 0, 'k', 'LineWidth', 2, 'MaxHeadSize', 0.6);
            lab{end + 1} = 'the arrow';
        end
    end
end
xlim(ax, [min(xv) max(xv)]); ylim(ax, [min(yv) max(yv)]);
xlabel(ax, 'x [\mum]'); ylabel(ax, 'y [\mum]');
title(ax, {sprintf('z %.3f um, %d x %d, %.3f um pixels', z, points, points, pix), msg}, 'FontSize', 10, ...
    'FontWeight', 'normal', 'Interpreter', 'none');
if ~isempty(h), legend(ax, h, lab, 'Location', 'southoutside', 'FontSize', 9); end
outDir = 'C:\lab\piezoMirrorCalibration';
if isempty(scanFcn) && isfolder(outDir)
    base = fullfile(outDir, ['beadArrow_' datestr(now, 'yyyymmdd_HHMMSS')]);
    try
        exportgraphics(f, [base '.png'], 'Resolution', 100);
        save([base '.mat'], 'q', 'img', 'xv', 'yv', 'z', 'centre', 'window', 'points', 'pixelTime');
        fprintf('saved %s.png / .mat\n', base);
    catch e
        fprintf('(not saved: %s)\n', e.message);
    end
end
end
