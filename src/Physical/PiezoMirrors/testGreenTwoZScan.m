function ok = testGreenTwoZScan()
% testGreenTwoZScan - offline test of greenTwoZScan with a fake scanner: a
% green spot that leans with z (its middle moves ax, ay um per um of z), a
% filled spot near the focus and a ring away from it, on a dark film (16 Dec
% 2026: ~4 kcps) with noise. No hardware, no mirrors.
rng(7);
nPass = 0; nFail = 0;
M = struct('zF', 4905.6, 'x0', 3324.21, 'y0', 733.09, 'ax', 0.20, 'ay', -0.10, 'A', 3000, 'bg', 4, 'noise', 2);
calls = struct('kind', {}, 'dir', {}, 'c', {}, 'z', {});
emptyAt = [];                       % (scan numbers that come back all zero)
outDir = tempname; mkdir(outDir);
common = struct('outDir', outDir, 'scanFcn', @fakeScan, 'live', false);

% ---------------- 0. the code itself: no questions, no mirror moves ----------------
src = fileread(which('greenTwoZScan'));
check(~contains(src, {'moveBy', 'moveTo', 'questdlg', 'uiwait', 'inputdlg', 'answerFcn'}), ...
    'greenTwoZScan has no mirror move and no question in it');

% ---------------- 1. two z points near the focus, starting 0.36 um off ----------------
reset();
o1 = common; o1.zPoints = M.zF + [-0.3 0.3]; o1.centre = [M.x0 + 0.3, M.y0 - 0.2]; o1.live = true;
r1 = greenTwoZScan(o1);
check(r1.ok && numel(r1.points) == 2, sprintf('2 z points scanned, ok (%s)', strjoin(r1.summary, ' | ')));
e1 = midErr(r1);
check(all(e1 < 0.04), sprintf('the middles within 40 nm of the truth (%s nm)', mat2str(round(1000 * e1))));
check(linesThrough(r1), 'the x and y lines go through the middle found at their z');
ce = lineErr(r1);
check(all(ce(:) < 0.04), sprintf('the lines'' light centres within 40 nm of the truth (%s nm)', mat2str(round(1000 * ce(:)'))));
check(~isempty(r1.lean) && all(abs(r1.lean - [M.ax M.ay]) < 0.08), sprintf('the lean %s (true [%.2f %.2f])', ...
    mat2str(round(r1.lean, 3)), M.ax, M.ay));
check(numel(calls) == 6 && all(strcmp({calls.kind}, {'xy', 'line', 'line', 'xy', 'line', 'line'})), ...
    sprintf('per z exactly: xy, x line, y line (%d scans)', numel(calls)));
check(exist(fullfile(r1.outDir, 'window.png'), 'file') && exist(fullfile(r1.outDir, 'result.mat'), 'file') && ...
    exist(fullfile(r1.outDir, 'summary.txt'), 'file'), sprintf('saved window.png, result.mat, summary.txt in %s', r1.outDir));
copyfile(fullfile(r1.outDir, 'window.png'), fullfile(tempdir, 'greenTwoZScan_window.png'));

% ---------------- 2. rings: 1.2 um from the focus ----------------
reset();
o2 = common; o2.zPoints = M.zF + [-1.2 1.2]; o2.centre = [M.x0 - 0.2, M.y0 + 0.25];
r2 = greenTwoZScan(o2);
e2 = midErr(r2);
check(r2.ok && all(e2 < 0.06) && all(contains({r2.points.kind}, 'ring')), sprintf(['rings 1.2 um from the focus: ' ...
    'middles within 60 nm (%s nm; %s)'], mat2str(round(1000 * e2)), strjoin({r2.points.kind}, ', ')));
check(all(abs(r2.lean - [M.ax M.ay]) < 0.06), sprintf('the lean from the rings %s', mat2str(round(r2.lean, 3))));

% ---------------- 3. an xy scan that comes back empty once ----------------
reset(); emptyAt = 1;
r3 = greenTwoZScan(setfield(o1, 'live', false)); %#ok<SFLD>
check(r3.ok && contains(r3.points(1).xyNote, 'empty once') && numel(calls) == 7 && all(midErr(r3) < 0.04), ...
    sprintf('an empty xy scan is taken again, silently (%d scans; "%s")', numel(calls), r3.points(1).xyNote));

% ---------------- 4. the second z: the xy scan empty twice ----------------
reset(); emptyAt = [4 5];
r4 = greenTwoZScan(setfield(o1, 'live', false)); %#ok<SFLD>
check(numel(r4.points) == 2 && ~r4.points(2).found && ~r4.ok && ...
    isequal(r4.points(2).middle, r4.points(1).middle) && contains(r4.summary{end}, 'not found'), ...
    sprintf('empty twice: marked, the lines go through the last middle, the run still ends (%s)', r4.points(2).middleNote));

% ---------------- 5. options ----------------
check(strcmp(threw(struct('scanFcn', @fakeScan, 'live', false)), 'greenTwoZScan:opts'), 'no zPoints: refused');
check(strcmp(threw(setfield(o1, 'stepSize', 3)), 'greenTwoZScan:opts'), 'an unknown option: refused'); %#ok<SFLD>

fprintf('\ntestGreenTwoZScan: %d passed, %d failed (files in %s)\n', nPass, nFail, outDir);
ok = nFail == 0;

% ====================================================================
    function reset()
        calls = struct('kind', {}, 'dir', {}, 'c', {}, 'z', {}); emptyAt = [];
    end

    function m = truthAt(z)
        dz = z - M.zF; m = [M.x0 + M.ax * dz, M.y0 + M.ay * dz];
    end

    function v = light(X, Y, z)
        dz = z - M.zF; m = truthAt(z);
        r = hypot(X - m(1), Y - m(2));
        d = 0.5 * abs(dz); s = 0.2 + 0.05 * abs(dz);            % (a ring of radius d away from the focus)
        v = M.A * exp(-dz ^ 2 / (2 * 2 ^ 2)) * exp(-(r - d) .^ 2 / (2 * s ^ 2));
        v = max(0, M.bg + v + M.noise * randn(size(v)) + 0.02 * sqrt(v) .* randn(size(v)));
    end

    function S = fakeScan(c, z, oo)
        dr = ''; if isfield(oo, 'dir'), dr = oo.dir; end
        calls(end + 1) = struct('kind', oo.kind, 'dir', dr, 'c', c, 'z', z);
        k = numel(calls);
        if strcmp(oo.kind, 'xy')
            xv = c(1) + linspace(-oo.half, oo.half, oo.n); yv = c(2) + linspace(-oo.half, oo.half, oo.n);
            [X, Y] = meshgrid(xv, yv);
            img = light(X, Y, z);
            if ismember(k, emptyAt), img = zeros(size(img)); end
            S = struct('img', img, 'x', xv, 'y', yv);
        else
            u = linspace(-oo.half, oo.half, oo.n);
            if strcmp(oo.dir, 'x'), pos = c(1) + u; p = light(pos, c(2) + 0 * u, z);
            else, pos = c(2) + u; p = light(c(1) + 0 * u, pos, z); end
            if ismember(k, emptyAt), p = zeros(size(p)); end
            S = struct('p', p, 'pos', pos);
        end
    end

    function e = midErr(r)
        e = zeros(1, numel(r.points));
        for i = 1:numel(r.points), e(i) = norm(r.points(i).middle - truthAt(r.points(i).z)); end
    end

    function ce = lineErr(r)
        ce = zeros(numel(r.points), 2);
        for i = 1:numel(r.points)
            t = truthAt(r.points(i).z);
            ce(i, :) = abs([r.points(i).xLine.centre - t(1), r.points(i).yLine.centre - t(2)]);
        end
    end

    function tf = linesThrough(r)
        tf = true;
        for i = 1:numel(r.points)
            L = calls(strcmp({calls.kind}, 'line') & abs([calls.z] - r.points(i).z) < 1e-6);
            tf = tf && ~isempty(L) && all(arrayfun(@(q) norm(q.c - r.points(i).middle) < 1e-9, L));
        end
    end

    function id = threw(oo)
        id = '';
        try, greenTwoZScan(oo); catch e, id = e.identifier; fprintf('  (error as expected: %s)\n', e.message); end
    end

    function check(cond, msg)
        if cond, nPass = nPass + 1; fprintf('  ok    %s\n', msg);
        else, nFail = nFail + 1; fprintf('  FAIL  %s\n', msg); end
    end
end

function v = ifelse(t, a, b)
if t, v = a; else, v = b; end
end
