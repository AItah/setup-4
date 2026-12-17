function q = lineSymmetry(p, xv, opts)
% lineSymmetry - how symmetric is one line scan across the bead (for
% alignStedLine): the line is folded at the centre of the bead's shadow and
% the two halves are compared.
%
%   q = lineSymmetry(p, xv);
%   q = lineSymmetry(p, xv, struct('hint', -1.2, 'rFold', 1.5));
%
% p: the line (e.g. kcps), xv: its positions (um, increasing). "Left" =
% the lower positions: left for a line along x, below for a line along y.
% On the surface reflection the bead is a dark shadow (with a faint bright
% rim around it). The surface level is taken from the two ends of the line
% (endFrac of the points at each end) and subtracted: J = p - background
% (negative in the shadow, positive on the rim).
%
% q.xc       centre of the shadow on the line (um): the weighted centre of
%            the shadow's depth around the darkest point (near hint, within
%            searchR)
% q.balance  signed: sum(left - right) / sum(|left| + |right|), the line
%            folded at xc, within rFold of it. 0 = both halves the same;
%            + = the left half is brighter (shallower shadow / brighter rim
%            on the left), - = the right half is brighter.
% q.A        unsigned: sum|left - right| / sum(|left| + |right|)
% q.depth    background - the darkest point (smoothed)
% q.bg, q.noise  surface level and its noise per point (from the ends)
% q.lost     true = no shadow clearly deeper than the noise
% q.fold     [d; left; right] the folded halves (for the plots)
%
% The bead itself (inside the shadow - not the background's walls and rim):
% q.core     signed balance of the light INSIDE the shadow: the line folded
%            at the middle between the shadow's walls (where it is half as
%            deep), compared within coreFrac (0.7) of the half-width:
%            sum(left - right) / sum(left + right) of the counts there.
%            + = more light in the left (lower) half of the shadow.
% q.coreC    that middle (um);  q.halfW  the half-width at half depth (um)
% q.coreRange [lo hi] the part of the line that is compared (um)
% q.bead     true = the bead's own feature is there: a bump in the middle of
%            the shadow's floor with a deep on each side, the bump at least
%            beadFrac (0.04) of the shadow's depth above the higher deep and
%            3x the (photon) noise there
% q.bump     that height (kcps);  q.beadX [deep left, bump, deep right] (um)
%
% The outside (the background's walls and rim, beyond the bead's part):
% q.outer    signed balance of J (line - surface) folded at the same middle,
%            from coreFrac x the half-width out to rFold:
%            sum(left - right) / sum(|left| + |right|)
%
% The arrow along the line (3 Dec 2026): the bead's position minus the
% middle between the walls (q.coreC), um; + = the bead on the right (upper)
% side. The bead: the bright point inside 0.9 x the half-width that stands
% out most - its height above the higher of the lowest points on its way
% left and right to brighter ground; seen when that is at least arrowK (3)
% x the point-to-point noise there and arrowFrac (0.02) x the depth.
% q.arrow, q.arrowSeen, q.beadPos (um), q.arrowProm / q.arrowNeed (kcps),
% q.noisePP (point-to-point noise at the surface level)
%
% A fixed middle (opts.foldAt, um along the line; opts.foldHalfW, um - 3 Dec
% 2026, the user: the middle is the circle's middle from the plane's xy
% scan, the same point for every line until the next xy scan): every fold
% (whole line, inside, outside, the arrow) is at foldAt, the inside's width
% from foldHalfW. q.foldAt the fold used; q.wallMid / q.wallHalfW the
% line's own walls (for comparison); q.xc is still the shadow's measured
% centre (the line follows it).

if nargin < 3 || isempty(opts), opts = struct(); end
hint    = fieldOr(opts, 'hint', []);
searchR = fieldOr(opts, 'searchR', 1);
rFold   = fieldOr(opts, 'rFold', 1.5);
endFrac = fieldOr(opts, 'endFrac', 0.12);
lostK   = fieldOr(opts, 'lostK', 8);

p = double(p(:)'); xv = double(xv(:)');
if numel(p) ~= numel(xv), error('lineSymmetry:size', 'The line has %d points but %d positions.', numel(p), numel(xv)); end
n = numel(p);
nEnd = max(3, round(endFrac * n));
ends = [p(1:nEnd) p(end-nEnd+1:end)];
bg = median(ends);
noise = max(1.4826 * median(abs(ends - bg)), eps);
J = p - bg;
sm = conv(p, ones(1, 3) / 3, 'same'); sm([1 end]) = p([1 end]);

