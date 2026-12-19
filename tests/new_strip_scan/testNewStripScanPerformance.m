function testNewStripScanPerformance()
% Exercise the real acquisition adapter with in-memory hardware APIs.
    config = struct('Centre',[0 0 0], 'Order',[1 0 0], 'Vectors',{{0:7,0,0}}, ...
        'IntegrationMs',10,'SettleMs',0,'BackAndForth',false,'ReturnToCentre',false, ...
        'Acquisition','Naive (direct)','Detector','Both','WindowUs',1000,'GapUs',5,'Laser','Green');
    plan = NewStripScanPlan.build(config);
    hardware = NewStripScanFakePhotonHardware();
    originalSequence = hardware.sequence;
    io = newStripScanPhotonInterface(hardware.resources());
    acquisition = NewStripScanAcquisition(io);
    motion = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan,motion.interface(true),acquisition.interface());
    assert(run.start(false));
    for point = 1:plan.TotalPoints
        run.advance(true);
        assert(run.Measured == point, run.Message); % All ready phases in one call.
        if point < plan.TotalPoints
            assert(hardware.Uploads == 1 && hardware.GroupsCreated == 1 && hardware.CountersCreated == 2);
            assert(hardware.Constants == 2, 'Normal points sent redundant OFF commands.');
        end
    end
    assert(strcmp(run.Status,'Completed'),run.Message);
    assert(hardware.Uploads == 2); % One scan program, one all-OFF cleanup program.
    assert(hardware.Rearms == 0 && hardware.Starts == plan.TotalPoints);
    assert(hardware.GroupsCreated == 1 && hardware.CountersCreated == 2 && hardware.Deleted == 3);
    assert(isequal(hardware.Enables,[1 0]) && all(hardware.EnabledHistory == 1));
    assert(isequal(hardware.sequence,originalSequence) && ~hardware.sequenceInMemory);
    assert(hardware.triggerStart == PSTriggerStart.HardwareRising);
    assert(isequal(run.Data(:,:,:,1),1:plan.TotalPoints));
    assert(isequal(run.Data(:,:,:,2),2*(1:plan.TotalPoints)));
    assert(run.Timing.Points == plan.TotalPoints && run.Timing.Last.Acquisition.Hardware.Uploads == 1);
    assert(run.Timing.Last.Acquisition.Hardware.CounterGroups == 1);
    assert(run.Timing.Last.Acquisition.Hardware.Reuses == plan.TotalPoints-1);
    assert(motion.FullReads == plan.TotalPoints && motion.StateReads >= 3*plan.TotalPoints);

    % Bounded batches with equal capacities but a partial final window reuse
    % counters, while correctly replacing the different pulse program.
    partial = config; partial.Vectors{1} = [0 1]; partial.IntegrationMs = 7.5;
    partial = NewStripScanPlan.build(partial);
    hardware = NewStripScanFakePhotonHardware();
    io = newStripScanPhotonInterface(hardware.resources());
    acquisition = NewStripScanAcquisition(io); acquisition.MaxWindows = 4;
    motion = NewStripScanFakeMotion();
    run = NewStripScanRunner(partial,motion.interface(),acquisition.interface());
    run.start(false); run.advance(true); run.advance(true);
    assert(strcmp(run.Status,'Completed'), run.Message);
    assert(hardware.GroupsCreated == 1 && hardware.Uploads == 5 && hardware.Starts == 4);
    assert(all(abs(run.Data(:,:,:,1)-[12 28]/7.5) < 1e-10));
    assert(all(run.IntegrationMs(:) == 7.5) && all(run.Windows(:) == 8));

    % Cached software-trigger failures preserve the first point.
    hardware = NewStripScanFakePhotonHardware();
    io = newStripScanPhotonInterface(hardware.resources());
    acquisition = NewStripScanAcquisition(io); motion = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan,motion.interface(),acquisition.interface());
    run.start(false); run.advance(true); hardware.FailStart = true; run.advance(true);
    assert(strcmp(run.Status,'Failed') && run.Measured == 1 && hardware.Starts == 1);
    assert(isfinite(run.Data(1)) && isnan(run.Data(2)) && hardware.Enables(end) == 0);

    % Stop during a cached trigger cannot commit the in-flight point or
    % schedule the next stage position, and shuts down the DAQ/counters.
    hardware = NewStripScanFakePhotonHardware();
    io = newStripScanPhotonInterface(hardware.resources());
    acquisition = NewStripScanAcquisition(io); motion = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan,motion.interface(),acquisition.interface());
    run.start(false); run.advance(true); hardware.OnStart = @() run.stop(); run.advance(true);
    assert(strcmp(run.Status,'Stopped') && run.Measured == 1 && size(motion.Targets,1) == 2);
    assert(isnan(run.Data(2)) && hardware.Enables(end) == 0 && hardware.Deleted == 3);

    % Actual settling still delays measurement; fast draining never skips it.
    plan.SettleMs = 25;
    motion = NewStripScanFakeMotion();
    run = NewStripScanRunner(plan,motion.interface(),@(~,~,~) [1 2]);
    run.start(false); run.advance(true);
    assert(run.Measured == 0 && size(motion.Targets,1) == 1);
    pause(0.03); run.advance(true);
    assert(run.Measured == 1 && size(motion.Targets,1) == 1);
    run.stop();
    fprintf('PASS: real photon adapter reuses one upload/counter set; fast phases, trigger failure, cleanup and settle timing.\n');
end
