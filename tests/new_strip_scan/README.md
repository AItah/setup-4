# New-button Strip scan

**Application target: MATLAB R2022b on the lab computer.** The older local
MATLAB is only a hardware-free logic/safety test environment. Its execution
times and classic graphics checks are not R2022b performance measurements or
hardware validation, and compatibility with that older release is not an
application design requirement. Lab validation uses R2022b and the installed
vendor SDKs.

For transfer to the remote computer, extract
`Temp/new-strip-scan-first-version.zip` into the project root, preserving its
`src/` and `tests/` paths. Save needed results, close the two **new** windows
before updating, and reopen them with **new** afterwards. Restart MATLAB if
loaded classes/callbacks still use the previous version. The archive includes
the updated **new SmarAct MCS2** monitor, but no original main GUI, stage-driver,
ESR, or legacy scanner files.

Changes are confined to the **new** window files/helpers and their tests.
`openNewScanWindow.m` now permits read-only live monitoring during new scans;
its manual motion and HALT callbacks remain the same. The original main GUI,
`ClassMCS2`, `StageScanner`, ESR and existing image-result classes are unchanged.

The Scan button performs **real point-by-point stage motion** using
`ClassMCS2.Move`, including its limit/reference checks and movement-completion
wait. Fresh controller state precedes each acquisition: Moving must be false
and the controller's **In position** flag must be true for X, Y and Z.
**Random** retains the original simulator and never touches photon hardware.
**Naive (direct)** uses the registered ESR Pulse Streamer, Time Tagger and
NI-DAQ SPCM interfaces for real photon counting. No microwave is used.

## Coordinates and execution

- Absolute physical XYZ positions are in micrometres. The form's step is in
  nanometres; it is converted to micrometres once when constructing vectors.
  The existing stage driver handles the device's picometres.
- Order 1 is the strip/fast axis, order 2 steps between strips, order 3 steps
  between images. Any axis permutation is supported. Inactive axes stay at
  the centre. Snaking changes execution direction, never data orientation.
- Result storage is `Intensity(row, column, layer, detector)` = order 2,
  order 1, order 3, selected detector. A single detector has the original shape.
  Images have increasing vertical position upwards, as in the main GUI.
- The result owns a frozen copy of the plan. Zoom mode selects a rectangle
  (a horizontal interval for 1D) and snaps it to the result's point grid.
  It edits the **next** Strip scan setup, including its axes and step sizes.
  An active run continues with its original plan. Escape cancels a selection.
- Move to uses the exact clicked horizontal/vertical coordinates, the chosen
  3D layer, and the result's fixed-axis centre. The existing confirmation
  preference is respected. Motion is blocked while another scan/move is active.
- Current-position crosshairs use measured positions, never requested targets.
  Stale positions are labelled; crosshairs are hidden when stale or when the
  stage is outside the displayed 3D layer.

## Acquisition and timing

The form offers **Intensity acquisition** (`Random`, `Naive (direct)`),
**Detector** (`SPCM1`, `SPCM2`, `Both`), **Green/Red AOM**, **Counting window (us)**
and **OFF gap (us)**. Integration is the sum of counting ON times, excluding
OFF gaps, motion, settling, arming and transfers. Window/gap defaults are 50 us.
Red uses the existing configured `STEDLaser` switch; Green uses `greenLaser`.
The existing optical power/source settings are not changed.

Random calls:

```matlab
value = newStripScanSimulatedMeasurement(integrationTimeMs, positionUm, context)
```

The simulator returns immediately, with one simulated value per selected
detector, and reports arbitrary units. It sends no photon hardware commands.
`Settle (ms)` remains a separate delay after verified motion completion.

For Naive, the DAQ SPCM enable is asserted once at scan startup and removed
at completion, Stop or failure. Each point follows this sequence:

1. Prepare scan-owned synchronized `CountBetweenMarkers` tasks for the selected
   detector(s), using the existing configured PG marker rising/falling edges.
   Reuse matching buffers and synchronously clear/start them for each batch.
   Finite counters stop themselves when their vectors fill; extra stop calls
   are unnecessary on the normal path. Error/exit cleanup still stops them.
2. Upload a finite AOM + marker train through the existing public
   `PulseGenerator.setSequence/sendToHardware` methods. Configured channel
   on/off delays are compensated when its existing `fixDelays` setting is on,
   with finite OFF guards; there is no wrapped
   pulse at the end. No MW, lifetime, reference-window or G2 task is created.
