function q = beadArrow(img, xv, yv, opts)
% beadArrow - the arrow from the middle of the bead's shadow to the bead
% itself, in one xy scan (for alignStedArrow).
%
%   q = beadArrow(img, xv, yv);
%   q = beadArrow(img, xv, yv, struct('hint', [-1.9 12.6]));
%
% img: the xy scan (rows = y, columns = x, e.g. kcps), xv / yv: its x and y
% positions (um, increasing). On the surface reflection the bead is a dark
% shadow; the bead itself is a small bright spot - in the middle of the
% shadow when the STED beam is aligned, off to one side when it is not.
%
% The shadow's middle: a circle fitted to the shadow's edge (where it is
% edgeLevel = half as deep as at its deepest), points that bend in (the
% bead's spot cuts into the edge) are left out of the fit - so the bright
% bead does not pull the middle (it did, with the depth-weighted centre).
% The bead: the bright spot (a local maximum of the raw scan) inside the
% circle (+ beadMargin um) that stands out most: its height above the
% highest pass to brighter ground (topographic prominence: going down from
% the spot, the level where its patch first joins a brighter pixel or the
% surface outside the circle). Seen when that height is at least beadK
% (2.5) x the photon noise there and beadFrac (0.03) x the shadow's depth.
% Or, in fine scans (pixels < 0.15 um; a spot on the shadow's steep wall
% is often no peak of the scan): the scan minus the shadow's median at each
% distance from the middle (the walls taken out), lightly smoothed - a spot
% that stands out of a small ring around it by resK (4) x the noise and
% beadFrac x the depth. The candidate that clears its need by the most is
% the bead.
% Checked 3 Dec 2026: found on the 09:04 plane B scan; in models with
% 0.1 um pixels the arrow is right within 0.04 um and noise alone never
% makes a bead.
%
% q.c [x y]      the shadow's middle (um);  q.r its radius at edgeLevel (um)
% q.bead [x y]   the bead (um, sub-pixel);  q.beadSeen  true when it stands out
% q.arrow [x y]  bead - middle (um);  q.len  its length (um)
% q.prom, q.promNeed  the bead's height above its pass, and what is needed (kcps)
% q.darkC, q.darkArrow  the weighted centre of the darkness inside 0.8 x the
%                circle, and middle - that centre (points to the brighter
%                side; small and not reliable with 0.2 um pixels)
% q.bg, q.noise  surface level and its noise per pixel (from the border)
% q.depth        the shadow's depth (smoothed, kcps);  q.deepest [x y]
% q.lost         true = no shadow clearly deeper than the noise
% q.closed       the edge contour is closed (the whole shadow in the scan)
% q.edge         [x y] points of the edge contour;  q.used  the ones fitted
% q.cands        [x y prom] every bright spot looked at

if nargin < 4 || isempty(opts), opts = struct(); end
hint       = fieldOr(opts, 'hint', []);
searchR    = fieldOr(opts, 'searchR', 1.5);
edgeLevel  = fieldOr(opts, 'edgeLevel', 0.5);
beadK      = fieldOr(opts, 'beadK', 2.5);
beadFrac   = fieldOr(opts, 'beadFrac', 0.03);
beadMargin = fieldOr(opts, 'beadMargin', 0.05);
innerFrac  = fieldOr(opts, 'innerFrac', 0.8);
resK       = fieldOr(opts, 'resK', 4);
b          = fieldOr(opts, 'border', 2);
lostK      = fieldOr(opts, 'lostK', 8);

img = double(img(:, :, 1)); xv = double(xv(:)'); yv = double(yv(:)');
q = struct('c', [NaN NaN], 'r', NaN, 'bead', [NaN NaN], 'beadSeen', false, 'arrow', [NaN NaN], 'len', NaN, ...
    'prom', NaN, 'promNeed', NaN, 'bg', NaN, 'noise', NaN, 'depth', NaN, 'deepest', [NaN NaN], 'lost', true, ...
    'closed', false, 'edge', zeros(0, 2), 'used', false(0, 1), 'cands', zeros(0, 3), 'darkC', [NaN NaN], ...
    'darkArrow', [NaN NaN]);
[ny, nx] = size(img);
if nx ~= numel(xv) || ny ~= numel(yv), error('beadArrow:size', 'img is %dx%d but xv has %d and yv %d values.', ny, nx, numel(xv), numel(yv)); end
if nx < 2 * b + 5 || ny < 2 * b + 5, return; end
[Xg, Yg] = meshgrid(xv, yv);
pix = mean([median(diff(xv)) median(diff(yv))]);
if isempty(hint) || any(~isfinite(hint)), hint = [mean(xv) mean(yv)]; end

% surface level and noise from the border
border = [reshape(img(1:b, :), [], 1); reshape(img(end-b+1:end, :), [], 1); ...
    reshape(img(b+1:end-b, 1:b), [], 1); reshape(img(b+1:end-b, end-b+1:end), [], 1)];
bg = median(border);
noise = max(1.4826 * median(abs(border - bg)), eps);
q.bg = bg; q.noise = noise;

% light smoothing (binomial 3x3, normalised at the edges)
K = [1 2 1]' * [1 2 1] / 16;
nrm = conv2(ones(ny, nx), K, 'same');
Sm = conv2(img, K, 'same') ./ nrm;
Ds = bg - Sm;
noiseSm = noise * sqrt(sum(K(:).^2));        % noise of one smoothed pixel (at the surface level)

% the deepest point near the hint
inner = false(ny, nx); inner(b+1:end-b, b+1:end-b) = true;
w = inner & hypot(Xg - hint(1), Yg - hint(2)) <= searchR;
if ~any(w(:)), w = inner; end
t = Ds; t(~w) = -inf;
[dmax, k] = max(t(:));
q.depth = dmax; q.deepest = [Xg(k) Yg(k)];
if ~(dmax >= lostK * noiseSm), return; end

% the shadow's edge: the contour at edgeLevel x the depth that goes around
% the deepest point (the outer one, when the bead's spot makes a hole)
level = edgeLevel * dmax;
C = contourc(xv, yv, Ds, [level level]);
segs = {}; j = 1;
while j < size(C, 2)
    n = C(2, j);
    segs{end + 1} = C(:, j + 1:j + n)'; %#ok<AGROW>
    j = j + n + 1;
end
best = []; bestA = -inf; bestD = inf; bestOpen = [];
for s = 1:numel(segs)
    P = segs{s};
    if size(P, 1) < 6, continue; end
    isClosed = norm(P(1, :) - P(end, :)) < 1e-6 * max(1, pix);
    if isClosed && inpolygon(q.deepest(1), q.deepest(2), P(:, 1), P(:, 2))
        A = polyarea(P(:, 1), P(:, 2));
        if A > bestA, best = P; bestA = A; end
    elseif isempty(best)
        dd = min(hypot(P(:, 1) - q.deepest(1), P(:, 2) - q.deepest(2)));
        if dd < bestD, bestOpen = P; bestD = dd; end
    end
end
q.closed = ~isempty(best);
if isempty(best), best = bestOpen; end
if isempty(best) || size(best, 1) < 6, return; end
if q.closed, best = best(1:end-1, :); end            % (the last point repeats the first)
q.edge = best;

% circle fit (algebraic), leaving out the points that bend away (the bead)
keep = true(size(best, 1), 1);
[c, r] = circleFit(best(keep, :));
for it = 1:5
    res = hypot(best(:, 1) - c(1), best(:, 2) - c(2)) - r;
    sres = max(1.4826 * median(abs(res(keep) - median(res(keep)))), 0.1 * pix);
    newKeep = abs(res - median(res(keep))) <= 2.5 * sres;
    if nnz(newKeep) < max(6, ceil(0.5 * numel(keep))) || isequal(newKeep, keep), break; end
    keep = newKeep;
    [c, r] = circleFit(best(keep, :));
end
if ~all(isfinite([c r])), return; end
q.c = c; q.r = r; q.used = keep; q.lost = false;

% where the darkness sits inside the circle: its weighted centre (the bead's
% spot, brighter, counts 0). darkArrow = middle - that centre: it points to
% the brighter side of the inside (where the bead is) - the 2D version of
% the line scans' inside balance, there even when the bead is not seen
Dr = bg - img; Dr(Dr < 0) = 0;
sIn = hypot(Xg - c(1), Yg - c(2)) <= innerFrac * r;
if sum(Dr(sIn)) > 0
    q.darkC = [sum(Xg(sIn) .* Dr(sIn)) sum(Yg(sIn) .* Dr(sIn))] / sum(Dr(sIn));
    q.darkArrow = c - q.darkC;
end

% the bead: bright spots (local maxima of the raw scan - a smoothing turns
% a spot on the shadow's steep wall into a shoulder) inside the circle.
% How much it stands out: its height above the highest pass to brighter
% ground (topographic prominence) - the level where, going down from the
% spot, its patch first joins a brighter pixel or the surface outside the
% circle. A piece of plain surface at the edge joins the surface at once
% (no height); a bump between two deeps stands out by its height above the
% shallower deep.
Bm = img; nB = noise;
region = inner & hypot(Xg - c(1), Yg - c(2)) <= r + max(0.5 * pix, beadMargin);
isMax = false(ny, nx);
for i = 2:ny - 1
    for jj = 2:nx - 1
        if ~region(i, jj), continue; end
        nb = Bm(i-1:i+1, jj-1:jj+1); v0 = nb(2, 2); nb(2, 2) = -inf;
        isMax(i, jj) = v0 > max(nb(:));
    end
end
[ii, jj] = find(isMax);
best = struct('score', -inf, 'i', 0, 'j', 0, 'A', [], 'prom', NaN, 'need', NaN);
for kk = 1:numel(ii)
    pr = topoProm(Bm, ii(kk), jj(kk), region);
    nd = max(beadK * nB * sqrt(max(Bm(ii(kk), jj(kk)), 1) / max(bg, 1)), beadFrac * dmax);
    q.cands(end + 1, :) = [Xg(ii(kk), jj(kk)) Yg(ii(kk), jj(kk)) pr];
    if pr / nd > best.score, best = struct('score', pr / nd, 'i', ii(kk), 'j', jj(kk), 'A', Bm, 'prom', pr, 'need', nd); end
end

% (2) a spot on the shadow's steep wall need not be a peak of the scan:
% each pixel minus the shadow's median at its distance from the middle
% (the walls taken out), lightly smoothed; a spot stands out of a small
% ring around it there (a lopsided inside is broad: its ring rises with it).
% Stricter: resK (4) x the noise.
Rg = hypot(Xg - c(1), Yg - c(2));
bw = max(pix, 0.05);
eR = 0:bw:(r + 0.5 + bw);
prof = NaN(1, numel(eR) - 1);
for e = 1:numel(eR) - 1
    s = inner & Rg >= eR(e) & Rg < eR(e + 1);
    if nnz(s) >= 3, prof(e) = median(img(s)); end
end
rcB = eR(1:end - 1) + bw / 2; okp = isfinite(prof);
% (fine scans only: with 0.2 um pixels the wall changes too much within one
% ring and plain noise and texture come out as "spots")
if nnz(okp) >= 3 && pix < 0.15
    Rc = min(max(Rg, min(rcB(okp))), max(rcB(okp)));
    res = img - interp1(rcB(okp), prof(okp), Rc, 'linear');
    resS = conv2(res, K, 'same') ./ nrm; nR = noiseSm;
    rIn = max(1.5 * pix, 0.15); rOut = max(3 * pix, 0.3);
    for i = 2:ny - 1
        for jj2 = 2:nx - 1
            if ~region(i, jj2), continue; end
            nb = resS(i-1:i+1, jj2-1:jj2+1); v0 = nb(2, 2); nb(2, 2) = -inf;
            if ~(v0 > max(nb(:))), continue; end
            dR = hypot(Xg - Xg(i, jj2), Yg - Yg(i, jj2));
            ring = resS(dR >= rIn & dR <= rOut);
            if numel(ring) < 6, continue; end
            ex = v0 - median(ring);
            nd = max(resK * nR * sqrt(max(img(i, jj2), 1) / max(bg, 1)), beadFrac * dmax);
            q.cands(end + 1, :) = [Xg(i, jj2) Yg(i, jj2) ex];
            if ex / nd > best.score, best = struct('score', ex / nd, 'i', i, 'j', jj2, 'A', resS, 'prom', ex, 'need', nd); end
        end
    end
end
if best.i == 0, return; end
bi = best.i; bj = best.j; A = best.A;
% sub-pixel: a parabola through the peak and its neighbours, in x and in y
ox = parab(A(bi, bj - 1), A(bi, bj), A(bi, bj + 1));
oy = parab(A(bi - 1, bj), A(bi, bj), A(bi + 1, bj));
q.bead = [Xg(bi, bj) + ox * median(diff(xv)), Yg(bi, bj) + oy * median(diff(yv))];
q.prom = best.prom; q.promNeed = best.need;
q.beadSeen = best.score >= 1;
q.arrow = q.bead - q.c;
q.len = hypot(q.arrow(1), q.arrow(2));
end

function prom = topoProm(A, i0, j0, allowed)
% the height of the peak A(i0, j0) above the highest level at which its
% patch (8-connected pixels >= level) reaches a brighter pixel or leaves
% the allowed region
pk = A(i0, j0);
lo = min(A(:)); hi = pk;
if ~escapes(lo), prom = pk - lo; return; end
for it = 1:18
    L = (lo + hi) / 2;
    if escapes(L), lo = L; else, hi = L; end
end
prom = pk - lo;

    function tf = escapes(L)
        [nr, nc] = size(A);
        seen = false(nr, nc); seen(i0, j0) = true;
        stack = [i0 j0]; tf = false;
        while ~isempty(stack)
            p = stack(end, :); stack(end, :) = [];
            for di = -1:1
                for dj = -1:1
                    a = p(1) + di; b2 = p(2) + dj;
                    if a < 1 || b2 < 1 || a > nr || b2 > nc || seen(a, b2) || A(a, b2) < L, continue; end
                    if A(a, b2) > pk || ~allowed(a, b2), tf = true; return; end
                    seen(a, b2) = true; stack(end + 1, :) = [a b2]; %#ok<AGROW>
                end
            end
        end
    end
end

function [c, r] = circleFit(P)
% algebraic (Kasa) circle fit
x = P(:, 1); y = P(:, 2);
A = [x y ones(size(x))];
s = A \ (x.^2 + y.^2);
c = s(1:2)' / 2;
r = sqrt(max(s(3) + sum(c.^2), 0));
end

function o = parab(a, b0, c)
den = a - 2 * b0 + c;
if den >= 0 || ~isfinite(den), o = 0; return; end
o = max(-0.5, min(0.5, 0.5 * (a - c) / den));
end

function v = fieldOr(s, f, d)
if isfield(s, f) && ~isempty(s.(f)), v = s.(f); else, v = d; end
end