coreFrac = fieldOr(opts, 'coreFrac', 0.7);
beadFrac = fieldOr(opts, 'beadFrac', 0.04);
arrowRegion = fieldOr(opts, 'arrowRegion', 0.9);
arrowK      = fieldOr(opts, 'arrowK', 3);
arrowFrac   = fieldOr(opts, 'arrowFrac', 0.02);
foldAt      = fieldOr(opts, 'foldAt', []);
foldHalfW   = fieldOr(opts, 'foldHalfW', []);
q = struct('xc', NaN, 'balance', NaN, 'A', NaN, 'depth', NaN, 'bg', bg, 'noise', noise, 'lost', true, ...
    'fold', zeros(3, 0), 'xMin', NaN, 'core', NaN, 'coreC', NaN, 'halfW', NaN, 'coreRange', [NaN NaN], ...
    'bead', false, 'bump', 0, 'beadX', [NaN NaN NaN], 'outer', NaN, ...
    'arrow', NaN, 'arrowSeen', false, 'beadPos', NaN, 'arrowProm', NaN, 'arrowNeed', NaN, 'noisePP', NaN, ...
    'foldAt', NaN, 'wallMid', NaN, 'wallHalfW', NaN);

% darkest point (near the hint)
w = true(1, n);
if ~isempty(hint) && isfinite(hint), w = abs(xv - hint) <= searchR; end
w([1:nEnd end-nEnd+1:end]) = false;
if ~any(w), return; end
t = sm; t(~w) = inf;
[mn, k] = min(t);
q.xMin = xv(k);
q.depth = bg - mn;
if q.depth < lostK * noise, return; end

% centre: weighted centre of the shadow's depth around the darkest point,
% three times (the rim does not pull it)
aJ = max(-J, 0); aJ(aJ < 2 * noise) = 0;
xc = xv(k);
for it = 1:3
    s = abs(xv - xc) <= min(rFold, 0.9);
    if sum(aJ(s)) <= 0, break; end
    xc = sum(xv(s) .* aJ(s)) / sum(aJ(s));
end
q.xc = xc;