3. Start the TT tasks and request an SDK synchronization fence **before moving**
   to the point. This lets the fence travel through the USB pipeline during
   movement/settling. After reaching In position and settling, await that fence
   and check stage readiness again. Preparing counters never triggers pulses.
   Temporarily
   use Software/Normal Pulse Streamer triggering. Normal automatically rearms
   a completed finite train, but every batch still requires an explicit
   `startNow`; it never starts another pixel automatically. The original
   external trigger configuration is restored on exit.
4. Start the Pulse Streamer. Poll Time Tagger readiness cooperatively while it runs. AOM and counting
   gate are OFF between windows. Physical detector enable stays ON for the scan;
   a counting marker does not automatically switch the physical SPCM off.
5. Wait until **every** finite counter reports `ready()`. This proves that all final
   falling markers reached the measurement, without adding another USB fence.
   Then confirm the Pulse Streamer finished in its programmed ALL-OFF final
   state before reading/accepting any vectors or moving again. Polling the local
   SDK first avoids repeated synchronous HTTP completion requests while the train
   is still running. Missing markers time out;
   Stop and overflow checks continue throughout the transfer wait.
   A completed Pulse Streamer alone is never treated as completed acquisition.
6. Reject overflows, missing windows, invalid counts and incorrect gate widths.
   Sum each detector separately and calculate **kcps = counts / ON time in ms**.
   Commit the complete point before allowing the next stage move.

Controller In-position flags and measured stage position are refreshed between
batches and before accepting data. Losing readiness invalidates the point;
encoder distance from the target is not used as a completion tolerance.

For 10 ms integration and 50 us ON / 50 us OFF, there are 200 counting windows,
200 count values per detector and about 20 ms pulse-train time, plus short OFF
guards and communication overhead. Both detectors share exactly the same gates.
A final shorter ON window preserves the requested total integration exactly.
Durations must be whole nanoseconds; ON/OFF and partial ON windows must be at
least 1 us, and configured channel delays must leave valid hardware pulses.

Long integrations are split into batches of at most 1000 windows. Outputs
remain OFF while a batch is drained/read. Counts and exact gate-on duration
accumulate in bounded memory; individual per-window vectors are consumed per
batch, not saved indefinitely. Results retain per-point detector counts,
kcps, integration duration and window count. Zero-photon windows are valid.
Window validation allows the TT20's 6 ns edge resolution and clock tolerance.
The time estimate excludes SDK/transfer overhead and needs lab verification.

## Per-point overhead and timing

The timer runs at 5 ms and drains immediately ready phases/points within one
strip, yielding at the strip boundary or while waiting. Between points it uses
`drawnow limitrate` to process Stop/HALT before another command. Configured
settling still yields; it is not skipped. Manual `run.advance()` remains a single
diagnostic phase and `run.advance(true)` remains a single ready point;
`run.advance(true,true)` exercises the strip-draining path used by the timer.
Settling still lasts at least the configured duration and ends with a fresh
position/state snapshot; In-position loss still waits/restarts settling.

The stage adapter checks all axis state/fault/reference flags, but reads only
state when a fresh position is unnecessary. Each move checks the initial state
once, skips unchanged axes, and checks each commanded axis's completion. The
just-read arrival state may be consumed once within the same callback. A move's
initial check or a trigger's readiness check can also consume a single-use
snapshot completed at most 5 ms ago; otherwise it performs a new hardware read.
All callback yields, native movement commands and Stop/HALT invalidate this
cache. Settling always reads fresh positions/state, and the post-acquisition
check always reads hardware. Full reads get XYZ positions first and readiness
flags last, keeping the trigger flags recent while retaining actual pose timestamps.
Full position reads remain fresh before measurement and at least every 250 ms
while polled. The existing 5 ms inter-command gap is retained.

Movement calls the existing validated `Move` directly. Its lowercase `move`
wrapper also sends a legacy GUI refresh event; avoiding that per pixel prevents
unnecessary old-GUI position queries/draws. No driver source was changed.

