function res = walkMaxCounts(opts)
% walkMaxCounts - make the gold bead's counts as high as possible with a
% MIRROR WALK of the laser that is ON, at one z (16 Dec 2026, the user: "a
% code for maximizing counts using mirror walk"; which laser: "what is on";
% the near mirror brings the bead back "steered by scans"; "only one z").
%
%   res = walkMaxCounts();                                         % the stage on the bead now
%   res = walkMaxCounts(struct('point', [3323.50 732.90 4903.70]));  % x y z (um)
%
% Put the stage on the bead at its brightest z first (the brightest row of
% an xz / yz scan), with only ONE laser on.
%
% THE LASER: the one that is on, read from the loaded lab setup (the
% LaserGates 'Green Laser' / 'STED Laser'; nothing is switched). Green on:
% green1 (far, channels 1 x / 2 y) walks, green2 (near, 3 x / 4 y) brings
% the bead back. STED on: sted2 (far) walks, sted1 (near) brings it back.
% Only that laser's mirrors are loaded and moved. Both lasers on, or none:
% it refuses (or give laser 'green' / 'sted').
%
% A WALK STEP on one axis (x or y):
%   1. the far mirror's channel for that axis: `step` (50) steps.
%   2. the near mirror brings the bead back, STEERED BY SCANS: an x line and
%      a y line through the bead (at the point's z) say where it is; the near
%      mirror's channel for that axis moves it back to where it was at the
%      start of the run, in small moves (minBack..maxBack steps) with a pair
%      of lines after each, until it is within backTol (0.03 um) or after
%      backMoves (6) moves. The bead shift per near-mirror step is learned
%      from these moves added up (+ and - steps apart: they differ, e.g. your Ch4 -
%      steps); the first guess is beadDir x beadPerStep (0.001 um per step,
%      the 16 Dec scans). The lines and the reading follow the bead.
%   3. the counts AT the bead: nReads readings of readTime, averaged.
% Per axis (axes 'yx'): steps while the counts get better (by more than
% minGain 1% and kNoise x their noise); at the first step that is not better,
% one step back, then the other way; when both ways are not better, that axis
% is at its top. Rounds over the axes until a round gains less than minGain,
% at most maxRounds (4).
%
% SAFETY: each channel stays within maxTravel (400) steps of where it was at
% the start of the run (at the limit it ASKS: stay / back to the best reading
% / allow 100 more - also when the near mirror reaches its limit before the
% bead is back); the bead must stay within maxShift (1.5 um) of the start
% and keep lostFrac (25%) of its first line peak, else it stops (lost); counts
% above satKcps (2000) - the detector flattens - it asks once: continue /
% stop. Before the first move it asks Go / Stop, with the laser, the mirrors
% and the plan (askStart). STOP: stops at once, the mirrors stay where they
% are. Finish: ends after this axis.
%
% Options (struct): point [] (the stage's position), laser '' (= the one that
%   is on), farMirror '', nearMirror '' (from the laser), beadDir struct, for
%   each mirror [sx sy] = the way a + step moves the bead in the scan (+1 / -1,
%   0 = unknown: learned; defaults from your 16 Dec check: green1 [-1 +1],
%   green2 [-1 +1]), axes 'yx', step 50, maxStepsAxis 10, beadPerStep 0.001
%   um, backTol 0.03 um, minBack 5, maxBack 60, backMoves 6, lineHalf 1.5 um,
%   linePoints 61, pixelTime 0.015 s, fastScan true, readTime 0.1 s, nReads 3,
%   minGain 0.01, kNoise 2, maxRounds 4, maxTravel 400, maxShift 1.5 um,
%   lostFrac 0.25, satKcps 2000, scanRetries 2, posTol 0.1 um, settle_s 0.2,
%   live true, ask true, askStart true, autoSave false, outDir
%   'C:\lab\piezoMirrorCalibration', json, stageName '', keepOpen false (the
%   mirror connection is closed at the end if this run opened it).
%   Tests: scanFcn, readFcn, lasers, answerFcn
%   (S = scanFcn([x y], z, oo): oo.dir 'x' / 'y', oo.half, oo.n -> S.p, S.pos;
%    [kcps, ste] = readFcn([x y z], readTime); lasers = struct('green', tf,
%    'sted', tf); c = answerFcn(kind, info) -> the key of one of info.options).
% Saved in outDir\walkMax_<time>: reads.csv (every reading), summary.txt
% (with the undo commands), run.mat, window.png.

if nargin < 1, opts = struct(); end
o = defaults(opts);
axL = 'xy';
axIdx = arrayfun(@(c) find(axL == c), o.axes);

% ---------------- the laser that is on ----------------
laser = lower(o.laser);
if isempty(laser)
    on = lasersOn(o.lasers);
    if on.green && on.sted
        error('walkMaxCounts:laser', ['Both lasers are on. Turn one off (or give laser ''green'' or ''sted''): ' ...
            'the walk moves the mirrors of one laser only.']);
    elseif ~on.green && ~on.sted
        error('walkMaxCounts:laser', 'No laser is on. Turn on the green or the STED laser (or give laser).');
    end
    laser = ifelse(on.green, 'green', 'sted');
end
if ~any(strcmp(laser, {'green', 'sted'}))
    error('walkMaxCounts:laser', 'laser = ''green'' or ''sted'', not ''%s''.', laser);
end
farName = o.farMirror; nearName = o.nearMirror;
if isempty(farName), farName = ifelse(strcmp(laser, 'green'), 'green1', 'sted2'); end
if isempty(nearName), nearName = ifelse(strcmp(laser, 'green'), 'green2', 'sted1'); end

% ---------------- mirrors: this laser's only ----------------
inst = PiezoMirrors.getInstanceIfExists();
openedHere = false;
if isempty(inst)
    PiezoMirrors.init(o.json, {farName, nearName});
    openedHere = true;
else
    have = cellfun(@(mm) mm.name, inst.mirrors, 'UniformOutput', false);
    missing = {farName, nearName};
    missing = missing(~ismember(lower(missing), lower(have)));
    if ~isempty(missing)
        error('walkMaxCounts:mirrors', ['The open mirror connection has no %s. Close it and run again:\n' ...
            '  PiezoMirrors.close'], strjoin(missing, ', '));
    end
end
mir = {PiezoMirrors.get(farName), PiezoMirrors.get(nearName)};     % 1 = far (walks), 2 = near (brings back)
role = {'far', 'near'};
for km = 1:2
    if ~strcmpi(mir{km}.group, laser)
        error('walkMaxCounts:group', ['Mirror "%s" is in group "%s", but the %s laser is on: the walk moves only ' ...
            'the %s mirrors.'], mir{km}.name, mir{km}.group, laser, laser);
    end
end
start = {mir{1}.getPosition(), mir{2}.getPosition()};
chan = [mir{1}.channels; mir{2}.channels];     % chan(k, a): the channel number (for the messages)
bd = [dirOf(mir{1}.name); dirOf(mir{2}.name)];

% ---------------- scanner, counter ----------------
scanner = []; stage = []; spcm = []; stageName = '';
if isempty(o.scanFcn) || isempty(o.readFcn)
    scanner = getObjByName(StageScanner.NAME);
    if isempty(scanner)
        error('walkMaxCounts:scanner', 'No stage scanner: start the lab setup (the GUI) in this MATLAB first.');
    end
    stageName = o.stageName;
    if isempty(stageName), stageName = scanner.mStageName; end
    if isempty(stageName) || (isnumeric(stageName) && isnan(stageName))
        error('walkMaxCounts:stage', 'No stage selected: choose the stage in the GUI (or give stageName).');
    end
    stage = getObjByName(stageName);
    spcm = getObjByName(Spcm.NAME);
    if isempty(spcm), error('walkMaxCounts:spcm', 'No counter (Spcm) in the lab setup.'); end
    if isempty(o.point), o.point = [stage.Pos('x') stage.Pos('y') stage.Pos('z')]; end
end
if numel(o.point) ~= 3, error('walkMaxCounts:point', 'Give point = [x y z] of the bead (um).'); end
pt = snap(o.point(:)'); pt0 = pt;

% ---------------- output ----------------
runDir = '';
if ~isempty(o.outDir)
    runDir = fullfile(o.outDir, ['walkMax_' datestr(now, 'yyyymmdd_HHMMSS')]);
    mkdir(runDir);
end

% ---------------- state ----------------
userKind = '';          % '' | 'finish' | 'now' (STOP) | 'stopped' (your answer) | 'abort' (a check stopped it)
abortWhy = '';
viewAnswer = 0;
V = [];
nScans = 0;
lineRec = struct('scan', {}, 'dir', {}, 'z', {}, 'pos', {}, 'p', {}, 'centre', {}, 'peak', {});
reads = struct('read', {}, 'time', {}, 'round', {}, 'axis', {}, 'note', {}, 'pt', {}, 'k', {}, 'ste', {}, ...
    'peaks', {}, 'far', {}, 'near', {}, 'kept', {});
rate = repmat(o.beadPerStep, 2, 2);            % rate(a, s): bead shift (um) per near-mirror step on axis a; s 1 = +, 2 = - steps
for ia = 1:2
    if bd(2, ia) ~= 0, rate(ia, :) = bd(2, ia) * o.beadPerStep; end
end
peak0 = [NaN NaN];
accN = zeros(2); accD = zeros(2);     % near-mirror moves added up per axis and sign (for the rate)
home = [NaN NaN];       % where the bead was at the start: every bring-back aims here
satAsked = false;
extraTravel = 0;
wantBest = false;       % your answer at the near mirror's limit: back to the best reading (after the rounds)
inGoBest = false;       % (going back to the best: no limit question then)
cur = [];             % the reading where the walk is now (kept)
best = [];              % the best reading so far
curRound = 0; curAxis = 0;
rounds = struct('round', {}, 'kStart', {}, 'kEnd', {}, 'gain', {});
stopReason = '';

plan = sprintf(['%s laser: %s (far) walks, %s (near) brings the bead back, steered by line scans. Axes %s; walk ' ...
    'steps of %d on the far mirror (channel %s), at most %d steps per mirror channel from the start. Counts at the ' ...
    'bead, z %.3f.'], upper(laser), mir{1}.name, mir{2}.name, o.axes, o.step, ...
    strjoin(arrayfun(@(a) sprintf('%s: Ch%d / Ch%d', axL(a), chan(1, a), chan(2, a)), axIdx, 'UniformOutput', false), ...
    ', '), o.maxTravel, pt(3));
fprintf('\nwalkMaxCounts: %s\nBead at x %.3f y %.3f z %.3f. Start counters: %s %s, %s %s.\n', plan, pt, ...
    mir{1}.name, mat2str(start{1}), mir{2}.name, mat2str(start{2}));
if ~isempty(runDir), fprintf('Saving to %s\n', runDir); end

% ---------------- run ----------------
if o.live, V = makeView(); end
try
    pos0 = findBead(); home = pos0;
    if ~halted()
        cur = readHere('start', pos0); best = cur;
        cur.kept = true; reads(end).kept = true;
    end
    if ~halted() && o.askStart
        c = ask('start', sprintf('%s Now %.0f kcps. Start the walk?', plan, cur.k), {'go', 'Go'; 'stop', 'Stop'});
        if strcmp(c, 'stop'), userKind = 'stopped'; stopReason = 'stopped at the start by you: nothing moved'; end
    end
    for ir = 1:o.maxRounds
        if ~isempty(userKind), break; end
        curRound = ir; kR0 = cur.k;
        for ai = axIdx
            if ~isempty(userKind), break; end
            climb(ai);
        end
        if halted() || strcmp(userKind, 'stopped'), break; end
        g = cur.k / kR0 - 1;
        rounds(end + 1) = struct('round', ir, 'kStart', kR0, 'kEnd', cur.k, 'gain', g); %#ok<AGROW>
        fprintf('Round %d: %.0f -> %.0f kcps (%+.1f%%)\n', ir, kR0, cur.k, 100 * g);
        if strcmp(userKind, 'finish'), break; end
        if g < o.minGain
            stopReason = sprintf('at the top: round %d gained %+.1f%% (less than %.0f%%)', ir, 100 * g, 100 * o.minGain);
            break
        end
        if ir == o.maxRounds, stopReason = sprintf('maxRounds = %d done', o.maxRounds); end
    end
    if wantBest && ~halted(), goBest(); end
catch e
    abortWhy = sprintf('error: %s', e.message);
    fprintf(2, '%s\n', getReport(e));
end
if ~isempty(abortWhy)
    stopReason = abortWhy;
elseif strcmp(userKind, 'now')
    stopReason = 'stopped by you (STOP): the mirrors stay where they are';
elseif strcmp(userKind, 'finish')
    stopReason = 'finished early by you (Finish)';
end
if isempty(stopReason), stopReason = 'no round'; end
if ~isempty(spcm), try, spcm.setSPCMEnable(false); catch, end, end

% ---------------- result ----------------
fin = {mir{1}.getPosition(), mir{2}.getPosition()};
res = struct();
res.laser = laser;
res.mirrors = {mir{1}.name, mir{2}.name};
res.stopReason = stopReason;
res.ok = isempty(abortWhy) && ~any(strcmp(userKind, {'now', 'stopped'})) && startsWith(stopReason, 'at the top');
res.point = pt; res.pointStart = pt0;
res.kStart = NaN; res.kEnd = NaN; res.kBest = NaN;
if ~isempty(reads), res.kStart = reads(1).k; end
if ~isempty(cur), res.kEnd = cur.k; end
if ~isempty(best), res.kBest = best.k; end
res.rounds = rounds;
res.reads = reads;
res.lines = lineRec;
res.rate = rate;
res.counters = struct('start', {start}, 'final', {fin});
res.fromStart = struct(mir{1}.name, fin{1} - start{1}, mir{2}.name, fin{2} - start{2});
res.outDir = runDir;
txt = summaryText();
fprintf('%s\n', strjoin(txt, newline));
if ~isempty(runDir)
    writeReads(fullfile(runDir, 'reads.csv'));
    fid = fopen(fullfile(runDir, 'summary.txt'), 'w');
    if fid >= 0, fprintf(fid, '%s\n', txt{:}); fclose(fid); end
    runS = struct('res', res, 'opts', rmfield(o, {'scanFcn', 'readFcn', 'answerFcn', 'lasers'}));
    save(fullfile(runDir, 'run.mat'), '-struct', 'runS');
    if ~isempty(V) && isvalid(V.f)
        try, exportgraphics(V.f, fullfile(runDir, 'window.png')); catch, end
    end
end
if ~isempty(V) && isvalid(V.f), setText([{['DONE: ' stopReason]}; txt(:)]); end
if openedHere && ~o.keepOpen, PiezoMirrors.close(); end

% =====================================================================
    function climb(a)
        % one axis: walk steps while the counts get better; at the first that
        % is not, one step back and the other way; both ways not better = top
        curAxis = a;
        dirW = +1; tried = 0; nSteps = 0;
        say(sprintf('Round %d, axis %s', curRound, axL(a)), {sprintf('now %.0f kcps (best %.0f)', cur.k, best.k)});
        while ~halted() && ~strcmp(userKind, 'stopped')
            if nSteps >= o.maxStepsAxis
                logNote(sprintf('axis %s: %d steps this round, next axis', axL(a), nSteps));
                return
            end
            n = dirW * o.step;
            if ~roomFor(1, a, n)
                c = ask('limit', sprintf(['%s channel %d would pass %d steps from its start. Stay here, go back to ' ...
                    'the best reading (%.0f kcps), or allow 100 more steps?'], mir{1}.name, chan(1, a), ...
                    o.maxTravel + extraTravel, best.k), {'stay', 'Stay here'; 'best', 'Back to the best'; ...
                    'more', 'Allow 100 more'});
                if strcmp(c, 'more'), extraTravel = extraTravel + 100; continue; end
                if strcmp(c, 'best'), goBest(); end
                userKind = 'stopped';
                stopReason = sprintf('the travel limit (%d steps), your answer: %s', o.maxTravel + extraTravel, c);
                return
            end
            prev = cur;
            m = walkStep(a, n, sprintf('%s %+d', axL(a), n));
            if isempty(m), return; end
            nSteps = nSteps + 1;
            if better(m, prev)
                keep(m);
                continue
            end
            mb = walkStep(a, -n, sprintf('%s %+d (back)', axL(a), -n));
            if isempty(mb), return; end
            keep(mb);
            tried = tried + 1;
            if tried >= 2
                logNote(sprintf('axis %s at its top: both ways not better', axL(a)));
                return
            end
            dirW = -dirW;
        end
    end

    function m = walkStep(a, n, note)
        % the far mirror n steps, the near mirror brings the bead back
        % (steered by the lines), then the counts at the bead
        m = [];
        target = home;              % (not the last position: small misses would add up)
        moveN(1, a, n);
        pos = bringBack(a, target);
        if halted(), return; end
        m = readHere(note, pos);
    end

    function pos = bringBack(a, target)
        % near mirror, axis a: small moves until the bead is within backTol of
        % target (along a); the shift per step is learned (+ and - apart)
        sPrev = NaN; nPrev = 0;
        pos = cur.pos;
        for t = 0:o.backMoves
            pos = findBead();
            if halted(), return; end
            s = pos(a) - target(a);
            if t > 0 && nPrev ~= 0
                % learn the shift per step of this sign from the moves added up
                % (one small move of weak steps is lost in the lines' ~0.02 um
                % noise); a clear change: blend, or the other sign: replace
                js = 1 + (nPrev < 0);
                accN(a, js) = accN(a, js) + nPrev; accD(a, js) = accD(a, js) + (s - sPrev);
                if abs(accD(a, js)) >= 0.03 && abs(accN(a, js)) >= 30
                    old = rate(a, js); rr = accD(a, js) / accN(a, js);
                    if sign(rr) == sign(old)
                        rate(a, js) = sign(rr) * min(max(0.5 * (abs(old) + abs(rr)), 1e-4), 0.02);
                    else
                        rate(a, js) = sign(rr) * min(max(abs(rr), 1e-4), 0.02);
                        logNote(sprintf('%s channel %d: %s steps move the bead the other way on %s than assumed', ...
                            mir{2}.name, chan(2, a), ifelse(nPrev > 0, '+', '-'), axL(a)));
                    end
                    accN(a, js) = 0; accD(a, js) = 0;
                end
            end
            if abs(s) <= o.backTol, return; end
            if t == o.backMoves
                logNote(sprintf('bead not back on %s after %d near-mirror moves: %+.3f um off', axL(a), t, s));
                return
            end
            % the step's sign: the + rate if it asks for a + move, else the - rate
            n2 = -s / rate(a, 1);
            if n2 < 0
                nm = -s / rate(a, 2);
                if nm < 0, n2 = nm; end
            end
            if ~isfinite(n2) || n2 == 0, return; end
            n2 = sign(n2) * min(max(abs(round(n2)), o.minBack), o.maxBack);
            if ~roomFor(2, a, n2)
                % up to the limit only; AT the limit with the bead still off: ask
                lim = o.maxTravel + extraTravel;
                c0 = counter(2, a) - start{2}(a);
                n2c = min(max(n2, -lim - c0), lim - c0);
                if n2c == 0 && abs(s) > 2 * o.backTol && ~inGoBest && ~strcmp(userKind, 'stopped')
                    kb = NaN; if ~isempty(best), kb = best.k; end
                    c = ask('limit', sprintf(['%s channel %d (the near mirror) is at its travel limit (%d steps from ' ...
                        'its start) and the bead is %+.3f um off on %s: it can''t bring the bead back. Stay here, go ' ...
                        'back to the best reading (%.0f kcps), or allow 100 more steps?'], mir{2}.name, chan(2, a), ...
                        lim, s, axL(a), kb), {'stay', 'Stay here'; 'best', 'Back to the best'; 'more', 'Allow 100 more'});
                    if strcmp(c, 'more')
                        extraTravel = extraTravel + 100; lim = lim + 100;
                        n2c = min(max(n2, -lim - c0), lim - c0);
                    else
                        wantBest = strcmp(c, 'best');
                        userKind = 'stopped';
                        stopReason = sprintf('the near mirror''s travel limit (%d steps), your answer: %s', lim, c);
                    end
                end
                n2 = n2c;
                if n2 == 0
                    logNote(sprintf('%s channel %d at its travel limit: bead left %+.3f um off on %s', mir{2}.name, ...
                        chan(2, a), s, axL(a)));
                    return
                end
            end
            moveN(2, a, n2);
            sPrev = s; nPrev = n2;
        end
    end

    function goBest()
        % back to the best reading: the far mirror's counters back in steps of
        % at most `step`, each followed by the near mirror steered by the lines
        say('Back to the best reading', {sprintf('best %.0f kcps (reading %d)', best.k, best.read)});
        inGoBest = true;
        for ab = 1:2
            d = best.far(ab) - counter(1, ab);
            while abs(d) > 0 && ~halted()
                n = sign(d) * min(abs(d), o.step);
                m = walkStep(ab, n, sprintf('%s %+d (to the best)', axL(ab), n));
                if isempty(m), return; end
                cur = m;
                d = best.far(ab) - counter(1, ab);
            end
        end
        if ~halted()
            keep(cur);
            logNote(sprintf('back at the best counters: %.0f kcps (best was %.0f; + and - steps differ)', cur.k, best.k));
        end
        inGoBest = false;
    end

    function tf = better(m, prev)
        dk = m.k - prev.k;
        tf = m.k > prev.k * (1 + o.minGain) && dk > o.kNoise * hypot(m.ste, prev.ste);
    end

    function keep(m)
        cur = m; cur.kept = true;
        reads(m.read).kept = true;
        if m.k > best.k, best = cur; end
        showCounts();
    end

    % ---------------- the bead: lines ----------------
    function pos = findBead()
        % an x line, then a y line through the x it found, at the point's z
        pos = pt(1:2);
        [qx, okx] = lineAt('x');
        if ~okx, return; end
        pt(1) = snap(qx.centre);
        [qy, oky] = lineAt('y');
        if ~oky, return; end
        pt(2) = snap(qy.centre);
        pos = pt(1:2);
        pk = [qx.peak qy.peak];
        if any(isnan(peak0)), peak0 = pk; end
        if norm(pt(1:2) - pt0(1:2)) > o.maxShift
            abort(sprintf('the bead is %.2f um from the start (more than maxShift %.1f um): lost?', ...
                norm(pt(1:2) - pt0(1:2)), o.maxShift));
        elseif any(pk < o.lostFrac * peak0)
            abort(sprintf('the bead''s line peak fell to %.0f%% of the start: lost?', 100 * min(pk ./ peak0)));
        end
    end

    function [q, ok] = lineAt(dir)
        q = struct('centre', NaN, 'peak', NaN, 'base', NaN, 'ok', false);
        ok = false;
        for t = 1:1 + o.scanRetries
            if halted(), return; end
            [S, msg] = rawLine(dir);
            [good, why] = lineGood(S, dir);
            if good
                q = linePos(S.pos, S.p);
                if q.ok
                    ok = true;
                    lineRec(end + 1) = struct('scan', nScans, 'dir', dir, 'z', pt(3), 'pos', S.pos, 'p', S.p, ...
                        'centre', q.centre, 'peak', q.peak); %#ok<AGROW>
                    showLine(S, q, dir);
                    return
                end
                why = 'no clear bead peak on the line';
            end
            fprintf('   (scan %d, %s line: %s%s - scanned again)\n', nScans, dir, why, ifelse(isempty(msg), '', [': ' msg]));
        end
        abort(sprintf('a %s line failed %d times: stopped', dir, 1 + o.scanRetries));
    end

    function [S, msg] = rawLine(dir)
        msg = ''; lastwarn('');
        oo = struct('kind', 'line', 'dir', dir, 'half', o.lineHalf, 'n', o.linePoints, 'pixelTime', o.pixelTime, ...
            'fastScan', o.fastScan, 'autoSave', o.autoSave);
        try
            if ~isempty(o.scanFcn), S = o.scanFcn(pt(1:2), pt(3), oo); else, S = labLine(pt(1:2), pt(3), oo); end
        catch e
            msg = e.message; S = struct();
        end
        nScans = nScans + 1;
        pv = pt(1 + strcmp(dir, 'y')) + linspace(-oo.half, oo.half, oo.n);
        if ~isfield(S, 'p') || ~isfield(S, 'pos') || numel(S.p) ~= oo.n || numel(S.pos) ~= oo.n
            S.p = zeros(1, oo.n); S.pos = pv;
        end
        S.p = double(S.p(:)'); S.pos = double(S.pos(:)');
        if isempty(msg), msg = lastwarn; end
    end

    function S = labLine(c, z, oo)
        % the lab's stage scanner: a line along x at (y, z) or along y at (x, z)
        sp = StageScanParams();
        hw = oo.half;
        if strcmp(oo.dir, 'y')
            sp.from = [c(1), c(2) - hw, z]; sp.to = [c(1), c(2) + hw, z];
            sp.numPoints = [1 oo.n 1]; sp.isFixed = [true false true];
        else
            sp.from = [c(1) - hw, c(2), z]; sp.to = [c(1) + hw, c(2), z];
            sp.numPoints = [oo.n 1 1]; sp.isFixed = [false true true];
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
        v = sp.getFirstScanAxisVector();
        if isempty(img) || ~isnumeric(img) || numel(img(:, 1)) ~= numel(v), img = zeros(numel(v), 1); end
        S = struct('p', double(img(:, 1))', 'pos', double(v(:))');
        try, S.stage = [stage.Pos('x') stage.Pos('y') stage.Pos('z')]; catch, end
    end

    function [good, why] = lineGood(S, dir)
        good = true; why = '';
        p = S.p;
        if isempty(p) || all(p == 0), good = false; why = 'empty (all zeros)'; return; end
        if any(~isfinite(p)), good = false; why = 'not a number in the scan'; return; end
        nz = sum(p == 0);
        if nz > max(1, 0.05 * numel(p)), good = false; why = sprintf('%d points exactly 0 (counting out of step)', nz); return; end
        md = median(p(p > 0));
        if md > 0 && any(p > 20 * md), good = false; why = 'an absurd point (> 20x the median)'; return; end
        if isfield(S, 'stage') && numel(S.stage) == 3 && all(isfinite(S.stage))
            fx = [~strcmp(dir, 'x'), ~strcmp(dir, 'y'), true];
            off = abs(S.stage(:)' - pt);
            if any(off(fx) > o.posTol)
                good = false;
                why = sprintf('the stage was at x %.3f y %.3f z %.3f, not where asked', S.stage);
            end
        end
    end

    % ---------------- the counts ----------------
    function m = readHere(note, pos)
        ks = zeros(1, o.nReads); ss = zeros(1, o.nReads);
        for i = 1:o.nReads
            [ks(i), ss(i)] = readPoint();
        end
        k = mean(ks);
        ste = max(std(ks) / sqrt(o.nReads), mean(ss) / sqrt(o.nReads));
        m = struct('read', numel(reads) + 1, 'time', now, 'round', curRound, 'axis', curAxis, 'note', note, ...
            'pt', pt, 'k', k, 'ste', ste, 'peaks', [NaN NaN], 'far', mir{1}.getPosition(), ...
            'near', mir{2}.getPosition(), 'kept', false);
        if ~isempty(lineRec), m.peaks = [lastPeak('x') lastPeak('y')]; end
        reads(end + 1) = m;
        m.pos = pos;
        fprintf('   read %3d  %-24s %8.0f +- %4.0f kcps | bead x %.3f y %.3f | %s %s  %s %s\n', m.read, note, k, ste, ...
            pt(1), pt(2), mir{1}.name, mat2str(m.far), mir{2}.name, mat2str(m.near));
        if ~satAsked && k > o.satKcps
            satAsked = true;
            c = ask('sat', sprintf(['%.0f kcps: above %.0f kcps the detector flattens the peak, so better / worse ' ...
                'is no longer measured well (an ND filter?). Continue or stop?'], k, o.satKcps), ...
                {'continue', 'Continue'; 'stop', 'Stop'});
            if strcmp(c, 'stop')
                userKind = 'stopped';
                stopReason = sprintf('stopped at your answer: counts above %.0f kcps', o.satKcps);
            end
        end
        showCounts();
    end

    function [k, s] = readPoint()
        if ~isempty(o.readFcn)
            [k, s] = o.readFcn(pt, o.readTime);
            return
        end
        try, spcm.stopExperimentCount; catch, end
        spcm.setSPCMEnable(true);
        sp = StageScanParams();
        sp.fixedPos = pt;
        sp.pixelTime = o.readTime;
        if ~isequal(scanner.mStageName, stageName), scanner.switchTo(stageName); end
        [k, s] = scanner.scanPoint(stage, spcm, sp);
    end

    function v = lastPeak(dir)
        i = find(strcmp({lineRec.dir}, dir), 1, 'last');
        v = NaN;
        if ~isempty(i), v = lineRec(i).peak; end
    end

    % ---------------- mirrors ----------------
    function moveN(k, a, n)
        n = round(n);
        if n == 0, return; end
        d = [0 0]; d(a) = n;
        mir{k}.moveBy(d);
        if o.settle_s > 0, pause(o.settle_s); end
    end

    function c = counter(k, a)
        p = mir{k}.getPosition();
        c = p(a);
    end

    function tf = roomFor(k, a, n)
        tf = abs(counter(k, a) + n - start{k}(a)) <= o.maxTravel + extraTravel;
    end

    function d = dirOf(nm)
        d = [0 0];
        if isfield(o.beadDir, nm), d = sign(double(o.beadDir.(nm)(:)')); end
    end

    % ---------------- questions, stop ----------------
    function c = ask(kind, question, optsQ)
        fprintf('\n   QUESTION (%s): %s\n', kind, question);
        safe = struct('start', 'stop', 'limit', 'stay', 'sat', 'stop');
        noAsk = struct('start', 'go', 'limit', 'stay', 'sat', 'continue');
        if ~isempty(o.answerFcn)
            c = o.answerFcn(kind, struct('kind', kind, 'question', question, 'options', {optsQ(:, 1)'}));
        elseif ~o.ask
            c = noAsk.(kind);
        elseif ~isempty(V) && isvalid(V.f)
            set(V.q, 'String', question, 'Visible', 'on');
            for i = 1:3
                if i <= size(optsQ, 1)
                    set(V.b(i), 'String', optsQ{i, 2}, 'Visible', 'on');
                else
                    set(V.b(i), 'Visible', 'off');
                end
            end
            viewAnswer = 0;
            while isvalid(V.f) && viewAnswer == 0 && ~strcmp(userKind, 'now')
                drawnow; pause(0.1);
            end
            if isvalid(V.f), set([V.q V.b], 'Visible', 'off'); end
            if viewAnswer > 0, c = optsQ{viewAnswer, 1}; else, c = safe.(kind); end
        else
            for i = 1:size(optsQ, 1), fprintf('     %d = %s\n', i, optsQ{i, 2}); end
            i = input('   your choice (number): ');
            if isempty(i) || ~isnumeric(i) || i < 1 || i > size(optsQ, 1), c = safe.(kind); else, c = optsQ{i, 1}; end
        end
        if ~any(strcmp(c, optsQ(:, 1))), c = safe.(kind); end
        fprintf('   -> %s\n', optsQ{strcmp(optsQ(:, 1), c), 2});
        logNote(sprintf('asked (%s): %s', kind, c));
    end

    function abort(why)
        if isempty(abortWhy), abortWhy = why; end
        userKind = 'abort';
        fprintf('   STOPPING: %s\n', why);
        if ~isempty(V) && isvalid(V.f), setText({['STOPPED: ' why]}); end
    end

    function tf = halted()
        if ~isempty(V) && isvalid(V.f), drawnow; end
        tf = any(strcmp(userKind, {'now', 'abort'}));
    end

    function logNote(t)
        fprintf('   %s\n', t);
    end

    % ---------------- the window ----------------
    function W = makeView()
        W = struct();
        W.f = figure('Name', sprintf('Mirror walk (%s): maximise the counts', laser), 'NumberTitle', 'off', ...
            'Color', 'w', 'Position', [60 60 1150 700], 'CloseRequestFcn', @(h, ~) viewClose(h));
        W.axLine = axes('Parent', W.f, 'Position', [0.06 0.60 0.55 0.33]);
        W.axK = axes('Parent', W.f, 'Position', [0.06 0.17 0.55 0.33]);
        W.txt = uicontrol(W.f, 'Style', 'text', 'Units', 'normalized', 'Position', [0.65 0.17 0.34 0.78], ...
            'HorizontalAlignment', 'left', 'BackgroundColor', 'w', 'FontSize', 9);
        W.q = uicontrol(W.f, 'Style', 'text', 'Units', 'normalized', 'Position', [0.02 0.005 0.42 0.10], ...
            'HorizontalAlignment', 'left', 'BackgroundColor', 'w', 'FontSize', 10, 'FontWeight', 'bold', ...
            'ForegroundColor', [0.65 0.25 0], 'Visible', 'off');
        W.b = gobjects(1, 3);
        for i = 1:3
            W.b(i) = uicontrol(W.f, 'Style', 'pushbutton', 'Units', 'normalized', ...
                'Position', [0.45 + 0.115 * (i - 1) 0.02 0.11 0.06], 'FontSize', 9, 'Visible', 'off', ...
                'Callback', @(~, ~) setAnswer(i));
        end
        W.stop = uicontrol(W.f, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.80 0.02 0.08 0.06], ...
            'String', 'STOP', 'FontSize', 11, 'FontWeight', 'bold', 'BackgroundColor', [1 0.8 0.8], ...
            'Callback', @(~, ~) reqStop('now'));
        W.fin = uicontrol(W.f, 'Style', 'pushbutton', 'Units', 'normalized', 'Position', [0.89 0.02 0.10 0.06], ...
            'String', 'Finish (this axis)', 'FontSize', 9, 'Callback', @(~, ~) reqStop('finish'));
        set(W.txt, 'String', {plan});
        drawnow;
    end

    function setAnswer(i)
        viewAnswer = i;
    end

    function reqStop(kind)
        if any(strcmp(userKind, {'now', 'abort'})), return; end
        userKind = kind;
        if strcmp(kind, 'now')
            fprintf('   STOP pressed: stopping now (the mirrors stay)\n');
        else
            fprintf('   Finish pressed: ending after this axis\n');
        end
    end

    function viewClose(h)
        reqStop('now');
        delete(h);
    end

    function say(hdr, body)
        if isempty(V) || ~isvalid(V.f), return; end
        setText([{hdr}; body(:)]);
    end

    function setText(t)
        if isempty(V) || ~isvalid(V.f), return; end
        extra = {''};
        for kk = 1:2
            p = mir{kk}.getPosition() - start{kk};
            extra{end + 1} = sprintf('%s (%s): x %+d, y %+d steps from the start', mir{kk}.name, role{kk}, p); %#ok<AGROW>
        end
        extra{end + 1} = sprintf('limit %d steps per channel', o.maxTravel + extraTravel);
        set(V.txt, 'String', [t(:); extra(:)]);
        drawnow;
    end

    function showLine(S, q, dir)
        if isempty(V) || ~isvalid(V.f), return; end
        ax = V.axLine;
        col = struct('x', [0.15 0.49 0.88], 'y', [0.96 0.45 0.19]);
        cla(ax); hold(ax, 'on');
        for dd = 'xy'
            i = find(strcmp({lineRec.dir}, dd), 1, 'last');
            if strcmp(dd, dir), P = S.pos; Y = S.p; c = q.centre;
            elseif ~isempty(i), P = lineRec(i).pos; Y = lineRec(i).p; c = lineRec(i).centre;
            else, continue
            end
            plot(ax, P - c, Y, '.-', 'Color', col.(dd), 'DisplayName', sprintf('%s line (centre %.3f)', dd, c));
        end
        hold(ax, 'off');
        xlabel(ax, 'from the bead''s centre [\mum]'); ylabel(ax, 'kcps');
        title(ax, sprintf('latest lines at z %.3f', pt(3)), 'FontSize', 10);
        legend(ax, 'Location', 'northeast');
        drawnow;
    end

    function showCounts()
        if isempty(V) || ~isvalid(V.f) || isempty(reads), return; end
        ax = V.axK;
        cla(ax); hold(ax, 'on');
        i = 1:numel(reads); k = [reads.k]; kept = [reads.kept];
        plot(ax, i, k, '-', 'Color', [0.75 0.75 0.75]);
        mk = {'o', 's'};
        cols = {[0.15 0.49 0.88], [0.96 0.45 0.19]};
        for aa = 1:2
            j = [reads.axis] == aa;
            plot(ax, i(j), k(j), mk{aa}, 'Color', cols{aa}, 'MarkerFaceColor', 'w', 'DisplayName', sprintf('%s steps', axL(aa)));
        end
        plot(ax, i(kept), k(kept), 'k.', 'MarkerSize', 14, 'DisplayName', 'kept');
        hold(ax, 'off');
        xlabel(ax, 'reading'); ylabel(ax, 'kcps at the bead');
        kNow = reads(end).k; kBest = max([reads.k]);
        if ~isempty(cur), kNow = cur.k; end
        if ~isempty(best), kBest = best.k; end
        title(ax, sprintf('counts: start %.0f, now %.0f, best %.0f', reads(1).k, kNow, kBest), 'FontSize', 10);
        legend(ax, 'Location', 'southeast');
        drawnow;
    end

    % ---------------- the record ----------------
    function t = summaryText()
        t = {sprintf('walkMaxCounts %s', datestr(now, 'yyyy-mm-dd HH:MM:SS')), plan, ...
            sprintf('Stopped: %s', stopReason), ...
            sprintf('Counts at the bead: start %.0f, end %.0f, best %.0f kcps (%d readings, %d line scans)', ...
            res.kStart, res.kEnd, res.kBest, numel(reads), nScans), ...
            sprintf('Bead: start x %.3f y %.3f, end x %.3f y %.3f (z %.3f)', pt0(1), pt0(2), pt(1), pt(2), pt(3)), ...
            sprintf('Near-mirror bead shift per step (um), learned: x +%.4f / -%.4f, y +%.4f / -%.4f', rate(1, 1), ...
            rate(1, 2), rate(2, 1), rate(2, 2))};
        for kk = 1:2
            d = fin{kk} - start{kk};
            t{end + 1} = sprintf('%s (%s): start %s, end %s, moved %s. Undo: PiezoMirrors.get(''%s'').moveBy(%s)', ...
                mir{kk}.name, role{kk}, mat2str(start{kk}), mat2str(fin{kk}), mat2str(d), mir{kk}.name, mat2str(-d)); %#ok<AGROW>
        end
        if ~isempty(best)
            t{end + 1} = sprintf('Best reading %d: %.0f kcps with %s %s, %s %s', best.read, best.k, mir{1}.name, ...
                mat2str(best.far), mir{2}.name, mat2str(best.near));
        end
        t{end + 1} = '(+ and - steps of these mirrors differ: a counter back where it was is not the same place.)';
    end

    function writeReads(f)
        fid = fopen(f, 'w');
        if fid < 0, return; end
        fprintf(fid, 'read,time,round,axis,note,x_um,y_um,z_um,kcps,ste,peakX,peakY,farX,farY,nearX,nearY,kept\n');
        for i = 1:numel(reads)
            rd = reads(i); ax = '';
            if rd.axis > 0, ax = axL(rd.axis); end
            fprintf(fid, '%d,%s,%d,%s,%s,%.4f,%.4f,%.4f,%.1f,%.1f,%.1f,%.1f,%d,%d,%d,%d,%d\n', rd.read, ...
                datestr(rd.time, 'HH:MM:SS'), rd.round, ax, strrep(rd.note, ',', ';'), rd.pt, rd.k, rd.ste, rd.peaks, ...
                rd.far, rd.near, rd.kept);
        end
        fclose(fid);
    end
end

% =====================================================================
function q = linePos(pos, p)
% the bead on one line: background = the median of the outer points, the
% centre = the centroid of the peak above it (within 0.3 um of the top,
% above 30% of it); ok if the peak stands clear of the ends' noise
q = struct('centre', NaN, 'peak', NaN, 'base', NaN, 'ok', false);
n = numel(p); ne = max(3, round(n / 8));
ends = [p(1:ne) p(end - ne + 1:end)];
base = median(ends);
noise = 1.4826 * median(abs(ends - base));
y = p - base;
[pk, i] = max(y);
sel = abs(pos - pos(i)) <= 0.3 & y >= 0.3 * pk;
q.base = base; q.peak = pk;
if pk <= max(5 * noise, 0) || nnz(sel) < 2, return; end
q.centre = sum(y(sel) .* pos(sel)) / sum(y(sel));
q.ok = true;
end

function on = lasersOn(L)
% which laser is on: from a test struct, or read (only) from the loaded
% lab setup's LaserGates - nothing is created or switched
if ~isempty(L)
    on = struct('green', logical(L.green), 'sted', logical(L.sted));
    return
end
g = getObjByName('Green Laser'); s = getObjByName('STED Laser');
if isempty(g) || isempty(s)
    error('walkMaxCounts:lasers', ['The lab setup''s lasers are not loaded (Green Laser, STED Laser): start the ' ...
        'lab GUI in this MATLAB first, or give laser ''green'' / ''sted''.']);
end
on.green = logical(g.isOn);
if s.isAomSwitchAvail(), on.sted = logical(s.aomSwitch.isEnabled); else, on.sted = logical(s.isOn); end
end

function o = defaults(opts)
o = struct('point', [], 'laser', '', 'farMirror', '', 'nearMirror', '', ...
    'beadDir', struct('green1', [-1 1], 'green2', [-1 1]), 'axes', 'yx', 'step', 50, 'maxStepsAxis', 10, ...
    'beadPerStep', 0.001, 'backTol', 0.03, 'minBack', 5, 'maxBack', 60, 'backMoves', 6, ...
    'lineHalf', 1.5, 'linePoints', 61, 'pixelTime', 0.015, 'fastScan', true, 'readTime', 0.1, 'nReads', 3, ...
    'minGain', 0.01, 'kNoise', 2, 'maxRounds', 4, 'maxTravel', 400, 'maxShift', 1.5, 'lostFrac', 0.25, ...
    'satKcps', 2000, 'scanRetries', 2, 'posTol', 0.1, 'settle_s', 0.2, 'live', true, 'ask', true, 'askStart', true, ...
    'autoSave', false, 'outDir', 'C:\lab\piezoMirrorCalibration', 'json', [], 'stageName', '', 'keepOpen', false, ...
    'scanFcn', [], 'readFcn', [], 'lasers', [], 'answerFcn', []);
fn = fieldnames(opts);
for k = 1:numel(fn)
    if ~isfield(o, fn{k}), error('walkMaxCounts:opts', 'Unknown option "%s".', fn{k}); end
    if strcmp(fn{k}, 'beadDir') && isstruct(opts.beadDir)
        g = fieldnames(opts.beadDir);
        for j = 1:numel(g), o.beadDir.(g{j}) = opts.beadDir.(g{j}); end
    else
        o.(fn{k}) = opts.(fn{k});
    end
end
if isempty(o.json)
    try, o.json = PiezoMirrorGui.DEFAULT_JSON; catch, o.json = []; end
end
if ~ischar(o.axes) || isempty(o.axes) || ~all(ismember(o.axes, 'xy'))
    error('walkMaxCounts:opts', 'axes = ''yx'', ''xy'', ''x'' or ''y''.');
end
if o.maxTravel > 400
    warning('walkMaxCounts:travel', 'maxTravel %d is more than the 400 steps of your limit.', o.maxTravel);
end
if o.step < 1 || o.step > 200, error('walkMaxCounts:opts', 'step: 1..200 steps.'); end
end

function c = snap(c)
c = round(c * 1000) / 1000;
end

function v = ifelse(c, a, b)
if c, v = a; else, v = b; end
end
