function testNewStripScanBackendPerformance()
% Backend fast path, exact freshness bounds, cooperative Stop and RPC ordering.
% No device constructors, DLLs, sockets, or physical stage commands.
    clock = 0;
    cache = NewStripScanSnapshotCache(@getClock);
    sample = struct('Position',[1 2 3],'Moving',false,'InPosition',true(1,3));
    [~,reused] = cache.take(); assert(~reused);
    cache.store(sample); clock = 0.0049;
    [value,reused] = cache.take(); assert(reused && isequal(value,sample));
    [~,reused] = cache.take(); assert(~reused,'A cached snapshot was used twice.');
    cache.store(sample); clock = clock+0.0051;
    [~,reused] = cache.take(); assert(~reused,'An old controller snapshot was reused.');
    cache.store(sample); cache.invalidate();
    [~,reused] = cache.take(); assert(~reused,'A callback yield/motion/HALT must invalidate cached state.');
    cache.store(sample); clock = clock-1;
    [~,reused] = cache.take(); assert(~reused,'Backward clock movement must invalidate state.');
    before = struct('Reads',3,'Axis',[1 2 3]); after = struct('Reads',12,'Axis',[2 2 4]);
    delta = newStripScanTimingDelta(after,before);
    assert(delta.Reads == 9 && isequal(delta.Axis,[1 0 1]));

    config = struct('Centre',[0 0 0],'Order',[1 2 0],'Vectors',{{0:6,0:2,0}}, ...
        'IntegrationMs',10,'SettleMs',0,'BackAndForth',true,'ReturnToCentre',false,'Laser','Green');
    plan = NewStripScanPlan.build(config);
    motion = NewStripScanFakeMotion();
    api = motion.interface();
    api.Statistics = @() struct('StateReads',motion.StateReads,'PositionReads',motion.FullReads, ...
        'NativeMoves',size(motion.Targets,1));
    run = NewStripScanRunner(plan,api,@(~,~,~) 7);
    run.start(false);
    for strip = 1:3
        run.advance(true,true);
        assert(run.Measured == 7*strip && size(motion.Targets,1) == 7*strip,run.Message);
    end
    assert(strcmp(run.Status,'Completed') && run.Timing.WallMs > 0);
    assert(run.Timing.Last.Motion.NativeMoves == 1,'Motion counters must be per-point deltas.');
    report = [];
    output = evalc('report = newStripScanTimingReport(run);');
    assert(report.Points == 21 && ~isempty(strfind(output,'Mean point interval'))); %#ok<STREMP>
    % Manual one-point stepping remains available for diagnostics/tests.
    motion = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan,motion.interface(),@(~,~,~) 7);
    run.start(false); run.advance(true); assert(run.Measured == 1); run.stop();
    % A user callback can stop in the middle of a drained strip.
    motion = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan,motion.interface(),@(~,~,~) 7);
    run.Updated = @stopThird;
    run.start(false); run.advance(true,true);
    assert(strcmp(run.Status,'Stopped') && run.Measured == 3 && size(motion.Targets,1) == 3);
    % Configured settling still forces a cooperative wait before measurement.
    slow = plan; slow.SettleMs = 10;
    motion = NewStripScanFakeMotion();
    run = NewStripScanRunner(slow,motion.interface(),@(~,~,~) 7);
    run.start(false); run.advance(true,true); assert(run.Measured == 0);
    pause(0.015); run.advance(true,true);
    assert(run.Measured == 1 && size(motion.Targets,1) == 2); run.stop();

    % SDK data-ready precedes the remote finished query. Both are required
    % before reading/committing counts or issuing the next stage position.
    config.Acquisition = 'Naive (direct)'; config.Detector = 'Both';
    config.WindowUs = 1000; config.GapUs = 5;
    plan = NewStripScanPlan.build(config);
    photons = NewStripScanFakePhotons(); photons.FenceDelay = 0;
    photons.FinishDelay = 0; photons.ReadyDelay = 2;
    motion = NewStripScanFakeMotion();
    acq = NewStripScanAcquisition(photons.interface());
    run = NewStripScanRunner(plan,motion.interface(),acq.interface());
    run.start(false); run.advance(true);
    ready = find(strcmp(photons.Events,'dataReady'),1);
    finished = find(strcmp(photons.Events,'finishedPoll'),1);
    read = find(strcmp(photons.Events,'read'),1);
    assert(ready < finished && finished < read && run.Measured == 1,run.Message);
    assert(sum(strcmp(photons.Events,'finishedPoll')) == 1);
    run.stop();
    % The trigger check shares the exact fresh settle snapshot; the safety
    % check AFTER measurement must still query new hardware state.
    hardware = NewStripScanFakePhotonHardware();
    acq = NewStripScanAcquisition(newStripScanPhotonInterface(hardware.resources()));
    motion = NewStripScanFakeMotion(); api = motion.interface(true);
    originalRead = api.Read;
    cache = NewStripScanSnapshotCache(@() 0); % Deterministic fast SDK for this case.
    api.Read = @readAndStore; api.ReadyState = @readReady;
    api.Yield = @() cache.invalidate();
    run = NewStripScanRunner(plan,api,acq.interface());
    run.start(false); run.advance(true,true);
    assert(run.Measured == 7 && motion.FullReads == 7 && motion.StateReads == 14,run.Message);
    run.stop();
    hardware = NewStripScanFakePhotonHardware();
    acq = NewStripScanAcquisition(newStripScanPhotonInterface(hardware.resources()));
    motion = NewStripScanFakeMotion(); api = motion.interface(true);
    originalRead = api.Read; cache = NewStripScanSnapshotCache(@() 0);
    api.Read = @readAndStore; api.ReadyState = @readReady; api.Yield = @() cache.invalidate();
    hardware.OnStart = @losePositionWithCachedReady;
    run = NewStripScanRunner(plan,api,acq.interface());
    run.start(false); run.advance(true,true);
    assert(strcmp(run.Status,'Failed') && run.Measured == 0 && all(isnan(run.Data(:))));
    % The production adapter remains inert, including its statistics getter.
    inert = newStripScanStageInterface([]); stats = inert.Statistics();
    assert(stats.StateReads == 0 && stats.NativeMoves == 0); inert.Yield();
    fprintf('PASS: backend strip drain, single-use 5 ms snapshots, Stop/settle, timing deltas and data-before-RPC completion.\n');
    function value = getClock(); value = clock; end
    function stopThird(r)
        if r.Running && r.Measured == 3; r.stop(); end
    end
    function state = readAndStore()
        state = originalRead(); cache.store(state);
    end
    function state = readReady()
        [state,reused] = cache.take();
        assert(reused,'Fresh settling snapshot was not reused for the trigger.');
    end
    function losePositionWithCachedReady()
        cache.store(sample); % A stale ready state must NEVER mask post-acquisition loss.
        motion.InPositionPattern = false(1,3);
    end
end