Identical pulse trains are uploaded once and software-retriggered at subsequent
points. Counter tasks of the same size are cleared/restarted rather than
deleted/recreated. Different batch shapes/partial final windows get the correct
program and capacity. Normal batches end via the pulse program's ALL-OFF final
state; redundant `constant(OFF)` calls are removed because they discard the
reusable program. Preparing the first batch and requesting its arm fence before
motion overlaps fence latency with movement and settling. Subsequent batches
of a long point are armed only after reading the previous batch. Counter
readiness replaces the final drain fence, and the two redundant normal-path
group stops are removed. Counter memory stays bounded at 1000 windows per batch.
Stop/error/exit still explicitly force outputs OFF and delete
owned tasks. Limits, HALT, readiness, synchronization, width and overflow checks
remain in effect.

Automatic result rendering and setup progress update **after each completed
strip**, not after each point. A strip contains `Plan.Counts(1)` consecutive
fast-axis positions, including snake and 3D scans. A 1D scan is one strip and
gets its automatic plot update on completion. Explicit controls/save can still
refresh immediately. Completion, Stop, Returning and error force the partial
strip to display. Hover/pins read the newest run data between strip updates;
the SmarAct live monitor retains its independent timer. Result-window position
lines/text update with completed strips and final/Stop/error frames. Their
independent cache-only timers skip all redraw work while a new scan/move owns
the stage, including in previous result windows. The active result also skips
timer redraws while its own run is active. Idle crosshair updates resume after
ownership is released; explicit plot interactions can still refresh immediately.
The setup form's periodic rebuild is skipped during a running scan; startup,
completion and explicit setup edits still update its controls.
The static scan preview is redrawn only when its inputs change.

GUI optimization (20 December): the scan publishes display-only measured XYZ
and raw channel-state snapshots under its current motion lease. The new SmarAct
monitor reuses matching snapshots up to 250 ms old and still reads actual
controller targets and device state. A fresh scan-time monitor refresh therefore
uses **4 DLL reads instead of 10**, removing six 5 ms communication gaps (30 ms)
per eligible refresh, plus those reads' transport cost. The native move path
invalidates shared data **before** it can dispatch UI callbacks; the monitor
then performs its ordinary direct reads during motion. Missing, stale, malformed,
foreign-lease or foreign-device data also fall back to direct reads. Reused
position timestamps remain the original measurement time. The scan's own
readiness/limit/fault checks never use the display cache.

Unchanged monitor labels/lamps, scan banners and GO enable states no longer
cause repeated UI assignments. Plot colormaps change only when their selection
changes, and colour limits are assigned only when different. The runner updates
small per-detector and per-point-Sum extrema as complete points are committed;
automatic scaling remains global across all measured layers without rescanning
the entire volume each frame. Unmeasured points remain excluded. Sum rendering
processes only the displayed layer; hover/pins read individual values directly.
Status-only synchronization skips rewriting an unchanged plot, and stationary
crosshairs skip unchanged properties. Full saved data and final flushes remain.

Saved `scan.Timing` and `run.Timing` report measured timing in milliseconds.
`Points` is the completed-point count; `PeriodMs/Points` is the mean measured
point interval (excluding scan startup/return/cleanup). `Last` has Move,
Prepare, Ready/settle, Acquisition, Publish and Total timings. The point's
`PrepareMs` is time spent arming before movement. `Last.Acquisition` further
splits total batch preparation, remaining ArmFence wait, Run, data-ready Drain
and Read time. It also reports `StartMs` (software-trigger RPC), `FinishMs`
(remaining Pulse Streamer completion wait) and `PositionMs` (explicit stage
readiness queries), with hardware upload/reuse and counter-group counts.
These detail fields overlap: preparation can precede motion, `StartMs` and
`FinishMs` and the data-ready wait are inside `RunMs`, and post-read position queries are inside
`ReadMs`. Do not sum all detail fields to estimate the point interval.
Sums/last-point data avoid allocating another large
per-pixel timing array. Inspect them without issuing hardware commands:

```matlab
setup = findall(groot, 'Tag', 'NV_LAB_stripScanWindow');
run = getappdata(setup(1), 'ScanRun');
disp(run.Timing)
disp(run.Timing.Last)
% For Naive acquisition:
disp(run.Timing.Last.Acquisition)
```

