function Y = greenYZBalance(img, yv, zv, opts)
% greenYZBalance - read a YZ scan of the GREEN spot: where the focus is, the
% spot's centre there, and the y balance of every row folded at that centre
% (greenLineBalance), averaged below and above the focus. Green alignment
% only (alignGreenLine).
%
%   Y = greenYZBalance(img, yv, zv)
%   img: nz x ny (rows = z, columns = y); yv (um), zv (um).
%
% Y.zFocus: the row where the film is brightest (its background level);
% Y.centre: the mirror-symmetry centre of the 3 rows around it, together;
% Y.D: each row's balance (NaN where the row has no clear signal);
% Y.below / Y.above: the mean balance of the rows more than 0.6 um below /
% above the focus (+ = the light on the - y side); Y.nBelow / Y.nAbove rows.
% Straight like the XZ: both near 0.

if nargin < 4 || isempty(opts), opts = struct(); end
img = double(img);
yv = double(yv(:)'); zv = double(zv(:)');
nz = numel(zv);
Y = struct('zFocus', NaN, 'centre', NaN, 'D', NaN(nz, 1), 'sig', zeros(nz, 1), 'below', NaN, 'above', NaN, ...
    'nBelow', 0, 'nAbove', 0, 'ok', false, 'reason', '');
if ~isequal(size(img), [nz numel(yv)])
    Y.reason = 'the image does not match its axes';
    return
end
bg = zeros(nz, 1);
for r = 1:nz
    q = greenLineBalance(img(r, :), yv, [], opts);
    bg(r) = q.bg;
end
[~, rf] = max(bg);
Y.zFocus = zv(rf);
rr = max(1, rf - 1):min(nz, rf + 1);
qf = greenLineBalance(mean(img(rr, :), 1), yv, [], opts);
Y.centre = qf.centre;
if ~isfinite(Y.centre)
    Y.reason = 'no centre at the focus';
    return
end
for r = 1:nz
    q = greenLineBalance(img(r, :), yv, Y.centre, opts);
    Y.sig(r) = q.signal;
    if q.ok, Y.D(r) = q.balance; end
end
dz = zv(:) - Y.zFocus;
bel = dz < -0.6 & isfinite(Y.D);
abv = dz > 0.6 & isfinite(Y.D);
Y.nBelow = sum(bel); Y.nAbove = sum(abv);
if Y.nBelow > 0, Y.below = mean(Y.D(bel)); end
if Y.nAbove > 0, Y.above = mean(Y.D(abv)); end
Y.ok = Y.nBelow > 0 || Y.nAbove > 0;
if ~Y.ok, Y.reason = 'no row with a clear signal off the focus'; end
end
