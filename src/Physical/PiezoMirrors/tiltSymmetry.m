function q = tiltSymmetry(img, a, b, opts)
% tiltSymmetry - how straight a BRIGHT bead stands in an xz or yz scan (for
% alignStedTilt; also handy on any saved xz / yz scan).
%
%   q = tiltSymmetry(img, a, b);
%   S = load('image_20261216_204304.mat'); r = S.myStruct.imageScanResult;
%   q = tiltSymmetry(r.mData, r.mFirstAxis, r.mSecondAxis)
%
% img: the scan, rows = b (z), columns = a (x for xz, y for yz), um.
%
% q.sym    symmetry: the picture mirrored left-right about the bead's centre
%          and compared with itself, 1 - sum|I - mirrored| / sum(I + mirrored)
%          over the bead (pixels above cutFrac of its peak). 1 = the same
%          (straight and even), lower = leaning or one-sided. 16 Dec 2026:
%          green bead 0.84-0.96, red STED bead 0.41-0.87.
% q.lean   um the bead moves sideways per um up in z (from the bead's
%          second moments; signed, 0 = straight); q.angle the same in degrees
% q.c      the bead's centre [a z] (weighted, pixels above cutFrac)
% q.w      FWHM [sideways z] from the second moments (um)
% q.peak   the bead's height above the background (3 x 3 median), q.bg,
%          q.noise (from the scan's border)
% q.lost   true = no bead clearly above the noise (8 x)
%
% opts: hint [a z] (look for the peak within searchR of it), searchR 1.5 um,
% cutFrac 0.25, winA 1.2 um, winB 3 um (half sizes of the box around the
% bead that is measured), lostK 8.

if nargin < 4 || isempty(opts), opts = struct(); end
hint    = fieldOr(opts, 'hint', []);
searchR = fieldOr(opts, 'searchR', 1.5);
cutFrac = fieldOr(opts, 'cutFrac', 0.25);
winA    = fieldOr(opts, 'winA', 1.2);
winB    = fieldOr(opts, 'winB', 3);
lostK   = fieldOr(opts, 'lostK', 8);

img = double(img(:, :, 1)); a = double(a(:)'); b = double(b(:)');
if ~isequal(size(img), [numel(b) numel(a)])
    error('tiltSymmetry:size', 'The scan is %d x %d but the axes have %d (b) and %d (a) points.', ...
        size(img, 1), size(img, 2), numel(b), numel(a));
end
[A, B] = meshgrid(a, b);
e = 2;
border = [reshape(img(1:e, :), [], 1); reshape(img(end-e+1:end, :), [], 1); ...
    reshape(img(:, 1:e), [], 1); reshape(img(:, end-e+1:end), [], 1)];
bg = median(border);
noise = max(1.4826 * median(abs(border - bg)), eps);
D = img - bg;
Dm = median3(D);
w = true(size(D));
if ~isempty(hint) && all(isfinite(hint)), w = hypot(A - hint(1), (B - hint(2)) / 2) <= searchR; end
if ~any(w(:)), w = true(size(D)); end
t = Dm; t(~w) = -inf;
[pk, k] = max(t(:));
q = struct('sym', NaN, 'lean', NaN, 'angle', NaN, 'c', [NaN NaN], 'w', [NaN NaN], 'peak', pk, 'bg', bg, ...
    'noise', noise, 'lost', true);
if ~(pk >= lostK * noise), return; end

c = [A(k) B(k)];
cut = cutFrac * pk;
W = zeros(size(D)); win = false(size(D));
for it = 1:3
    win = abs(A - c(1)) <= winA & abs(B - c(2)) <= winB;
    W = D .* (D >= cut & win);
    if sum(W(:)) <= 0, return; end
    c = [sum(A(:) .* W(:)) sum(B(:) .* W(:))] / sum(W(:));
end
da = A - c(1); db = B - c(2);
sw = sum(W(:));
maa = sum(W(:) .* da(:).^2) / sw;
mbb = sum(W(:) .* db(:).^2) / sw;
mab = sum(W(:) .* da(:) .* db(:)) / sw;
if mbb <= 0, return; end
q.lean = mab / mbb;
q.angle = atand(q.lean);
q.w = 2.3548 * sqrt([maa mbb]);

% the picture mirrored left-right about the vertical line through the centre
Dmir = NaN(size(D));
for r = 1:size(D, 1)
    Dmir(r, :) = interp1(a, D(r, :), 2 * c(1) - a, 'linear', NaN);
end
use = win & isfinite(Dmir) & (D >= cut | Dmir >= cut);
den = sum(abs(D(use)) + abs(Dmir(use)));
if den <= 0, return; end
q.sym = 1 - sum(abs(D(use) - Dmir(use))) / den;
q.c = c;
q.lost = false;
end

function M = median3(img)
% 3 x 3 median (edges repeated), without the Image Processing Toolbox
P = img([1 1:end end], [1 1:end end]);
[nr, nc] = size(img);
St = zeros(nr, nc, 9); k = 0;
for di = 0:2
    for dj = 0:2
        k = k + 1; St(:, :, k) = P(1 + di:nr + di, 1 + dj:nc + dj);
    end
end
M = median(St, 3);
end

function v = fieldOr(s, f, d)
if isfield(s, f) && ~isempty(s.(f)), v = s.(f); else, v = d; end
end