The setup now prints a timing report once when a scan finishes. It can also be
printed later with the read-only command `newStripScanTimingReport` (no hardware
operations). `Last.Motion` separates direct state/position reads, their actual
RPC duration, inserted communication gaps, native Move elapsed time, axis move
counts, software-check cost and snapshot reuses. Native Move's internal commands
and any callbacks it dispatches are included in its elapsed time, not counted
again as direct adapter reads. `Last.Acquisition.HardwarePoint` records per-point
trigger/finished/fence counts, counter-reset time, overflow-check time and upload
time; `Hardware` remains the cumulative scan statistics. No extra hardware
queries are made for these counters. `StartupMs` covers Begin/arming and any
confirmation dialog; `WallMs` covers Runner.start through hardware cleanup,
including return motion. It excludes initial result-window construction and
final GUI painting. `EndMs` covers the final finish/cleanup block.

The audited old steady one-axis Naive path made at least 22 SmarAct calls per
point: 3 pre-move states, at least 4 native driver calls, 3 post-move states,
6 settle position/state reads, 3 pre-trigger states and 3 post-acquisition states.
The existing 5 ms delay before each call alone totals 110 ms/point. Valid fresh
snapshot sharing can remove up to 6 duplicate direct reads (best case 16 calls,
80 ms of programmed gaps), while retaining new post-acquisition hardware reads.
Expiry, callbacks, slow preparation, additional movement/status polls and pose
refreshes can increase that count. Thus 2 seconds/21 points (95.2 ms/point) is a
hardware performance target, not something that follows from a 15 ms motor move.
Actual DLL/network/SDK durations must be measured on the lab computer.

These changes remove known overhead; actual point duration still depends on
the stage/controller, network RPC and TT synchronization/USB latency. A 10 ms
integration is not a promise of a 10–15 ms complete point. Measure on the lab
computer before claiming a hardware speedup.

The live counter must be paused and its current blocking read must have
finished before starting Naive. This prevents it clearing the global overflow
flag or disabling the DAQ during a new acquisition. Other legacy hardware-view
controls are temporarily locked and restored. The live counter stays paused.
No overflow is silently accepted: any overflow during a scan fails its current
point and stops the scan. Gaps/batching reduce load, but cannot guarantee that
hardware never overflows at an excessive input photon rate.

On exit, owned TT tasks are stopped/deleted, the DAQ is disabled, outputs are
OFF, and the prior Pulse Streamer trigger and sequence metadata are restored.
An OFF-only hardware program replaces the pixel train before external triggering
is restored. The old hardware sequence cache is invalidated for its next upload.
The direct adapter currently requires `PulseStreamerNewClass` and
`SpcmTimeTaggerControlledNiDaqEnabled`; unsupported backends fail before motion.

To inject a different Random-mode callback into the existing setup figure:

```matlab
setup = findall(groot, 'Tag', 'NV_LAB_stripScanWindow');
setappdata(setup(1), 'MeasurementFcn', @myAcquisition);
```

The callback must return one finite real value per selected detector, accept the integration
time and physical XYZ position, and cooperate with `context.IsStopped()` if it
waits or dispatches GUI events. Stop discards an in-flight value and preserves
all previously completed values. Naive acquisition is separated into
`NewStripScanAcquisition` and `newStripScanPhotonInterface`; its IO transport is
injectable for tests. Its photon-counting duration is defined by hardware gates.

## Stop, ownership, and data

The adapter reserves the existing `StageScanner.mCurrentlyScanning` interlock
for the run. The **new SmarAct MCS2** window distinguishes the new scan lease:
live measured XYZ, targets, state lamps and warnings continue at up to 4 Hz,
even between quick moves, while GO/steps stay blocked and HALT stays available.
Original StageScanner scans retain their paused/read-isolation behavior.
Settings/triggers are refreshed after the scan instead of on every live tick.
Main-window controls that can conflict are temporarily disabled and
their states restored on completion, Stop, close, or failure. Existing HALT
buttons remain available. Event listeners observe the SmarAct HALT buttons
without changing their callbacks. Emergency HALT/abort latches the existing
driver halt; the normal Stop Scan action does not.
HALT detection accepts only text labels (including multiline/cell labels).
Empty numeric or other non-text `String` values on unlabelled main controls
are treated as ordinary controls and disabled/restored normally. They are
never passed to `lower`/`strfind`, fixing the R2022b startup failure
"First argument must be text" before any stage movement.
The adapter also normalizes its copied `forceStop`, `scanRunning` and tilt
flags: the legacy driver's empty initial flags mean false, and scalar 0/1
values become logical scalars. Invalid non-scalar/non-Boolean flags fail before
movement. This prevents `&&`/`||` errors without changing the driver or clearing
its HALT state. Existing HALT recovery still uses the driver's confirmation.

