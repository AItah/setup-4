# New-button Strip scan

For transfer to the remote computer, extract
`Temp/new-strip-scan-first-version.zip` into the project root, preserving its
`src/` and `tests/` paths. Close the existing Strip scan window before updating
and reopen it with **new** afterwards. The archive contains no SmarAct window,
main GUI, existing stage-driver, or legacy scanner files.

Only `src/Gui/Main/openStripScanWindow.m` and new helper/test files change.
`openNewScanWindow.m` (the ready SmarAct MCS2 window), the main GUI,
`ClassMCS2`, `StageScanner`, and the existing image-result classes are unchanged.

The Scan button performs **real point-by-point stage motion** using
`ClassMCS2.move`, including its limit/reference checks and movement-completion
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
at completion, Stop or failure. At each In-position/settled point:

1. Create scan-owned synchronized `CountBetweenMarkers` tasks for the selected
   detector(s), using the existing configured PG marker rising/falling edges.
2. Upload a finite AOM + marker train through the existing public
   `PulseGenerator.setSequence/sendToHardware` methods. Configured channel
   on/off delays are compensated when its existing `fixDelays` setting is on,
   with finite OFF guards; there is no wrapped
   pulse at the end. No MW, lifetime, reference-window or G2 task is created.
3. Start the TT tasks, then wait for an SDK synchronization fence. Temporarily
   use Software/Single Pulse Streamer triggering, so the ESR configuration's
   external HardwareRising trigger is not needed for these pixels.
4. Start the Pulse Streamer. Poll cooperatively while it runs. AOM and counting
   gate are OFF between windows. Physical detector enable stays ON for the scan;
   a counting marker does not automatically switch the physical SPCM off.
5. After the train ends, force outputs OFF and wait for a final TT fence. Only
   then require every task to be ready and read its complete count/width vector.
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
for the run. This makes the unchanged SmarAct window pause its reads and reject
GO/steps. Main-window controls that can conflict are temporarily disabled and
their states restored on completion, Stop, close, or failure. Existing HALT
buttons remain available. Event listeners observe the SmarAct HALT buttons
without changing their callbacks. Stop also latches the existing driver halt.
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

Movement is issued one axis at a time through the existing driver so that a
Stop processed inside its `drawnow` wait cannot start another axis. A previous
HALT is recovered through the driver's existing confirmation dialog. Return to
centre happens only on normal completion, never after Stop/failure. Physical XYZ
scans currently require tilt correction to be disabled, to avoid silently
changing the scan plane. Readiness uses the same **In position** channel-state
bit (`0x80000`) already displayed by the unchanged SmarAct window. There is no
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
detector selections, bounded long integrations, arm/drain fences, delayed USB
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

The tests can run on the older local MATLAB using the classic result GUI.
The existing `uifigure/uigridlayout` Strip scan setup needs the MATLAB version
already used by the new windows on the remote lab computer. Its full layout,
mouse hit-testing and actual hardware adapter have not been exercised locally.

All automated validation uses fake motion and fake photon IO. It does not
construct a real device, initialize Setup, connect to an SDK, or send hardware
commands. The actual adapter, wiring and integration need verification remotely.

Local MATLAB R2017b validation on 19 December 2026 passed 54 scan scenarios,
8 controller-readiness regressions, 29 photon-acquisition scenarios,
20 startup GUI-label regressions, 61 copied-stage-flag regressions, classic
1D/2D/3D result checks (including detector/Sum views and saved metadata), and
Code Analyzer for all new-button scan production files. No hardware was used.

The SDK synchronization/ready protocol follows Swabian's
[pipeline synchronization](https://www.swabianinstruments.com/static/documentation/TimeTagger/InDepthGuides/PipelineSynchronization.html)
and [CountBetweenMarkers](https://www.swabianinstruments.com/static/documentation/TimeTagger/api/measurements/event_counting.html)
documentation. CountBetweenMarkers is retained for compatibility with the
existing ESR SDK, rather than requiring a new SDK's multi-channel GatedCounter.

## Verification on the remote lab computer

After loading the project normally, open **new**. First check the layout and
that the ready SmarAct window is unchanged. In a safe stage region, choose a
short 1D scan with a few widely spaced points and leave confirmation enabled.
Only press Scan when ready for real movement. Verify actual axis direction,
arrival at every position, response to Stop and both SmarAct HALT buttons, and
recovery after stopping. Check that limits and unreferenced axes reject motion.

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
