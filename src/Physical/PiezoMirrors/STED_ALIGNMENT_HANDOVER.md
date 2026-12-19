# STED beam alignment: handover (state of 3 Dec 2026)

This note lets another Claude session continue the automatic alignment of the STED (red) beam in the NV lab. Read it fully before changing code or running anything on the hardware.

## 1. Setup in one paragraph

- **Code:** MATLAB, in `C:\lab\NV_LAB` (git, branch `sted`). All STED-alignment code is in `src\Physical\PiezoMirrors\`.
- **Hardware:**
  - Two piezo mirrors, **sted1** and **sted2** (Thorlabs KIM101 + PIM1, open loop).
  - A CS165CU1 camera behind an iris.
  - The lab's stage scanner (`StageScanner`, counts in kcps), used for xy scans and line scans of a gold-bead sample.
- **Mirror geometry (from the user):** sted2 is upstream, farther from the camera; it is the one that *aligns*. sted1 is near the camera; it *centres*.
- **Step calibration:** the json `PiezoMirrorGui.DEFAULT_JSON` (on G:) holds `uradPerStep` per direction. + and − steps differ, ratio about 1.2–1.45. Use `angleForSteps` / `stepsForAngle`; counters don't reproduce the beam.

## 2. Rules the user set (keep them)

**Git**
- Use git only on branch `sted`: stage, commit, push and pull there, and only when the user asks.
- Never create, switch to, merge into or push another branch.
- Check `git branch --show-current` before any git write.

**Never touch without asking**
- Never edit the json on G: without the user's approval. Reading it is fine.
- Never kill the user's MATLAB. Kill only your own `matlab -batch` processes.
- Lab scanner and timeout code (`StageScanner`, time tagger): don't change it. The user said "not now".

**Running and display**
- Run tests in `matlab -batch` with hidden figures: `set(0,'DefaultFigureVisible','off')`. Otherwise windows pop up on the lab desktop.
- Live camera window: no shape numbers (roundness and the like).

**How to align**
- Don't move red onto green; green isn't aligned either.
- Brightness is only a guard, not the goal.
- Ask before big moves:
  - "go to the best point" is a question;
  - "very symmetric, stay?" is a question, never automatic.
- The user's hand method: move an axis both ways to the edges (30% below the best), then go to the middle between them, one axis at a time.

**Communication:** the user writes short messages and wants a ready MATLAB command to paste at the end.

## 3. Files (src\Physical\PiezoMirrors)

| File | What it is |
|---|---|
| `alignStedBeam.m`, `checkStedAlignment.m`, `testAlignStedBeam.m` | Phase 1: camera/iris alignment, edges-then-middle per axis. `doneFrac` 5%, `maxRounds` 20. Committed. |
| `alignStedLine.m` | **Phase 2, the main routine:** alignment on a gold bead with stage scans. See §4. |
| `lineSymmetry.m` | Analysis of one line scan: walls, middle, inside/outside/whole balances, bead bump, and the **arrow on the line**. |
| `LineAlignView.m` | Its live window: xy scan, line, balance-vs-tilt path, brightness, STOP / Finish / Pause buttons, question buttons. |
| `beadArrow.m` | Analysis of one xy scan: circle fitted to the shadow's edge (ignores the bright bead), the bead spot, the arrow from middle to bead. |
| `scanBeadArrow.m` | One xy scan by hand, with the arrow shown. Nothing moves except the stage. |
| `testAlignStedLine.m` | Offline test with dummy mirrors and a model bead. `testAlignStedLine(seed, part)`, where `part = 'arrow'` runs only the arrow scenarios. |
| `maximizeStedBead.m`, `BeadMaxView.m`, `testMaximizeStedBead.m` | Hill-climbs the counts on a bright bead point, small steps, one mirror per round. Not run on hardware. |
| `alignStedBead.m`, `beadSymmetry.m`, `BeadAlignView.m` | First phase-2 attempt (xy scans, PCA pattern position). It made things worse on 2 Dec; superseded. |

**Uncommitted now:**
- modified: `alignStedLine.m`, `LineAlignView.m`, `lineSymmetry.m`, `testAlignStedLine.m`, `maximizeStedBead.m`, `BeadMaxView.m`, `testMaximizeStedBead.m`;
- new: `beadArrow.m`, `scanBeadArrow.m`, and this note.

The last commit is `16f1ba8`.

**Tests (all pass on 3 Dec):**
- `testAlignStedLine(401)`: 47/47;
- `testMaximizeStedBead`: 15/15;
- `testAlignStedBeam`: 33/33.

With seed 400, one model check of the full line protocol is borderline (0.11 vs a 0.10 limit). That's model-run luck: the old middle failed 2 checks with seed 401.

## 4. alignStedLine: how it works

**Per plane** (two z planes: plane A uses sted2, plane B uses sted1):
1. One coarse xy scan (4.4 µm, 23×23) finds the shadow's middle: a circle fitted to its half-depth edge (`'middle','edge'`; the old one is `'depth'`).
2. Line scans along the aligned axis through the middle (0.05 µm steps).
3. The plane's mirror moves on that axis only.

**Protocol (`axes 'yx'`):**
- y cycles (plane A, then B) until both planes start within `doneFrac` 5%;
- then x the same way;
- then again y, then x (a "pass"), up to `maxPasses` 3;
- "aligned" means a whole pass where nothing had to move;
- `yesSkip`: two "Stay" answers in a row on an axis move on to the next axis.

**Method `'approach'` (the default):**
1. A probe move (20 steps, doubled until the value clearly changes). Its direction comes from `knownDir` (below).
2. Moves of 80% of the predicted way to 0, worked out from tilt in µrad via the json calibration. Smaller near 0, at most 2× the last move, 5–80 steps, at most 600 steps from the plane's start.
3. At |value| ≤ `symTol` a repeat line must agree, then it ASKS: Stay here / Stay, don't ask again / Continue.
4. If 0 isn't reached (travel limit, too dim, lost), it ASKS: go to the most balanced line seen / back to the start / stay.

**What a line is judged by** (the `assess` and `measure` options):

| Setting | Meaning |
|---|---|
| `measure 'auto'` (default) | The outside (walls + rim) until the bead's bump is seen on 2 lines in a row, then the inside. |
| `measure 'core'` | The inside only: light within 0.7 × the half-width, folded at the middle between the walls. |
| `'outer'`, `'all'` | The outside only, or the whole line. |
| **`assess 'arrow'`** (newest, user's choice) | On each line: the **bead's position minus the middle between the walls**, in µm (+ = bead right/up). No fine xy scans; one axis at a time. Uses the inside balance until the bead is seen on 2 lines in a row, then the arrow; back after 2 misses (a single miss is rescanned once). The arrow's own limits: very close 0.05 µm, edge 0.5 µm. The line goes through the bead if the coarse xy scan shows it. |
| `assess 'arrowxy'` | Fine xy scans (2.4 µm, 25×25, 20 ms/px): the arrow from the middle to the bead in 2D. The plane's mirror moves x and y together, using a probed 2×2 response kept per plane (Broyden-updated). Guard: the surface level must stay ≥ 50% of the plane's first fine scan. |

Balance limits: `edge` 0.3, `tolB` 0.015, `symTol` 0.02, `noiseB` 0.01, `probeB` 0.04 (`'all'`: about 4× smaller).

**knownDir** (first move direction): struct `sted1` / `sted2`, each `[x y]`, default `+1` everywhere. +1 means a + step moves the bead toward −, so the inside balance goes up and the arrow goes down. From the runs of 2–3 Dec:

| axis | planes agreeing |
|---|---|
| sted2 y | 10 of 10 |
| sted1 x | 2 of 2 |
| sted2 x | 2 of 3 (weak) |
| sted1 y | 6 of 8 (the least sure) |

The user offered to confirm the directions; ask if unsure.

**Buttons:**
- **Pause:** change the laser power by hand. The line is rescanned and the "too dim" guard is rescaled.
- **STOP:** the mirrors stay where they are.
- **Finish this plane:** finish the current plane, then stop.

**Output:** `C:\lab\piezoMirrorCalibration\stedLine_<time>\` with:
- `scans.csv` (every scan, including the arrow columns);
- `summary.txt`, which includes each mirror's real tilt in µrad and the `moveBy` that undoes it;
- `plane<k>.png/_xy.png/_lines.png/.mat`;
- `results.png` (and `results_arrow.png` for `'arrowxy'`).

**Run command (current):**
```matlab
res = alignStedLine(struct('zPlanes', [4958.423 4961.034], 'centre', [-1.60 12.72], 'assess', 'arrow'));
```
If MATLAB says the window is an old version, close it and `clear alignStedLine LineAlignView lineSymmetry beadArrow`. Without `centre` the first scan is around the stage's current position (on 3 Dec 11:26 that missed the bead).

## 5. What the bead looks like (real data, 1–3 Dec)

- **The shadow:** the bead is a dark shadow on the bright surface reflection (background about 600–3900 kcps, depending on the alignment and the power). Half-depth radius ≈ 0.55–0.6 µm, with a faint bright rim at ≈ 1.1–1.3 µm. Windows and lines must span ≥ 4 µm.
- **The bead itself:** a bright point inside the shadow.
  - Near alignment: a small central bump between two deeps (a "W").
  - When lopsided: deep on one side, a shoulder/bump on the other.
- **On lines,** the bump is seen mostly near alignment. Strongly lopsided lines (inside balance −0.37…−0.47) show no peak at all. This morning's plane B: arrow +0.11…+0.18 µm with inside −0.29.
- **In coarse xy scans** (0.2 µm pixels) the bead spot was visible only once in 10 scans: 09:04, plane B, a bright spot on the shadow's edge, arrow ≈ (+0.34, +0.29) µm. Fine scans (0.1 µm) are untested on the hardware.
- **The outside balance can lie:** on 3 Dec 08:51 it read +0.02 while the inside was −0.29. A darker inner left wall cancelled a brighter left rim. The user saw it wasn't symmetric, and said not to change the code for that.

## 6. History of runs and the current hardware state

- **2 Dec:**
  - The first line runs worked (y).
  - Then the user asked for y cycles → x → passes, the "ask before move" questions, Pause, the inside (bead) balance preferred, approach steps instead of wide sweeps, and the results figure.
  - Since the scanner failures at 14:35, a line takes ~15.5 s instead of 9.5 s, and an xy scan ~45 s. The time is spent inside the lab scanner. A MATLAB restart is the untested remedy.
- **3 Dec, 08:39 run (`stedLine_20261203_083920`):**
  - y aligned by the outside balance.
  - The x block then dimmed the surface 5× (3200 → 640 kcps). The per-plane "too dim" guard never trips across planes; a floor across planes was offered, not built for line mode.
  - The run stopped at 09:08 on a lab scanner error.
- **Mirror counters since 09:07:58 on 3 Dec:**
  - sted1 `[-86739 -43760]`, sted2 `[-38894 -12259]` (file `C:\lab\piezoMirrorPositions.json`).
  - That run's start: sted1 `[-86798 -43886]`, sted2 `[-38774 -12264]`.
  - Its `summary.txt` has the `moveBy` that undoes it.
- **Bead position:**
  - plane A (z 4958.423) at (−1.60, 12.72) µm;
  - plane B (z 4961.034) at (−1.91, 12.60) µm.

## 7. Open items

1. **Not yet run on the hardware:** `assess 'arrow'` (the user's latest request), `'arrowxy'`, `scanBeadArrow`, `maximizeStedBead`.
2. **Directions:** `knownDir` is inferred from data. The user offered to tell the directions; sted1 y is the least sure.
3. **A brightness floor across planes for line mode:** offered; the user hasn't answered.
4. **Scanner slowness** (15.5 s vs 9.5 s per line): suggest a MATLAB restart; don't change the scanner code.
5. **Commit** only when the user asks, and only on `sted`.

## 8. How to work here

- **Before building on an assumption about the beam, check it on the saved real data.** The `.mat` files in the run folders hold every line (`rec.p`, `rec.pos`) and every xy scan (`xyStart`).
- **When the user asks to see results,** read that run's `summary.txt` and `scans.csv`, and show `plane<k>.png` / `results.png`.
- **Test offline before giving a run command.** After changing `alignStedLine`, run `testAlignStedLine` with figures hidden in a separate `matlab -batch`. It takes about 8 minutes, so run it in the background.