**Stop Scan** in either the setup or result window is normal cancellation:
stop scheduling scan points, turn acquisition outputs/DAQ OFF, request the
controller's regular `SA_CTL_Stop` on XYZ, wait for Moving=false, and return
through the existing validated movement path. It does not invoke a HALT button,
set/clear `ClassMCS2.forceStop`, or require HALT recovery. The controller's
configured velocity/acceleration settings are left unchanged. Waiting for
stopping/deceleration is cooperative and bounded; the return must finish with
Moving=false and all three axes In position. The overall result is **Stopped**,
with no error for a successful user cancellation.

The return target is the **measured XYZ position just before the scan began**,
saved as `run.StartPosition` and `scan.StartPosition`. It can differ from both
the first scan pixel and the configured centre. Stop returns there independently
of the normal-completion "Return to centre" checkbox. Previously completed data
stay intact; an interrupted acquisition is discarded. Acquisition shutdown
must finish successfully before any return is allowed. Controls remain reserved
and the status shows Returning until arrival. Repeated Stop Scan is idempotent.

HALT, closing either window, or an actual failure aborts motion and never
initiates a return. HALT/close can interrupt a pending/active return; an emergency
HALT is never cleared or recovered automatically. Lost reference, faults,
changed limits, ownership loss or failed shutdown prevent the return. Actual
stop/return errors are still reported and completed data are retained.

Movement is issued one axis at a time through the existing driver so that a
Stop processed inside its `drawnow` wait cannot start another axis. A previous
HALT is recovered through the driver's existing confirmation dialog. Return to
centre happens only on normal completion; Stop Scan returns to its saved start.
Physical XYZ
scans currently require tilt correction to be disabled, to avoid silently
changing the scan plane. Readiness uses the same **In position** channel-state
bit (`0x80000`) already displayed by the SmarAct window. There is no
application-imposed 1 nm encoder tolerance for movement or settling. Encoder
noise is not interpreted as a new move. If Moving becomes true or In position
becomes false during settling or before acquisition, the runner waits for
readiness and restarts the full settling delay. A watchdog bounds this wait to
60 seconds plus the configured settling duration. Timeout errors report the
actual Moving/In-position flags. Limits, fault checks and Stop remain active.

The adapter remembers its issued targets, so stationary encoder noise does
not cause unnecessary moves on the fixed axes at every point. The plan's
`PositionToleranceUm` is used only to draw crosshairs on a displayed 3D layer;
it does not control scan execution.

Each scan opens a separate result window. NaN values and transparent image
pixels represent unmeasured points. Hover shows the nearest grid point without
clicking; Marker pins its value. 3D results have a layer slider and a follow-latest
option. Colormap, automatic scaling, manual Min/Max and plot aspect use the main
GUI's styles/options and `AxesHelper`; result data do not replace the main
`ImageScanResult` singleton. Closing the setup stops motion and leaves result
windows open. Closing an active result also stops its run.

The result's detector selector offers separate channels and Sum when Both is
selected. Hover, marker, layer selection, blank pixels and colour scaling use
the selected view without discarding either detector's data. Measured plots are
labelled kcps and Random plots explicitly SIMULATED.

`Save data` writes a MAT file containing `scan.Plan`, `scan.Intensity`, `scan.Counts`,
`scan.IntegrationMs`, `scan.Windows`, `scan.ChannelNames`, measured-point
count, status and error/stop message. Random count metadata stay NaN.
Timing summaries are included as `scan.Timing`.
The same snapshot is available in
`getappdata(resultFigure, 'ScanData')`.

Startup and point failures retain their original `MException` in
`run.LastError` and full stack in `run.ErrorReport` (also saved as
`scan.ErrorReport`). The setup prints this report to the Command Window and
shows the first failing function/line in its status and tooltip. This avoids
relying on `lasterror`, which can have been replaced by a later graphics or
timer error. The captured report can also be read without starting a scan:

```matlab
setup = findall(groot, 'Tag', 'NV_LAB_stripScanWindow');
disp(getappdata(setup(1), 'LastScanErrorReport'))
```

