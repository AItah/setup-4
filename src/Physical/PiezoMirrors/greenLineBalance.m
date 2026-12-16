function q = greenLineBalance(p, pos, c, opts)
% greenLineBalance - the y symmetry of one line scan of the GREEN spot (or
% one row of a YZ scan): how much more light lies on one side of a fold
% centre than on the other. Green alignment only (alignGreenLine); the STED
% routines do not use it.
%
%   q = greenLineBalance(p, pos, c)        % folded at c (um)
%   q = greenLineBalance(p, pos, [])       % folded at the line's own centre
%   q = greenLineBalance(p, pos, c, struct('W', 1.2))
%
% p: counts (kcps) along the line; pos: the positions (um).
% Background: the median of the nEdge (5) points at each end of the line
% (the fluorescent film's level at this height); the light = the line minus it.
% q.balance = sum(left - right) / sum(|left| + |right|), with left = c - u
%   and right = c + u for 0 < u <= W (W = 1.2 um, 0.05 um steps,
%   interpolated). +1: all the light on the - side (lower y); 0: both sides
%   the same; -1: all on the + side. It does not change with the laser power.
% q.centre: the line's own mirror-symmetry centre (the fold that leaves the
%   least asymmetry, within maxOff = 0.6 um of the line's middle) - for the
%   line through the focus.
% q.peak, q.peakLevel: the brightest point (refined) and its height above the
%   background.
% q.bg, q.noise (point-to-point noise of the ends / sqrt 2), q.signal (rms of
%   the light within W, in noise units), q.asym (the asymmetry left at c,
%   0 = mirror symmetric), q.ok (signal >= minSignal = 3 and the fold
%   window inside the line), q.reason (why not ok).
%
% On the scans of 15 Dec 2026 (sample "Loki"): the rows of the YZ scan
% image_20261215_164453 folded at the in-focus centre give +0.8..+0.99 from
% 1 to 5 um below the focus; the XZ scan 164329 gives about 0 (symmetric).

if nargin < 3, c = []; end
if nargin < 4 || isempty(opts), opts = struct(); end
W = opt(opts, 'W', 1.2);
nEdge = opt(opts, 'nEdge', 5);
minSignal = opt(opts, 'minSignal', 3);
maxOff = opt(opts, 'maxOff', 0.6);
du = 0.05;

q = struct('balance', NaN, 'centre', NaN, 'peak', NaN, 'peakLevel', NaN, 'bg', NaN, 'noise', NaN, ...
    'signal', 0, 'asym', NaN, 'c', NaN, 'W', W, 'ok', false, 'reason', '');
p = double(p(:)');
pos = double(pos(:)');
n = numel(p);
if n ~= numel(pos) || n < 2 * nEdge + 5
    q.reason = 'too few points';
    return
end
if any(~isfinite(p)) || any(~isfinite(pos))
    q.reason = 'not a number in the line';
    return
end
[pos, ix] = sort(pos);
p = p(ix);
e1 = 1:nEdge; e2 = n - nEdge + 1:n;
q.bg = median(p([e1 e2]));
q.noise = max(1, std([diff(p(e1)) diff(p(e2))]) / sqrt(2));
res = p - q.bg;
u = du:du:W;

% the line's own centre: the fold with the least asymmetry
mid = (pos(1) + pos(end)) / 2;
best = Inf;
for cc = mid + (-maxOff:0.01:maxOff)
    a = interp1(pos, res, cc + u);
    b = interp1(pos, res, cc - u);
    if any(~isfinite(a)) || any(~isfinite(b)), continue; end
    sc = sum((a - b).^2) / max(sum(a.^2 + b.^2), eps);
    if sc < best, best = sc; q.centre = cc; end
end

% the brightest point
[pk, k] = max(res);
q.peak = pos(k); q.peakLevel = pk;
if k > 1 && k < n
    y3 = res(k - 1:k + 1); x3 = pos(k - 1:k + 1);
    cf = polyfit(x3 - x3(2), y3, 2);
    if cf(1) < 0
        xm = -cf(2) / (2 * cf(1));
        if abs(xm) <= max(abs(x3 - x3(2)))
            q.peak = x3(2) + xm;
            q.peakLevel = polyval(cf, xm);
        end
    end
end

if isempty(c) || ~isfinite(c), c = q.centre; end
q.c = c;
if ~isfinite(c)
    q.reason = 'no centre';
    return
end
a = interp1(pos, res, c + u);
b = interp1(pos, res, c - u);
if any(~isfinite(a)) || any(~isfinite(b))
    q.reason = sprintf('the fold window (+-%.2f um around %.3f) is not inside the line', W, c);
    return
end
q.balance = sum(b - a) / max(sum(abs(b) + abs(a)), eps);
q.asym = sqrt(sum((a - b).^2) / max(sum(a.^2 + b.^2), eps));
inW = abs(pos - c) <= W;
q.signal = sqrt(mean(res(inW).^2)) / q.noise;
q.ok = q.signal >= minSignal;
if ~q.ok, q.reason = sprintf('weak: signal %.1f x the noise (needs %g)', q.signal, minSignal); end
end

function v = opt(s, name, default)
if isfield(s, name) && ~isempty(s.(name)), v = s.(name); else, v = default; end
end
