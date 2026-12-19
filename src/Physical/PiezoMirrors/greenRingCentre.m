function R = greenRingCentre(img, x, y, opts)
% greenRingCentre - the middle of the green spot or ring in an xy scan
% (GREEN alignment only: used by alignGreenLine).
%
%   R = greenRingCentre(img, x, y)          img: ny x nx (rows = y), x, y in um
%   R = greenRingCentre(img, x, y, struct('hint', [x0 y0]))
%
% Near the focus the light is a filled spot; away from it a RING (a circle
% with a darker middle), often brighter on one side (a crescent). The middle:
%   1. background = the median of the image's border; noise = its spread.
%   2. a first middle: the centroid of the light above 30% of the peak
%      (smoothed 3x3), the part connected to the brightest pixel.
%   3. rays from there every 15 deg; on each, the brightest point = the
%      ring's ridge. It is a RING when the ridge lies away from the middle
%      (median radius >= 1.5 pixels) and the middle is darker than 80% of
%      the ridge. Then a circle is fitted through the ridge points of the
%      rays that are clearly lit (above 20% of the brightest ray and 4x the
%      noise): with >= 6 rays covering >= 200 deg it is a full 'ring';
%      >= 5 rays over >= 120 deg a 'partial ring' (less sure); up to 4 times, the
%      rays again from the fitted middle. The rays start from the centroid and
%      from 8 points around it (a crescent's centroid lies on its bright arc);
%      the ring with the most lit rays wins. No ring: a SPOT, the centroid of the
%      light above 50% of the peak, connected to the brightest pixel.
%
% R: ok, x, y (um), kind ('ring' | 'partial ring' | 'spot' | ''), radius
% (um, the ring's; the spot's half width), peak (above the background), bg,
% noise, ridge (k x 2, the ridge points used [x y]), arc (deg covered),
% reason (why not ok, or a note).

if nargin < 4, opts = struct(); end
R = struct('ok', false, 'x', NaN, 'y', NaN, 'kind', '', 'radius', NaN, 'peak', NaN, 'bg', NaN, 'noise', NaN, ...
    'ridge', zeros(0, 2), 'arc', 0, 'reason', '');
if nargin < 3 || isempty(img), R.reason = 'no image'; return; end
img = double(img); x = double(x(:)'); y = double(y(:)');
if ~isequal(size(img), [numel(y) numel(x)])
    if isequal(size(img), [numel(x) numel(y)]), img = img'; else, R.reason = 'image size unlike x, y'; return; end
end
[ny, nx] = size(img);
if nx < 7 || ny < 7, R.reason = 'image too small (< 7 x 7)'; return; end
px = abs(median(diff(x))); py = abs(median(diff(y))); pxl = mean([px py]);

% 1. background and noise from the border
bd = [img(1, :), img(end, :), img(2:end - 1, 1)', img(2:end - 1, end)'];
bd = bd(isfinite(bd));
if isempty(bd), R.reason = 'no border values'; return; end
bg = median(bd); noise = 1.4826 * median(abs(bd - bg));
img(~isfinite(img)) = bg;
A = img - bg;
As = conv2(padarray3(A), ones(3) / 9, 'valid');
pk = max(As(:));
R.bg = bg; R.noise = noise; R.peak = pk;
if ~(pk > 5 * max(noise, 1e-9))
    R.reason = sprintf('no clear light (peak %.0f above the background, noise %.0f)', pk, noise);
    return
end
[X, Y] = meshgrid(x, y);

% 2. a first middle: the light above 30% of the peak, connected to the brightest pixel
[~, im] = max(As(:));
M = connected(As > 0.3 * pk, im);
w = As .* M;
cx = sum(w(:) .* X(:)) / sum(w(:)); cy = sum(w(:) .* Y(:)) / sum(w(:));
if isfield(opts, 'hint') && numel(opts.hint) == 2 && all(isfinite(opts.hint))
    % (a hint only decides between two separate lit parts)
    if ~M(nearestIdx(x, y, opts.hint)) && As(nearestIdx(x, y, opts.hint)) > 0.3 * pk
        M = connected(As > 0.3 * pk, nearestIdx(x, y, opts.hint));
        w = As .* M;
        cx = sum(w(:) .* X(:)) / sum(w(:)); cy = sum(w(:) .* Y(:)) / sum(w(:));
    end
end

% 3. rays: ring or spot. A crescent's centroid lies ON its bright arc, where
%    the rays see no ring; so the rays start from the centroid AND from 8
%    points around it (half the light's radius away); every start that ends
%    on a ring (checked again from the ring's own middle) is a candidate; the
%    one with the most lit rays, then the closest fit, wins
F = griddedInterpolant({y, x}, As, 'linear', 'none');
ang = (0:15:345) * pi / 180;
rL = sqrt(sum(M(:)) * px * py / pi);
starts = [cx cy; cx + 0.5 * rL * cos((0:7)' * pi / 4), cy + 0.5 * rL * sin((0:7)' * pi / 4)];
bestC = [];
for s0 = 1:size(starts, 1)
    C = rayRing(F, starts(s0, :), ang, x, y, pxl, noise);
    if isempty(C), continue; end
    if isempty(bestC) || C.nLit > bestC.nLit || (C.nLit == bestC.nLit && C.resid < bestC.resid)
        bestC = C;
    end
end
kind = 'spot';
if ~isempty(bestC)
    kind = bestC.kind; cx = bestC.x; cy = bestC.y;
    R.ridge = bestC.ridge; R.arc = bestC.arc; R.radius = bestC.r;
end

if strcmp(kind, 'spot')
    % the centroid of the light above 50% of the peak, connected to the brightest pixel
    M = connected(As > 0.5 * pk, im);
    w = As .* M;
    cx = sum(w(:) .* X(:)) / sum(w(:)); cy = sum(w(:) .* Y(:)) / sum(w(:));
    R.radius = sqrt(sum(M(:)) * px * py / pi);
    R.ridge = zeros(0, 2); R.arc = 0;
end
R.x = cx; R.y = cy; R.kind = kind;
R.ok = isfinite(cx) && isfinite(cy);
if strcmp(kind, 'partial ring')
    R.reason = sprintf('only %.0f deg of the ring is lit: the middle is less sure', R.arc);
end
end

% ---------------------------------------------------------------------
function C = rayRing(F, c, ang, x, y, pxl, noise)
% rays from c: the brightest point on each = the ridge; a RING when the
% ridge lies away from c (median >= 1.5 pixels) and c is darker than 80% of
% the ridge; then a circle through the lit rays' ridge points, the rays again
% from its middle (at most 4 times). [] = no ring from this start.
C = [];
cx = c(1); cy = c(2);
for it = 1:4
    rMax = 0.95 * min([cx - min(x), max(x) - cx, cy - min(y), max(y) - cy]);
    if rMax < 3 * pxl, C = []; return; end
    rv = 0:pxl / 2:rMax;
    rr = NaN(1, numel(ang)); pv = NaN(1, numel(ang));
    for a = 1:numel(ang)
        v = F([cy + rv(:) * sin(ang(a)), cx + rv(:) * cos(ang(a))]);
        [pv(a), j] = max(v);
        if j > 2 && j < numel(rv) - 1, rr(a) = rv(j); end     % (brightest at the start or the end: no ridge)
    end
    mid = F([cy cx]);
    lit = isfinite(rr) & pv > 0.2 * max(pv) & pv > 4 * noise;
    isRing = sum(lit) >= 5 && median(rr(lit)) >= 1.5 * pxl && mid < 0.8 * median(pv(lit));
    if ~isRing, C = []; return; end
    arc = coverage(ang(lit));
    if sum(lit) >= 6 && arc >= 200
        kind = 'ring';
    elseif sum(lit) >= 5 && arc >= 120
        kind = 'partial ring';
    else
        C = []; return
    end
    px1 = cx + rr(lit) .* cos(ang(lit)); py1 = cy + rr(lit) .* sin(ang(lit));
    [fx, fy, fr] = circleFit(px1, py1);
    if ~(isfinite(fx) && fx > min(x) && fx < max(x) && fy > min(y) && fy < max(y) && fr > pxl && fr < rMax * 1.5)
        C = []; return
    end
    resid = sqrt(mean((hypot(px1 - fx, py1 - fy) - fr) .^ 2));
    C = struct('kind', kind, 'x', fx, 'y', fy, 'r', fr, 'arc', arc, 'nLit', sum(lit), 'resid', resid, ...
        'ridge', [px1(:) py1(:)]);
    moved = hypot(fx - cx, fy - cy);
    cx = fx; cy = fy;
    if moved < pxl / 4, return; end
end
% (still moving after 4 fits: the last rays were from the previous middle - check from this one)
if ~isempty(C)
    C2 = rayRing(F, [cx cy], ang, x, y, pxl, noise);
    if isempty(C2) || hypot(C2.x - cx, C2.y - cy) > pxl, C = []; else, C = C2; end
end
end

function P = padarray3(A)
% replicate the edge by one pixel (no toolbox)
P = A([1 1:end end], :); P = P(:, [1 1:end end]);
end

function M = connected(mask, seed)
% the part of mask connected (8 neighbours) to the pixel seed
M = false(size(mask));
if ~mask(seed), M(seed) = true; return; end
M(seed) = true;
k = ones(3);
while true
    G = conv2(double(M), k, 'same') > 0 & mask;
    if isequal(G, M), break; end
    M = G;
end
end

function i = nearestIdx(x, y, p)
[~, ix] = min(abs(x - p(1))); [~, iy] = min(abs(y - p(2)));
i = sub2ind([numel(y) numel(x)], iy, ix);
end

function d = coverage(a)
% degrees of the circle covered by the angles a (360 minus the biggest gap)
a = sort(mod(a(:)', 2 * pi));
if numel(a) < 2, d = 0; return; end
g = [diff(a), 2 * pi - a(end) + a(1)];
d = (2 * pi - max(g)) * 180 / pi + 15;      % (+ one ray's width)
d = min(d, 360);
end

function [cx, cy, r] = circleFit(px, py, w)
% algebraic (Kasa) circle fit; w: weights (default all 1)
px = px(:); py = py(:);
if nargin < 3, w = ones(size(px)); end
sw = sqrt(max(w(:), 0));
Ab = [px, py, ones(size(px))] .* sw;
b = -(px .^ 2 + py .^ 2) .* sw;
if rank(Ab) < 3, cx = NaN; cy = NaN; r = NaN; return; end
s = Ab \ b;
cx = -s(1) / 2; cy = -s(2) / 2;
r2 = cx ^ 2 + cy ^ 2 - s(3);
if r2 <= 0, cx = NaN; cy = NaN; r = NaN; return; end
r = sqrt(r2);
end