## Hardware-free validation

In a fresh MATLAB session, without `main` or `Setup.init`:

```matlab
addpath('tests/new_strip_scan');
testNewStripScan
```

The tests construct only `NewStripScanFakeMotion`, never the real stage adapter,
SDK/DLL, or hardware objects. They cover all axis subsets/permutations, both
directions, delayed movement, integration/settling separation, Stop at each
phase, reentrant Stop during movement/acquisition, return-to-centre, movement
and acquisition failures, timeout and partial data retention. Result-window
checks cover 1D/2D/3D, independent data, unmeasured transparency, hover/marker
coordinate mapping, layer selection, next-scan regions and colour controls.
Code Analyzer checks the changed production files too.
Additional fake-photon tests cover 10 ms/200 windows, partial windows, all
detector selections, bounded long integrations, arm fences/data-ready waits, delayed USB
data, strict overflow handling before/after reading, missing/invalid data,
timeouts, Stop during acquisition and cleanup after setup failure. Result tests
also check separate detector/Sum views and saved count metadata in 1D/2D/3D.
Eight additional readiness regressions cover stationary sensor variation over
1 nm, late In position, readiness loss during settling/before acquisition,
active movement, watchdog timeout, and Stop while waiting for readiness.
Twenty startup-label regressions cover numeric/empty/non-text values, text,
string arrays, multiline labels and HALT preservation without hardware access.
Copied-stage-flag regressions cover initial empty values, supported scalar
types, rejection of malformed flags, a full fake scan with empty `forceStop`,
HALT during scanning, and recovery through the fake movement path.
Monitor-policy tests cover idle/moving/original-scan/new-scan states and the
manual motion interlock. Fake-IO monitor tests verify the 10-to-4 read reduction,
stale/absent/future/malformed/foreign snapshots, actual-target reads, preserved
position timestamps and failed-read flags. Graphics regressions check global
scaling across two layers and two detectors/Sum, negative and unmeasured data,
point hover, layer data, palette preservation and no status-only image rewrite.
Strip-refresh regressions drive actual per-point callbacks in 1D/2D/3D, check
one plot-data update per complete strip and live hover between updates, and
verify that Stop/failure mid-strip flush the collected partial data.
Crosshair regressions invoke the real result-window timer callbacks with fake
cached XYZ data: active/previous windows stay unchanged during a scan, the
active crosshair updates at a strip boundary and Stop, idle updates resume,
and previous result data remain intact.
Backend regressions additionally check strip draining, exact snapshot expiry
and single-use/yield invalidation, Stop between points, preserved settling,
fresh post-acquisition readiness even when a cached ready state exists, and
Time Tagger data-ready before Pulse Streamer completion polling. These checks
validate control flow; only the R2022b lab report measures real performance.
Performance tests run the actual photon adapter with
injected in-memory hardware APIs: one upload/counter set across repeated
points, one arm fence per batch, no normal-path stops, arm-before-move and
trigger-after-In-position ordering, partial batch programs, failed software
triggers, Stop during early arming/final transfer, motion failure after arming,
one detector completing before the other without a premature read/move,
final cleanup/settings restoration, fast phases and real settling duration.
No SDK or physical hardware is constructed by these tests.

The tests can run on the older local MATLAB using the classic result GUI.
The existing `uifigure/uigridlayout` Strip scan setup needs the MATLAB version
already used by the new windows on the remote lab computer. Its full layout,
mouse hit-testing and actual hardware adapter have not been exercised locally.

All automated validation uses fake motion and fake photon IO. It does not
construct a real device, initialize Setup, connect to an SDK, or send hardware
commands. The actual adapter, wiring and integration need verification remotely.

Local MATLAB R2017b validation on 19 December 2026 passed 54 scan scenarios,
8 controller-readiness regressions, 31 photon-acquisition scenarios,
20 startup GUI-label regressions, 61 copied-stage-flag regressions,
34 scan-monitor cases, actual-adapter cache/Stop/partial-window checks, classic
1D/2D/3D result checks (including detector/Sum views and saved metadata), and
Code Analyzer for all new-button scan production files. No hardware was used.
The GUI-optimization regressions were additionally validated on 20 December.
Stop-and-return regressions cover each scan phase, controlled stopping over
multiple polls without a HALT/error, stopping inside movement/acquisition,
shutdown before return, repeated Stop, HALT before/during return, move failure,
timeout and failed acquisition cleanup. The classic result's actual Stop Scan
button is exercised, including retained data and the saved start coordinate.
The start-position getter is a nested callback, so it reads the measured XYZ
saved by Begin. An anonymous numeric-value callback froze the initial NaNs and
caused "Expected input to be finite" when starting a scan. Regression checks
reproduce that capture behavior, exercise the deferred getter through a scan
and return, and retain rejection of genuinely NaN/Inf starting coordinates
before movement. No missing position is replaced by a guessed centre/target.

