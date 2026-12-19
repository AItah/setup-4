function res = centreStedBead(opts)
% centreStedBead - bring the gold bead to the middle of its shadow's circle
% at both z planes (STED alignment, phase 2, the xy arrow; 3 Dec 2026).
%
%   res = centreStedBead(struct('zPlanes', [4958.423 4961.034], 'centre', [-1.60 12.72]));
%
% Each xy scan (2.4 um, 25 x 25, around the shadow) gives the middle of the
% circle fitted to the shadow's edge and the bead (the bright spot inside):
% the arrow = bead - middle (beadArrow). Plane A moves sted2, plane B sted1,
% x and y TOGETHER, toward arrow (0, 0):
%   - the direction from the mirrors' known directions (knownDir: +1 = a +
%     step moves the bead toward -, so the arrow goes down); no probe moves.
%   - the size from the json calibration (urad) and umPerUrad, the arrow's
%     um per urad of tilt, learned from every move; moveFrac (0.8) of the
%     way, minStep..maxStep steps per axis (30..160 - more than before).
%   - a move that clearly moves the arrow the wrong way on an axis (twice,
%     or by more than 0.1 um once) flips that axis's direction (said so).
% A plane is done when the arrow is within tol (0.05 um) and a repeat scan
% at the same place agrees: then the next plane. Rounds of A, B until a
% whole round needs no move at either plane (at most maxRounds).
%
% HALTS (the mirrors stay where they are):
%   - the BEAD too dark: it stands out above its surroundings less than
%     beadFloor (25%) of the plane's first scan, or it is not seen on two
%     scans in a row - increase the laser power and run the same command
%     again. (The surface level does not count: the user, 3 Dec 2026.)
%   - no shadow, the shadow jumped (another bead?), the scanner failing;
%   - STOP in the window.
% Every halt prints how to undo the run (json calibration, open loop).
%
% Options (struct): zPlanes [zA zB] (required); centre [x y] or [xA yA; xB yB]
% (um, the bead; default: the stage's xy scan middle is not known - give it);
% planeMirrors {'sted2','sted1'}; window 2.4; points 25; pixelTime 0.005;
% tol 0.05 (um); knownDir struct('sted1',[1 1],'sted2',[1 1]); umPerUrad
% 0.001; moveFrac 0.8; minStep 30; maxStep 160; maxMoves 12 (per plane
% visit); maxTravel 1000 (steps per axis from the visit's start); maxRounds
% 4; beadFloor 0.25; maxJump 0.5 (um); scanRetries 2; settle_s 0.2; live
% true; outDir 'C:\lab\piezoMirrorCalibration'; json; stageName;
% scanFcn (tests: S = scanFcn(c, z, oo) with S.img, S.xv, S.yv).
%
% res.stopReason, res.aligned, res.planes (one per visit), res.tilt (urad
% per mirror from the run's start), res.undo (moveBy steps), res.outDir.

if nargin < 1, opts = struct(); end
o = defaults(opts);
planeName = {'A', 'B'};

% ---------------- mirrors ----------------
names = {'sted1', 'sted2'};
inst = PiezoMirrors.getInstanceIfExists();
if isempty(inst)
    PiezoMirrors.init(o.json, names);
end
mir = {PiezoMirrors.get(o.planeMirrors{1}), PiezoMirrors.get(o.planeMirrors{2})};
cnt0 = struct('sted1', PiezoMirrors.get('sted1').getPosition(), 'sted2', PiezoMirrors.get('sted2').getPosition());
tilt = struct('sted1', [0 0], 'sted2', [0 0]);          % urad from the run's start (json calibration)
kd = o.knownDir;                                          % (may flip during the run)
gain = struct('sted1', o.umPerUrad * [1 1], 'sted2', o.umPerUrad * [1 1]);   % um of arrow per urad (learned)
wrongN = struct('sted1', [0 0], 'sted2', [0 0]);

% ---------------- scanner ----------------
scanner = []; stageName = '';
if isempty(o.scanFcn)
    scanner = getObjByName(StageScanner.NAME);
    if isempty(scanner)
        error('centreStedBead:scanner', 'No stage scanner: start the lab setup (Setup.init / the GUI) in this MATLAB first.');
    end
    stageName = o.stageName;
    if isempty(stageName), stageName = scanner.mStageName; end
end

% ---------------- output ----------------
runDir = '';
if ~isempty(o.outDir)
    runDir = fullfile(o.outDir, ['stedCentre_' datestr(now, 'yyyymmdd_HHMMSS')]);
    mkdir(runDir);
end
csvRows = {};
runLog = {};
stopFlag = false;
V = [];
if o.live, V = makeView(); end
say(sprintf('==== centreStedBead %s ====', datestr(now, 'yyyy-mm-dd HH:MM:SS')));
say(sprintf(['plane A z %.3f (%s), plane B z %.3f (%s); scans %.1f um, %d x %d, %g ms/px; tol %.3f um; steps %d..%d; ' ...
    'directions sted1 %s, sted2 %s; start counters sted1 %s, sted2 %s'], o.zPlanes(1), mir{1}.name, o.zPlanes(2), ...
    mir{2}.name, o.window, o.points, o.points, 1000 * o.pixelTime, o.tol, o.minStep, o.maxStep, mat2str(kd.sted1), ...
    mat2str(kd.sted2), mat2str(cnt0.sted1), mat2str(cnt0.sted2)));


% ---------------- the rounds ----------------
cen = o.centre;
promRef = [NaN NaN];     % the bead's brightness above its surroundings, the plane's first scan
haltWhy = ''; tooDark = false;
visits = struct('round', {}, 'plane', {}, 'mirror', {}, 'arrowStart', {}, 'arrowEnd', {}, 'moves', {}, 'done', {}, ...
    'why', {}, 'tiltEnd', {});
hst = struct('plane', [], 'len', [], 'prom', [], 'scan', []);
nScans = 0;
aligned = false; stopReason = '';
for rnd = 1:o.maxRounds
    movedAny = false; doneAll = true;
    for plane = 1:2
        vis = centrePlane(plane, rnd);
        visits(end + 1) = vis; %#ok<AGROW>
        if ~isempty(haltWhy), break; end
        movedAny = movedAny || vis.moves > 0;
        doneAll = doneAll && vis.done;
    end
    if ~isempty(haltWhy), stopReason = haltWhy; break; end
    if doneAll && ~movedAny
        aligned = true;
        stopReason = sprintf('aligned: in round %d the bead was in the middle at both planes without a move', rnd);
        break
    end
    if rnd == o.maxRounds
        stopReason = sprintf('maxRounds = %d done (the last round still moved a mirror)', o.maxRounds);
    end
end

% ---------------- the end ----------------
undo = struct();
for mn = names
    mm = PiezoMirrors.get(mn{1});
    undo.(mn{1}) = [mm.stepsForAngle(1, -tilt.(mn{1})(1)), mm.stepsForAngle(2, -tilt.(mn{1})(2))];
end
say(sprintf('STOPPED: %s', stopReason));
if tooDark
    say('>>> TOO DARK: INCREASE THE LASER POWER, then run the same command again (the mirrors are where they stopped). <<<');
end
for mn = names
    say(sprintf('%s: tilt from the run''s start x %+.0f, y %+.0f urad; counters %s -> %s; to undo: PiezoMirrors.get(''%s'').moveBy(%s)', ...
        mn{1}, tilt.(mn{1}), mat2str(cnt0.(mn{1})), mat2str(PiezoMirrors.get(mn{1}).getPosition()), mn{1}, ...
        mat2str(undo.(mn{1}))));
end
say(sprintf('directions at the end: sted1 %s, sted2 %s; um per urad learned: sted1 [%.4f %.4f], sted2 [%.4f %.4f]', ...
    mat2str(kd.sted1), mat2str(kd.sted2), gain.sted1, gain.sted2));
if ~isempty(V) && isvalid(V.f), V.status.String = ['STOPPED: ' stopReason]; drawnow; end

res = struct('stopReason', stopReason, 'aligned', aligned, 'tooDark', tooDark, 'planes', {visits}, 'tilt', tilt, ...
    'undo', undo, 'knownDir', kd, 'umPerUrad', gain, 'outDir', runDir, 'nScans', nScans, 'log', {runLog}, 'hist', hst);
if ~isempty(runDir)
    try
        fid = fopen(fullfile(runDir, 'summary.txt'), 'w'); fprintf(fid, '%s\n', runLog{:}); fclose(fid);
        fid = fopen(fullfile(runDir, 'scans.csv'), 'w');
        fprintf(fid, ['scan,time,round,plane,mirror,kind,cntX,cntY,tiltX_urad,tiltY_urad,middleX,middleY,radius,' ...
            'beadX,beadY,beadSeen,arrowX_um,arrowY_um,length_um,surface_kcps,depth,beadProm,note\n']);
        fprintf(fid, '%s\n', csvRows{:}); fclose(fid);
        if ~isempty(V) && isvalid(V.f), exportgraphics(V.f, fullfile(runDir, 'centre.png'), 'Resolution', 90); end
        save(fullfile(runDir, 'result.mat'), 'res', '-v7');
        fprintf('saved in %s\n', runDir);
    catch e
        fprintf('(not all saved: %s)\n', e.message);
    end
end

% =====================================================================
    function vis = centrePlane(plane, rnd)
        m = mir{plane}; mn = m.name; z = o.zPlanes(plane);
        vis = struct('round', rnd, 'plane', planeName{plane}, 'mirror', mn, 'arrowStart', [NaN NaN], ...
            'arrowEnd', [NaN NaN], 'moves', 0, 'done', false, 'why', '', 'tiltEnd', [NaN NaN]);
        say(sprintf('-- round %d, plane %s (z %.3f): %s x and y --', rnd, planeName{plane}, z, mn));
        cntV = m.getPosition();
        q = scanChecked(plane, 'start', '');
        if isempty(q), finish(); return; end
        vis.arrowStart = q.arrow;
        best = q.len; noGain = 0;
        while true
            if q.len <= o.tol
                q2 = scanChecked(plane, 'repeat', sprintf('repeat: arrow within %.3f? (before: %.3f)', o.tol, q.len));
                if isempty(q2), finish(); return; end
                if q2.len <= o.tol
                    vis.done = true;
                    vis.why = sprintf('the bead in the middle: arrow %.3f, then %.3f um (within %.3f)', q.len, q2.len, o.tol);
                    q = q2; finish(); return
                end
                say(sprintf('   not confirmed (arrow %.3f um on the repeat): on', q2.len));
                q = q2;
            end
            if vis.moves >= o.maxMoves
                vis.why = sprintf('not in the middle after %d moves', o.maxMoves); finish(); return
            end
            % the move: x and y together, by the known directions and the learned um per urad
            dth = [0 0]; nv = [0 0];
            for k = 1:2
                if abs(q.arrow(k)) <= o.tol / 2, continue; end
                dth(k) = o.moveFrac * kd.(mn)(k) * q.arrow(k) / gain.(mn)(k);
                nv(k) = m.stepsForAngle(k, dth(k));
                if abs(nv(k)) < o.minStep, nv(k) = sign(dth(k)) * o.minStep; end
            end
            if max(abs(nv)) > o.maxStep, nv = round(nv * o.maxStep / max(abs(nv))); end
            cntNow = m.getPosition() - cntV;
            for k = 1:2
                nv(k) = max(-o.maxTravel - cntNow(k), min(o.maxTravel - cntNow(k), round(nv(k))));
            end
            if all(nv == 0)
                vis.why = sprintf('at the travel limit (%d steps from this visit''s start)', o.maxTravel); finish(); return
            end
            say(sprintf('   arrow (%+.3f, %+.3f) um: %s moves %+d / %+d steps (x / y)', q.arrow, mn, nv));
            moveMirror(m, nv);
            vis.moves = vis.moves + 1;
            qN = scanChecked(plane, 'move', sprintf('after %s %+d / %+d', mn, nv), q.c, sum(abs(nv)));
            if isempty(qN)
                say(sprintf('   (the last move only, to undo: PiezoMirrors.get(''%s'').moveBy(%s))', mn, mat2str(-nv)));
                finish(); return
            end
            learn(mn, nv, q.arrow, qN.arrow);
            q = qN;
            if q.len < 0.9 * best, best = q.len; noGain = 0; else, noGain = noGain + 1; end
            if noGain >= 3 && q.len > o.tol
                vis.why = 'the arrow did not get shorter in 3 moves'; finish(); return
            end
        end

        function finish()
            if ~isempty(q) && isstruct(q), vis.arrowEnd = q.arrow; end
            vis.tiltEnd = tilt.(mn);
            if isempty(vis.why) && ~isempty(haltWhy), vis.why = haltWhy; end
            say(sprintf('   plane %s: arrow (%+.3f, %+.3f) -> (%+.3f, %+.3f) um, %d move(s); %s', planeName{plane}, ...
                vis.arrowStart, vis.arrowEnd, vis.moves, vis.why));
        end
    end

    function learn(mn, nv, a0, a1)
        % per axis: the arrow's change against the move. The same sign as
        % expected: um per urad updated; clearly the other way: the
        % direction flips (twice in a row, or > 0.1 um at once)
        m = PiezoMirrors.get(mn);
        for k = 1:2
            if nv(k) == 0, continue; end
            dTh = m.angleForSteps(k, nv(k));
            pred = -kd.(mn)(k) * gain.(mn)(k) * dTh;
            obs = a1(k) - a0(k);
            if ~isfinite(obs) || abs(obs) < o.noiseA, continue; end
            if sign(obs) == sign(pred)
                gNew = abs(obs) / abs(dTh);
                gain.(mn)(k) = min(max(sqrt(gain.(mn)(k) * gNew), o.umPerUrad / 5), o.umPerUrad * 5);
                wrongN.(mn)(k) = 0;
            else
                wrongN.(mn)(k) = wrongN.(mn)(k) + 1;
                if wrongN.(mn)(k) >= 2 || abs(obs) >= 0.1
                    kd.(mn)(k) = -kd.(mn)(k); wrongN.(mn)(k) = 0;
                    say(sprintf(['   !! %s %s moved the bead the other way (arrow %+.3f um after %+d steps): its direction ' ...
                        'is now %+d'], mn, char('w' + k), obs, nv(k), kd.(mn)(k)));
                end
            end
        end
    end

    function moveMirror(m, nv)
        nv = round(nv);
        if all(nv == 0), return; end
        m.moveBy(nv);
        for k = 1:2
            if nv(k) ~= 0, tilt.(m.name)(k) = tilt.(m.name)(k) + m.angleForSteps(k, nv(k)); end
        end
        if o.settle_s > 0, pause(o.settle_s); end
    end

    function q = scanChecked(plane, kind, note, cPrev, stepsMoved)
        % one xy scan at the plane with every guard; [] = halted (haltWhy set)
        if nargin < 4, cPrev = []; stepsMoved = 0; end
        q = [];
        if stopNow(), return; end
        z = o.zPlanes(plane); c = cen(plane, :);
        recentred = false; missed = 0; lost = 0;
        while true
            q = scanOnce(c, z);
            if stopNow(), q = []; return; end
            if isempty(q), halt('the xy scan came back incomplete %d times in a row (the lab scanner)', o.scanRetries + 1); return; end
            if q.lost
                lost = lost + 1;
                if lost >= 2, halt('no bead shadow in the xy scan at plane %s (z %.3f)', planeName{plane}, z); q = []; return; end
                continue
            end
            if norm(q.c - c) > 0.6 && ~recentred
                recentred = true; c = q.c; continue        % (the whole circle in the window)
            end
            if ~isempty(cPrev) && norm(q.c - cPrev) > o.maxJump + 0.002 * stepsMoved
                logRow(plane, kind, q, 'jump');
                halt('the shadow jumped %.2f um after the move (another bead?)', norm(q.c - cPrev)); q = []; return
            end
            if ~q.beadSeen
                missed = missed + 1;
                logRow(plane, kind, q, 'bead not seen');
                if missed >= 2
                    tooDark = true;
                    halt(['the bead is not seen at plane %s on 2 scans in a row (it stands out %.0f, %.0f needed) - too ' ...
                        'dark: increase the laser power'], planeName{plane}, q.prom, q.promNeed); q = []; return
                end
                continue
            end
            % the bead's own brightness (how much it stands out above its
            % surroundings), not the surface: against the plane's first scan
            if ~isfinite(promRef(plane)), promRef(plane) = q.prom; end
            if q.prom < o.beadFloor * promRef(plane)
                logRow(plane, kind, q, 'bead too dark');
                tooDark = true;
                halt(['TOO DARK at plane %s: the bead stands out %.0f kcps, %.0f%% of its first scan (%.0f) - increase ' ...
                    'the laser power'], planeName{plane}, q.prom, 100 * q.prom / promRef(plane), promRef(plane));
                q = []; return
            end
            break
        end
        cen(plane, :) = q.c;
        logRow(plane, kind, q, note);
        say(sprintf('   scan %d (%s): middle (%.3f, %.3f) r %.2f, bead (%.3f, %.3f): ARROW (%+.3f, %+.3f) um, length %.3f; bead %.0f, surface %.0f kcps', ...
            nScans, kind, q.c, q.r, q.bead, q.arrow, q.len, q.prom, q.bg));
        hst.plane(end + 1) = plane; hst.len(end + 1) = q.len; hst.prom(end + 1) = q.prom; hst.scan(end + 1) = nScans;
        showView(plane, q);
    end

    function q = scanOnce(c, z)
        % one scan (retried when incomplete), analysed by beadArrow; [] = failed
        q = [];
        for t = 1:(1 + o.scanRetries)
            if stopNow(), return; end
            oo = struct('window', [o.window o.window], 'points', [o.points o.points], 'pixelTime', o.pixelTime);
            try
                if ~isempty(o.scanFcn), S = o.scanFcn(c, z, oo); else, S = labScan(c, z, oo); end
            catch e
                fprintf('   (scan failed: %s)\n', e.message); continue
            end
            nScans = nScans + 1;
            img = double(S.img(:, :, 1));
            bad = ~isfinite(img) | img <= 0;
            if any(bad(:)) || ~isequal(size(img), [o.points o.points]), continue; end
            q = beadArrow(img, S.xv, S.yv, struct('hint', c));
            q.img = img; q.xv = double(S.xv(:)'); q.yv = double(S.yv(:)');
            return
        end
    end

    function S = labScan(c, z, oo)
        sp = StageScanParams();
        hw = oo.window / 2;
        sp.from = [c(1) - hw(1), c(2) - hw(2), z];
        sp.to = [c(1) + hw(1), c(2) + hw(2), z];
        sp.numPoints = [oo.points(1) oo.points(2) 1];
        sp.fixedPos = [c(1) c(2) z];
        sp.isFixed = [false false true];
        sp.pixelTime = oo.pixelTime;
        sp.continuous = false;
        sp.fastScan = false;
        sp.autoSave = false;
        sp.isMWContrastScan = false;
        if ~isempty(stageName) && ~isequal(scanner.mStageName, stageName), scanner.switchTo(stageName); end
        scanner.startScan(sp);
        img = scanner.mScan;
        if isempty(img) || ~isnumeric(img), img = zeros(oo.points(2), oo.points(1)); end
        S = struct('img', double(img(:, :, 1)), 'xv', sp.getFirstScanAxisVector(), 'yv', sp.getSecondScanAxisVector());
    end

    function halt(fmt, varargin)
        haltWhy = sprintf(fmt, varargin{:});
        say(['   HALT: ' haltWhy]);
    end

    function tf = stopNow()
        if ~isempty(V) && isvalid(V.f), drawnow; end
        tf = ~isempty(haltWhy);
        if ~tf && stopFlag
            haltWhy = 'STOP pressed - the mirrors stay where they are'; say(['   ' haltWhy]); tf = true;
        end
    end

    function say(s)
        fprintf('%s\n', s);
        runLog{end + 1} = s;
        if ~isempty(V) && isvalid(V.f), V.status.String = strtrim(s); drawnow limitrate; end
    end

    function logRow(plane, kind, q, note)
        m = mir{plane}; cnt = m.getPosition();
        csvRows{end + 1} = sprintf('%d,%s,%d,%s,%s,%s,%d,%d,%.1f,%.1f,%.4f,%.4f,%.3f,%.4f,%.4f,%d,%.4f,%.4f,%.4f,%.1f,%.1f,%.1f,"%s"', ...
            nScans, datestr(now, 'HH:MM:SS'), rnd, planeName{plane}, m.name, kind, cnt, tilt.(m.name), q.c, q.r, q.bead, ...
            q.beadSeen, q.arrow, q.len, q.bg, q.depth, q.prom, strrep(note, '"', ''''));
    end

    % ---------------- the window ----------------
    function Vw = makeView()
        Vw.f = figure('Name', 'STED: bead to the middle (centreStedBead)', 'NumberTitle', 'off', 'Color', 'w', ...
            'Position', [80 80 1150 620]);
        Vw.ax = axes(Vw.f, 'Position', [0.05 0.17 0.42 0.75]);
        Vw.ax2 = axes(Vw.f, 'Position', [0.56 0.57 0.41 0.35]);
        Vw.ax3 = axes(Vw.f, 'Position', [0.56 0.17 0.41 0.30]);
        Vw.status = uicontrol(Vw.f, 'Style', 'text', 'Units', 'normalized', 'Position', [0.02 0.01 0.84 0.08], ...
            'HorizontalAlignment', 'left', 'BackgroundColor', 'w', 'FontSize', 10, 'String', 'starting');
        uicontrol(Vw.f, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.88 0.02 0.10 0.06], ...
            'String', 'STOP', 'FontWeight', 'bold', 'ForegroundColor', [0.8 0 0], 'Callback', @(~, ~) pressStop());
    end

    function pressStop()
        stopFlag = true;
    end

    function showView(plane, q)
        if isempty(V) || ~isvalid(V.f), return; end
        ax = V.ax; cla(ax); hold(ax, 'on');
        imagesc(ax, q.xv, q.yv, q.img); axis(ax, 'image'); set(ax, 'YDir', 'normal'); colormap(ax, parula(256));
        th = linspace(0, 2 * pi, 100);
        plot(ax, q.c(1) + q.r * cos(th), q.c(2) + q.r * sin(th), 'r-', 'LineWidth', 1.5);
        plot(ax, q.c(1), q.c(2), 'r+', 'MarkerSize', 14, 'LineWidth', 2);
        plot(ax, q.c(1) + o.tol * cos(th), q.c(2) + o.tol * sin(th), 'w:', 'LineWidth', 1);
        plot(ax, q.bead(1), q.bead(2), 'kx', 'MarkerSize', 14, 'LineWidth', 2.5);
        quiver(ax, q.c(1), q.c(2), q.arrow(1), q.arrow(2), 0, 'k', 'LineWidth', 2, 'MaxHeadSize', 0.6);
        xlim(ax, [min(q.xv) max(q.xv)]); ylim(ax, [min(q.yv) max(q.yv)]);
        xlabel(ax, 'x [\mum]'); ylabel(ax, 'y [\mum]');
        title(ax, sprintf('plane %s (%s): arrow (%+.3f, %+.3f) um, %.3f', planeName{plane}, mir{plane}.name, q.arrow, q.len), ...
            'FontWeight', 'normal');
        cP = {[0 0.45 0.74], [0.85 0.33 0.1]};
        cla(V.ax2); hold(V.ax2, 'on'); grid(V.ax2, 'on');
        cla(V.ax3); hold(V.ax3, 'on'); grid(V.ax3, 'on');
        for p = 1:2
            s = hst.plane == p;
            if any(s)
                plot(V.ax2, hst.scan(s), hst.len(s), '-o', 'Color', cP{p}, 'MarkerFaceColor', cP{p}, 'MarkerSize', 4);
                plot(V.ax3, hst.scan(s), hst.prom(s), '-o', 'Color', cP{p}, 'MarkerFaceColor', cP{p}, 'MarkerSize', 4);
            end
            if isfinite(promRef(p)), yline(V.ax3, o.beadFloor * promRef(p), ':', 'Color', cP{p}); end
        end
        yline(V.ax2, o.tol, 'g--');
        ylabel(V.ax2, 'arrow length [\mum]'); title(V.ax2, 'blue: plane A, orange: plane B; green: tol', 'FontWeight', 'normal');
        ylabel(V.ax3, 'bead above surroundings [kcps]'); xlabel(V.ax3, 'scan'); title(V.ax3, 'dotted: too dark below', 'FontWeight', 'normal');
        drawnow limitrate;
    end
end

function o = defaults(opts)
o = struct('zPlanes', [], 'centre', [], 'planeMirrors', {{'sted2', 'sted1'}}, 'window', 2.4, 'points', 25, ...
    'pixelTime', 0.005, 'tol', 0.05, 'knownDir', struct('sted1', [1 1], 'sted2', [1 1]), 'umPerUrad', 0.001, ...
    'moveFrac', 0.8, 'minStep', 30, 'maxStep', 160, 'maxMoves', 12, 'maxTravel', 1000, 'maxRounds', 4, ...
    'beadFloor', 0.25, 'maxJump', 0.5, 'noiseA', 0.03, 'scanRetries', 2, 'settle_s', 0.2, 'live', true, ...
    'outDir', 'C:\lab\piezoMirrorCalibration', 'json', PiezoMirrorGui.DEFAULT_JSON, 'stageName', '', 'scanFcn', []);
fn = fieldnames(opts);
for k = 1:numel(fn)
    if ~isfield(o, fn{k}), error('centreStedBead:opts', 'Unknown option "%s".', fn{k}); end
    o.(fn{k}) = opts.(fn{k});
end
if numel(o.zPlanes) ~= 2, error('centreStedBead:opts', 'zPlanes = [zA zB] (um, the two z planes).'); end
if isempty(o.centre), error('centreStedBead:opts', 'centre = [x y] (um): where the bead is.'); end
if isequal(size(o.centre), [1 2]), o.centre = [o.centre; o.centre]; end
if ~isequal(size(o.centre), [2 2]), error('centreStedBead:opts', 'centre = [x y] or [xA yA; xB yB] (um).'); end
if ~isstruct(o.knownDir) || ~all(isfield(o.knownDir, {'sted1', 'sted2'}))
    error('centreStedBead:opts', 'knownDir = struct(''sted1'', [x y], ''sted2'', [x y]) with +1 or -1.');
end
for mn = {'sted1', 'sted2'}
    d = o.knownDir.(mn{1});
    if numel(d) ~= 2 || any(~ismember(d, [-1 1])), error('centreStedBead:opts', 'knownDir.%s must be [+-1 +-1].', mn{1}); end
end
end
