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
The only acquisition callback is a random simulator; no Pulse Streamer,
Time Tagger, photon acquisition, laser switching or gating is started.

## Coordinates and execution

- Absolute physical XYZ positions are in micrometres. The form's step is in
  nanometres; it is converted to micrometres once when constructing vectors.
  The existing stage driver handles the device's picometres.
- Order 1 is the strip/fast axis, order 2 steps between strips, order 3 steps
  between images. Any axis permutation is supported. Inactive axes stay at
  the centre. Snaking changes execution direction, never data orientation.
- Result storage is `Intensity(row, column, layer)` = order 2, order 1, order 3.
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

## Timing and replacement acquisition

`Integration time (ms)` is passed to:

```matlab
value = newStripScanSimulatedMeasurement(integrationTimeMs, positionUm, context)
```

The simulator returns immediately and reports arbitrary simulated intensity
units. Integration time is **not** a software pause. `Settle (ms)` is a separate
delay after verified motion completion. The displayed time estimate concerns
movement and settling and needs measurement on hardware.

To replace the callback later, change this function or inject a callback into
the existing setup figure:

```matlab
setup = findall(groot, 'Tag', 'NV_LAB_stripScanWindow');
setappdata(setup(1), 'MeasurementFcn', @myAcquisition);
```

The callback must return one finite real numeric scalar, accept the integration
time and physical XYZ position, and cooperate with `context.IsStopped()` if it
waits or dispatches GUI events. Stop discards an in-flight value and preserves
all previously completed values. Updating the label/units when real acquisition
is introduced is deliberately left for that future change.

## Stop, ownership, and data

The adapter reserves the existing `StageScanner.mCurrentlyScanning` interlock
for the run. This makes the unchanged SmarAct window pause its reads and reject
GO/steps. Main-window controls that can conflict are temporarily disabled and
their states restored on completion, Stop, close, or failure. Existing HALT
buttons remain available. Event listeners observe the SmarAct HALT buttons
without changing their callbacks. Stop also latches the existing driver halt.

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

`Save data` writes a MAT file containing `scan.Plan`, `scan.Intensity`, measured
count, status and error/stop message. The same snapshot is available in
`getappdata(resultFigure, 'ScanData')`.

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
Eight additional readiness regressions cover stationary sensor variation over
1 nm, late In position, readiness loss during settling/before acquisition,
active movement, watchdog timeout, and Stop while waiting for readiness.

The tests can run on the older local MATLAB using the classic result GUI.
The existing `uifigure/uigridlayout` Strip scan setup needs the MATLAB version
already used by the new windows on the remote lab computer. Its full layout,
mouse hit-testing and actual hardware adapter have not been exercised locally.

Local validation on 19 December 2026 passed 54 motion/acquisition scenarios,
8 controller-readiness regressions, the independent 1D/2D/3D result-window
checks (including active-window closure), and Code Analyzer for all changed
production files. All motion was fake.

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