% fold at xc - or at the fixed middle (foldAt: the circle's middle from the
% plane's xy scan, the same point for every line until the next xy scan)
fixedFold = ~isempty(foldAt) && isfinite(foldAt);
if fixedFold, xF = foldAt; else, xF = xc; end
q.foldAt = xF;
dx = median(diff(xv));
dMax = min([rFold, xF - xv(1), xv(end) - xF]);
if dMax < 3 * dx, return; end
d = dx / 2 : dx : dMax;
L = interp1(xv, J, xF - d, 'linear');
R = interp1(xv, J, xF + d, 'linear');
ok = isfinite(L) & isfinite(R);
L = L(ok); R = R(ok); d = d(ok);
den = sum(abs(L) + abs(R));
if den <= 0, return; end
q.balance = sum(L - R) / den;
q.A = sum(abs(L - R)) / den;
q.fold = [d; L; R];
q.lost = false;

% the bead itself: the light inside the shadow, folded at the middle
% between the walls (half-depth crossings on each side of the darkest point)
half = bg - q.depth / 2;
i1 = find(sm(1:k) >= half, 1, 'last');
i2 = k - 1 + find(sm(k:end) >= half, 1);
wallsOk = ~(isempty(i1) || isempty(i2) || i1 >= k || i2 <= k);
if wallsOk
    x1 = xv(i1) + (half - sm(i1)) / (sm(i1 + 1) - sm(i1)) * (xv(i1 + 1) - xv(i1));
    x2 = xv(i2 - 1) + (half - sm(i2 - 1)) / (sm(i2) - sm(i2 - 1)) * (xv(i2) - xv(i2 - 1));
    q.wallMid = (x1 + x2) / 2; q.wallHalfW = (x2 - x1) / 2;
end
if fixedFold
    % the fixed middle (and the circle's radius as the half-width)
    q.coreC = foldAt;
    if ~isempty(foldHalfW) && isfinite(foldHalfW), q.halfW = foldHalfW;
    elseif wallsOk, q.halfW = q.wallHalfW;
    else, return; end
else
    if ~wallsOk, return; end
    q.coreC = q.wallMid; q.halfW = q.wallHalfW;
end
dC = dx / 2 : dx : coreFrac * q.halfW;
if numel(dC) < 2, return; end
Lc = interp1(xv, p, q.coreC - dC, 'linear');
Rc = interp1(xv, p, q.coreC + dC, 'linear');
okC = isfinite(Lc) & isfinite(Rc);
if nnz(okC) < 2 || sum(Lc(okC) + Rc(okC)) <= 0, return; end
q.core = sum(Lc(okC) - Rc(okC)) / sum(Lc(okC) + Rc(okC));
q.coreRange = q.coreC + [-1 1] * max(dC(okC));

% the outside: walls and rim beyond the bead's part, folded at the same middle
dMaxO = min([rFold, q.coreC - xv(1), xv(end) - q.coreC]);
dO = max(dC(okC)) + dx : dx : dMaxO;
if numel(dO) >= 2
    LO = interp1(xv, J, q.coreC - dO, 'linear');
    RO = interp1(xv, J, q.coreC + dO, 'linear');
    okO = isfinite(LO) & isfinite(RO);
    denO = sum(abs(LO(okO)) + abs(RO(okO)));
    if nnz(okO) >= 2 && denO > 0, q.outer = sum(LO(okO) - RO(okO)) / denO; end
end

% the bead's own feature: a bump in the middle of the floor, a deep each side
inB = abs(xv - q.coreC) <= 0.4 * q.halfW;
inC = abs(xv - q.coreC) <= 0.9 * q.halfW;
if nnz(inB) >= 3
    tB = sm; tB(~inB) = -inf;
    [bumpV, ib] = max(tB);
    jB = find(inB);
    if ib > jB(1) && ib < jB(end)                       % a real bump, not the edge of a slope
        sL = find(inC & xv < xv(ib)); sR = find(inC & xv > xv(ib));
        if ~isempty(sL) && ~isempty(sR)
            [mL, iL] = min(sm(sL)); [mR, iR] = min(sm(sR));
            prom = bumpV - max(mL, mR);
            noiseB = noise * sqrt(max(bumpV, 1) / max(bg, 1)) / sqrt(3);   % photon noise there (3-point mean)
            q.bump = prom;
            q.beadX = [xv(sL(iL)), xv(ib), xv(sR(iR))];
            q.bead = prom >= max(3 * noiseB, beadFrac * q.depth);
        end
    end
end

% the arrow along the line: the bead (the bright point inside the shadow
% that stands out most) minus the middle between the walls. "Stands out":
% its height above the higher of the two lowest points on its way left and
% right to brighter ground (or to the edge of 0.9 x the half-width) - a
% bump between two deeps, or a spot on one wall with a dip before the wall
% rises. Noise from point to point at the line's ends (their levels may
% differ), scaled to the level there (photon noise).
dEnds = [diff(p(1:nEnd)) diff(p(end-nEnd+1:end))];
q.noisePP = max(1.4826 * median(abs(dEnds)) / sqrt(2), eps);
inA = abs(xv - q.coreC) <= arrowRegion * q.halfW;
bestS = -inf;
for i = find(inA)
    if i < 2 || i > n - 1 || ~(p(i) > p(i - 1) && p(i) >= p(i + 1)), continue; end
    lb = p(i); j = i - 1;
    while j >= 1 && inA(j) && p(j) <= p(i), lb = min(lb, p(j)); j = j - 1; end
    rb = p(i); j = i + 1;
    while j <= n && inA(j) && p(j) <= p(i), rb = min(rb, p(j)); j = j + 1; end
    pr = p(i) - max(lb, rb);
    nd = max(arrowK * q.noisePP * sqrt(max(p(i), 1) / max(bg, 1)), arrowFrac * q.depth);
    if pr / nd > bestS
        bestS = pr / nd;
        den = p(i - 1) - 2 * p(i) + p(i + 1); off = 0;
        if den < 0, off = max(-0.5, min(0.5, 0.5 * (p(i - 1) - p(i + 1)) / den)); end
        q.beadPos = xv(i) + off * median(diff(xv)); q.arrowProm = pr; q.arrowNeed = nd;
    end
end
if isfinite(q.beadPos)
    q.arrowSeen = bestS >= 1;
    q.arrow = q.beadPos - q.coreC;
end
end

function v = fieldOr(s, f, d)
if isfield(s, f) && ~isempty(s.(f)), v = s.(f); else, v = d; end
end
