function D = donutScore(img, x, y, opts)
% donutScore - how good a donut an xy scan of a gold bead shows (STED beam).
%
%   D = donutScore(img, x, y)          img rows = y, columns = x (kcps)
%   D = donutScore(img, x, y, struct('wUneven', 1, 'nAngles', 24))
%
% 1. Smooth 3x3; the background is the median of the scan's outer frame.
% 2. The light (above 25% of the top): its centroid and its mean radius R.
% 3. The dark middle: the darkest point within 0.6 R of the centroid.
% 4. Rays from the dark middle at nAngles angles: the ring's peak on each ray
%    (beyond 0.25 R) and its radius.
%   null   = light at the dark middle (the unsmoothed pixel there, so a sharp
%            null is not filled by the smoothing) / mean ring peak (0 = black)
%   uneven = std / mean of the ring peaks                 (0 = even ring)
%   round  = std / mean of the ring radii
%   cost   = null + wUneven * uneven * (1 - null)         (lower = better donut)
%   (the ring's evenness counts only as far as the middle is dark: a filled
%   spot is "even" too, so on its own it would pull away from the donut)
% kind: 'donut' (null < 0.5), 'partial' (0.5..0.8) or 'spot' (filled, >= 0.8);
% cut = the share of rays whose peak is at the scan's edge (ring not all in).
% D.ok is false (cost NaN) when there is no light above the noise.

if nargin < 4 || isempty(opts), opts = struct(); end
o = struct('wUneven', 1, 'nAngles', 24, 'lightFrac', 0.25);
fn = fieldnames(opts);
for k = 1:numel(fn), o.(fn{k}) = opts.(fn{k}); end

x = double(x(:)'); y = double(y(:)'); I = double(img);
D = struct('ok', false, 'reason', '', 'kind', '', 'x', NaN, 'y', NaN, 'cx', NaN, 'cy', NaN, ...
    'radius', NaN, 'null', NaN, 'uneven', NaN, 'round', NaN, 'cut', NaN, 'cost', NaN, ...
    'peak', NaN, 'bg', NaN, 'noise', NaN, 'angles', [], 'ringPeak', [], 'ringR', []);
if isempty(I) || ~isequal(size(I), [numel(y) numel(x)]) || numel(x) < 7 || numel(y) < 7
    D.reason = 'the scan is too small or its size does not match its axes'; return;
end
I(~isfinite(I)) = 0;

% 1. smooth, background, noise
k3 = ones(3);
S = conv2(I, k3, 'same') ./ conv2(ones(size(I)), k3, 'same');
fr = true(size(S)); fr(3:end - 2, 3:end - 2) = false;
D.bg = median(S(fr));
D.noise = 1.4826 * median(abs(S(fr) - D.bg));
J = S - D.bg;
top = max(J(:));
D.peak = top + D.bg;
if ~(top > 0) || top < 5 * max(D.noise, 1e-9)
    D.reason = sprintf('no light above the noise (top %.0f over a background %.0f, noise %.0f)', ...
        max(top, 0), D.bg, D.noise);
    return;
end

% 2. the light: centroid and mean radius
[X, Y] = meshgrid(x, y);
w = J .* (J > o.lightFrac * top);
D.cx = sum(w(:) .* X(:)) / sum(w(:)); D.cy = sum(w(:) .* Y(:)) / sum(w(:));
dd = hypot(X - D.cx, Y - D.cy);
R = sum(w(:) .* dd(:)) / sum(w(:));
px = min(abs(diff(x(1:2))), abs(diff(y(1:2))));
R = max(R, 1.5 * px);

% 3. the dark middle near the centroid
inner = dd <= max(0.6 * R, 1.5 * px);
Jin = J; Jin(~inner) = Inf;
[~, kmin] = min(Jin(:));
D.x = X(kmin); D.y = Y(kmin);

% 4. rays from the dark middle
ang = (0:o.nAngles - 1) * 2 * pi / o.nAngles;
rr = 0:px / 2:max(2.5 * R, 4 * px);
pk = nan(1, o.nAngles); pr = nan(1, o.nAngles); atEdge = false(1, o.nAngles);
for a = 1:o.nAngles
    v = interp2(X, Y, J, D.x + rr * cos(ang(a)), D.y + rr * sin(ang(a)), 'linear', NaN);
    ok = isfinite(v) & rr >= 0.25 * R;
    if ~any(ok), atEdge(a) = true; continue; end
    vv = v; vv(~ok) = -Inf;
    [pk(a), j] = max(vv);
    pr(a) = rr(j);
    lastOk = find(isfinite(v), 1, 'last');
    atEdge(a) = j >= lastOk - 1 && lastOk < numel(rr);     % still rising where the scan ends
end
good = isfinite(pk) & pk > 0;
if nnz(good) < max(4, o.nAngles / 3)
    D.reason = 'the ring could not be traced (too few rays inside the scan)';
    return;
end
c0 = max(I(kmin) - D.bg, 0);          % the unsmoothed pixel at the dark middle
D.angles = ang; D.ringPeak = pk; D.ringR = pr;
D.radius = mean(pr(good));
D.null = c0 / mean(pk(good));
D.uneven = std(pk(good)) / mean(pk(good));
D.round = std(pr(good)) / mean(pr(good));
D.cut = mean(atEdge);
D.cost = D.null + o.wUneven * D.uneven * max(0, 1 - D.null);
if D.null < 0.5, D.kind = 'donut'; elseif D.null < 0.8, D.kind = 'partial'; else, D.kind = 'spot'; end
D.ok = true;
end