The SDK synchronization/ready protocol follows Swabian's
[pipeline synchronization](https://www.swabianinstruments.com/static/documentation/TimeTagger/InDepthGuides/PipelineSynchronization.html)
and [CountBetweenMarkers](https://www.swabianinstruments.com/static/documentation/TimeTagger/api/measurements/event_counting.html)
documentation. CountBetweenMarkers is retained for compatibility with the
existing ESR SDK, rather than requiring a new SDK's multi-channel GatedCounter.

## Verification on the remote lab computer

After loading the project normally, open **new**. Check that the SmarAct live
position/target/state view updates during a Strip scan, GO/steps remain blocked,
HALT works, and settings refresh once after completion. In a safe stage region, choose a
short 1D scan with a few widely spaced points and leave confirmation enabled.
Only press Scan when ready for real movement. Verify actual axis direction,
arrival at every position, response to Stop and both SmarAct HALT buttons, and
recovery after stopping. Check that limits and unreferenced axes reject motion.
Check both Stop Scan buttons return to the measured pre-scan XYZ with acquisition
OFF, without a HALT-recovery dialog or error. Compare with normal completion's
Return-to-centre checkbox and test repeated Stop, HALT during return and closure.
Verify the configured MCS2 stopping/deceleration profile on the actual controller;
the tests simulate deceleration and cannot verify its physical ramp.

Then verify a small non-square 2D scan, reversed axis order, Back and forth,
and a few 3D layers. Compare plot coordinates, hover, pinned markers, layer
labels and crosshairs with the SmarAct positions. Test region selection during
scanning (only the next setup changes), blocked Move to during scanning, and
confirmed Move to after completion. Open two scans and confirm the first data
remain intact. Check closing the setup/result during motion, return-to-centre,
controller errors and a disconnected controller. Confirm original controls are
usable again after every exit path. No automated test performs these movements.

For the first real acquisition, pause the live counter, verify the active JSON
channel map (including legacy TT numbering), confirm the selected AOM/PG-marker
wiring and NI-DAQ detector enable, and use a low-count-rate test. Check 10 ms /
50 us ON / 50 us OFF produces 200 valid windows on each selected detector, and
compare kcps with the existing counter. Verify Green/Red optical timing against
the marker, DAQ enable remains steady between points, and all outputs/enable
turn OFF on completion, Stop, setup/result close, timeout and disconnection.
Check that existing ESR/counter operation works afterwards and the original
Pulse Streamer trigger configuration is restored. Confirm saturation/overflow
handling with an appropriate lab test; the software never accepts a bad point.

For speed validation, use the same 10 ms integration / 5 ms settle / 1000 us
window / 5 us OFF gap and compare `run.Timing.Last` and
`run.Timing.Last.Acquisition` after several points. For uniform single-batch
points, acquisition statistics should show one upload and one counter group,
with reuse increasing each point. Check successive points contain fresh data
and not accumulated copies of the previous point. Verify Stop on a cached
trigger and in a long bounded-batch integration before a longer real scan.
For the GUI optimization, also compare `PublishMs` and overall `PeriodMs` with
the same open result windows. Live-monitor timer callbacks/deferred drawing can
be charged to other phases when MATLAB dispatches callbacks, so `PublishMs`
alone is not a complete measure of GUI overhead. Confirm the live monitor shows
actual motion during long moves and resumes direct polling after completion.

The reusable Software/Normal trigger behavior follows the Pulse Streamer
[programming interface](https://www.swabianinstruments.com/static/documentation/pulse-streamer/v1.0/sections/interface.html);
counter reuse follows the Time Tagger
[synchronized measurement control API](https://www.swabianinstruments.com/static/documentation/TimeTagger/api/measurements/helper_classes.html).
