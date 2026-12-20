# Strip scan performance investigation — 20 December 2026

Target environment: **MATLAB R2022b in the lab**, using its existing SmarAct,
Pulse Streamer, Time Tagger and NI-DAQ objects. No physical motion or hardware
acquisition was initiated during this investigation. Local older MATLAB tests
check logic only; they do not measure the lab computer's speed.

## Concrete source finding

The earlier GUI-only changes did not address the main serial controller path.
Before the backend changes in this update, a successful steady-state Naive
point changing one axis contained the following calls:

| Operation | Minimum SmarAct calls |
| --- | ---: |
| Adapter's pre-move XYZ states | 3 |
| Existing native Move: reference, mode, Move, first completion poll | 4 |
| Adapter's post-move XYZ states | 3 |
| Settling snapshot: XYZ positions and states | 6 |
| Pre-trigger XYZ states | 3 |
| Post-acquisition XYZ states | 3 |
| **Total** | **22** |

Both the adapter and the unchanged native driver insert a 5 ms communication
delay before each call. This alone costs **110 ms/point**, or **2.31 seconds
for 21 points**, excluding other delays. The user's 2 seconds/21 points target
allows **95.2 ms/point**. A 15 ms motor movement therefore does not imply that
the previous implementation fits that budget.

If 15 ms means the actual latency of each controller call, that latency is paid
repeatedly. If it already includes the programmed gap, do not add the gap twice.
No 15 ms latency has been measured on the lab machine in this investigation.

These are minimum counts: the first point commands all three axes, additional
completion/In-position polls add reads, slow points can cause extra XYZ pose
refreshes, and faults/changed readiness can reissue axes. Confirmations, first
program upload/counter creation, return motion and cleanup affect whole-scan
time separately.

Relevant sources:

- `src/Gui/Main/newStripScanStageInterface.m`: move, stateOnly, readSnapshot.
- `src/Physical/Stage/StageChildren/ClassMCS2.m`: CheckReference/IsRefernced,
  MovePrivate, WaitFor and SendCommand. **This original driver was not edited.**
- `src/Gui/Main/NewStripScanAcquisition.m`: trigger and post-acquisition checks.
- `src/Physical/PulseGenerator/PulseStreamer/PulseStreamer.m`: startNow and
  hasFinished each perform synchronous JSON-RPC/HTTP. The old urlread2 transport
  also sets up proxy/connection/header handling on each call. Its actual cost
  remains unmeasured; the original driver/transport was not changed.

## Backend changes implemented

1. A move's initial status check and a trigger readiness check can consume a
   previously validated snapshot once, only within the same callback and within
   5 ms of snapshot completion. Old/consumed snapshots cause a new read. All
   callback yields, native movement commands and Stop/HALT invalidate the cache.
   Settling and post-acquisition checks still query hardware. XYZ positions are
   read before the contiguous state reads so readiness flags are sampled last.
2. The real timer drains ready points within one strip instead of adding its
   fixed-spacing interval after every point. Configured settling still yields.
   Between points, `drawnow limitrate` processes Stop/HALT before another command.
3. After triggering, wait for all finite Time Tagger counters locally, then query
   Pulse Streamer completion. Both proofs remain required before accepting data
   or moving. This avoids repeatedly polling synchronous HTTP while the train
   is still running. Overflow, gate-width and count validation remain intact.

In the best freshness case the first change removes six duplicate reads:
**22 to 16 calls**, or **110 to 80 ms of programmed gaps per point**. This is
conditional, not a guaranteed lab speedup. Slow preparation/expired snapshots
fall back to fresh reads. All 5 ms gaps before actual calls are retained.

The original main GUI and physical-driver sources remain unchanged. SmarAct's
new window stays live. Result images/crosshairs update per strip; old result
windows do not redraw position lines during an active new scan.

## Why timers and integration do not determine the whole point time

MATLAB timers execute callbacks in MATLAB's execution environment; the live
view and scan are not independent workers. A fixed-spacing period begins after
the callback finishes. BusyMode applies to fixed-rate timers, rather than
providing parallelism for fixed-spacing timers.
[MathWorks scheduling guide](https://www.mathworks.com/help/matlab/matlab_prog/use-a-matlab-timer-object.html),
[timer queuing rules](https://www.mathworks.com/help/matlab/matlab_prog/handling-timer-queuing-conflicts.html).

The Time Tagger has its own streaming/processing pipeline. Its vendor documents
USB block latency and processing delays, so a 10 ms photon counting interval
does not imply data will be available at 10 ms on the PC.
[Swabian pipeline synchronization](https://www.swabianinstruments.com/static/documentation/TimeTagger/InDepthGuides/PipelineSynchronization.html).

Pulse Streamer's normal mode permits retriggering a finite uploaded sequence,
and hasFinished confirms completion in the final output state. The scan keeps
that confirmation even after the Time Tagger reports all windows complete.
[Pulse Streamer programming interface](https://www.swabianinstruments.com/static/documentation/pulse-streamer/v1.0/sections/interface.html).

## What the R2022b lab run will report

After a scan, the updated setup prints one timing report automatically. It makes
no additional hardware queries. To inspect the existing run later, use:

```matlab
newStripScanTimingReport
```

The report distinguishes direct state/position reads, inserted gap time,
property RPC duration, native Move duration, per-axis command counts, software
checks, snapshot reuse, counter-reset duration, HTTP trigger/completion counts,
fence requests and data-ready waits. Native Move duration includes its internal
commands, motor waiting and callbacks executed via drawnow; it is not pure
physical movement time. Detail fields overlap and must not all be summed.

Runner elapsed time includes its startup/dialog/return/cleanup. It excludes
initial result-window construction and final GUI painting. Mean point interval
excludes startup/return/cleanup, allowing the whole scan and steady state to be
examined separately.

A displayed TimerFcn calling obj.crosshair directly belongs to the older
crosshair implementation; the current callback calls obj.positionTick and
skips redraws during a scan. Update all files and restart MATLAB after saving
needed results to replace existing class instances/callbacks. The new automatic
console timing report also confirms the updated setup callback is being used.

The actual dominant lab delay and whether 21 points finish in 2 seconds remain
unverified until the R2022b hardware timing report is collected. No real-hardware
speedup or 10x improvement is claimed from fake-device tests.
